import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import '../models/settings_model.dart';
import 'location_service.dart';

/// Immutable isolate payload for background JPEG encoding.
class _JpegEncodeRequest {
  final Uint8List rgbaBytes;
  final int width;
  final int height;
  final int quality;

  const _JpegEncodeRequest({
    required this.rgbaBytes,
    required this.width,
    required this.height,
    required this.quality,
  });
}

/// Top-level isolate worker: converts raw RGBA pixels into high-quality JPEG
/// bytes off the UI thread so shutter-to-save stays fast and jank-free.
Uint8List _encodeJpegFromRgba(_JpegEncodeRequest req) {
  final image = img.Image.fromBytes(
    width: req.width,
    height: req.height,
    bytes: req.rgbaBytes.buffer,
    bytesOffset: req.rgbaBytes.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.rgba,
  );
  return Uint8List.fromList(img.encodeJpg(image, quality: req.quality));
}

/// Prepared watermark layout & painters shared 1:1 between still photo stamping
/// and transparent PNG overlay rendering for native MP4 video burn-in.
class _PreparedWatermark {
  final TextPainter? brandPainter;
  final TextPainter? detailsPainter;
  final ui.Image? logoImage; // Cached singleton — NEVER disposed here!
  final double iconSize;
  final double iconGap;
  final double brandLineHeight;
  final double brandSpacing;
  final double brandWidth;
  final double totalWidth;
  final double totalHeight;
  final bool isRightAligned;
  final double shadowPad;

  const _PreparedWatermark({
    required this.brandPainter,
    required this.detailsPainter,
    required this.logoImage,
    required this.iconSize,
    required this.iconGap,
    required this.brandLineHeight,
    required this.brandSpacing,
    required this.brandWidth,
    required this.totalWidth,
    required this.totalHeight,
    required this.isRightAligned,
    required this.shadowPad,
  });

  bool get isEmpty => brandPainter == null && detailsPainter == null;

  void paint(Canvas canvas, Offset origin) {
    if (isEmpty) return;

    double currentY = origin.dy;

    if (brandPainter != null) {
      final brandX =
          isRightAligned ? (origin.dx + totalWidth - brandWidth) : origin.dx;
      if (logoImage != null) {
        final srcR = Rect.fromLTWH(
          0,
          0,
          logoImage!.width.toDouble(),
          logoImage!.height.toDouble(),
        );
        final dstR = Rect.fromLTWH(
          brandX,
          currentY + (brandLineHeight - iconSize) / 2.0,
          iconSize,
          iconSize,
        );
        final logoPaint = Paint()
          ..filterQuality = FilterQuality.high
          ..isAntiAlias = true;
        canvas.drawImageRect(logoImage!, srcR, dstR, logoPaint);
        brandPainter!.paint(
          canvas,
          Offset(
            brandX + iconSize + iconGap,
            currentY + (brandLineHeight - brandPainter!.height) / 2.0,
          ),
        );
      } else {
        brandPainter!.paint(canvas, Offset(brandX, currentY));
      }
      currentY += brandLineHeight + brandSpacing;
    }

    if (detailsPainter != null) {
      final detailsX = isRightAligned
          ? (origin.dx + totalWidth - detailsPainter!.width)
          : origin.dx;
      detailsPainter!.paint(canvas, Offset(detailsX, currentY));
    }
  }

  void dispose() {
    brandPainter?.dispose();
    detailsPainter?.dispose();
  }
}

/// Flagship High-Performance image & video-overlay watermark stamping service.
/// Uses hardware-accelerated Skia/Impeller Canvas & TextPainter to render
/// crisp Vietnamese UTF-8 typography with contrast shadows, deterministic GPU
/// resource cleanup, and off-thread JPEG quality-92 encoding.
class WatermarkService {
  static final WatermarkService instance = WatermarkService._();
  WatermarkService._();

  factory WatermarkService() => instance;

  static const int _jpegQuality = 92;

  /// Singleton cached brand logo (decoded once, reused across captures).
  static ui.Image? _cachedLogoImage;
  static Future<ui.Image?>? _logoLoadFuture;

  /// Legacy helper for safe ASCII conversion if needed.
  static String normalizeVietnamese(String str) => _normalizeVietnamese(str);

  /// Load and cache `assets/images/fulook_icon.png` once with concurrency guard.
  Future<ui.Image?> _getLogoImage() async {
    if (_cachedLogoImage != null) return _cachedLogoImage;
    if (_logoLoadFuture != null) return _logoLoadFuture;

    final future = () async {
      ui.Codec? logoCodec;
      try {
        final data = await rootBundle.load('assets/images/fulook_icon.png');
        logoCodec = await ui.instantiateImageCodec(data.buffer.asUint8List());
        final logoFrame = await logoCodec.getNextFrame();
        _cachedLogoImage = logoFrame.image;
        return _cachedLogoImage;
      } catch (e) {
        debugPrint('WatermarkService: logo asset load skipped: $e');
        return null;
      } finally {
        logoCodec?.dispose();
      }
    }();

    _logoLoadFuture = future;
    try {
      return await future;
    } finally {
      if (identical(_logoLoadFuture, future)) {
        _logoLoadFuture = null;
      }
    }
  }

  /// Replace or append file extension cleanly without crashing on extensionless paths.
  static String _withExtension(String path, String ext) {
    final lastSlash = math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
    final lastDot = path.lastIndexOf('.');
    if (lastDot > lastSlash) {
      return '${path.substring(0, lastDot)}.$ext';
    }
    return '$path.$ext';
  }

  /// Apply watermark on image file at [imagePath], returning the stamped [File].
  Future<File> applyWatermark({
    required String imagePath,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    DateTime? timestamp,
  }) async {
    final rawFile = File(imagePath);
    final bytes = await rawFile.readAsBytes();
    final stampedBytes = await applyWatermarkToBytes(
      imageBytes: bytes,
      settings: settings,
      position: position,
      address: address,
      compassHeading: compassHeading,
      timestamp: timestamp,
    );

    final isPng = stampedBytes.length > 8 &&
        stampedBytes[0] == 0x89 &&
        stampedBytes[1] == 0x50 &&
        stampedBytes[2] == 0x4E &&
        stampedBytes[3] == 0x47;
    final isJpeg = stampedBytes.length > 2 &&
        stampedBytes[0] == 0xFF &&
        stampedBytes[1] == 0xD8;

    String outputPath = imagePath;
    if (isJpeg &&
        !imagePath.toLowerCase().endsWith('.jpg') &&
        !imagePath.toLowerCase().endsWith('.jpeg')) {
      outputPath = _withExtension(imagePath, 'jpg');
    } else if (isPng && !imagePath.toLowerCase().endsWith('.png')) {
      outputPath = _withExtension(imagePath, 'png');
    }

    final outputFile = File(outputPath);
    await outputFile.writeAsBytes(stampedBytes, flush: true);

    if (outputPath != imagePath) {
      try {
        if (await rawFile.exists()) {
          await rawFile.delete();
        }
      } catch (_) {}
    }

    return outputFile;
  }

  /// Build shared watermark layout & typography matching CameraScreen preview 1:1.
  Future<_PreparedWatermark> _prepareWatermark({
    required SettingsModel settings,
    required double scale,
    required double maxTextWidth,
    Position? position,
    String? address,
    double? compassHeading,
    DateTime? timestamp,
  }) async {
    final logoImage = settings.showAppName ? await _getLogoImage() : null;

    final now = timestamp ?? DateTime.now();
    final timeStr = DateFormat('HH:mm:ss').format(now);
    final dateStr = DateFormat('dd/MM/yyyy').format(now);

    final coordStr = position != null
        ? LocationService.formatCoordinatesFromLatLng(
            position.latitude,
            position.longitude,
          )
        : (settings.showCoordinates ? 'GPS: Đang tìm tọa độ...' : '');

    final effAlt = LocationService.effectiveAltitude(position);
    final altStr =
        effAlt != null ? LocationService.formatAltitudeFromNum(effAlt) : '';

    final accStr = (position != null &&
            position.accuracy.isFinite &&
            position.accuracy > 0)
        ? LocationService.formatAccuracy(position.accuracy)
        : '';

    final double? resolvedHeading = (compassHeading != null &&
            compassHeading.isFinite &&
            compassHeading >= 0)
        ? compassHeading
        : LocationService.instance.effectiveHeading(position);
    final headingStr = resolvedHeading != null
        ? LocationService.formatHeading(resolvedHeading)
        : '';

    final isRightAligned =
        settings.watermarkPosition == WatermarkPosition.topRight ||
            settings.watermarkPosition == WatermarkPosition.bottomRight;
    final textAlign = isRightAligned ? TextAlign.right : TextAlign.left;

    // High-contrast multi-directional drop shadows scaling proportionately with resolution
    final sOffset = (1.5 * scale).clamp(1.5, 6.0);
    final sBlur = (3.5 * scale).clamp(3.0, 10.0);
    final textShadows = [
      Shadow(
        color: Colors.black,
        offset: Offset(sOffset, sOffset),
        blurRadius: sBlur,
      ),
      Shadow(
        color: Colors.black,
        offset: Offset(-sOffset * 0.7, -sOffset * 0.7),
        blurRadius: sBlur * 0.8,
      ),
      Shadow(
        color: Colors.black87,
        offset: Offset(sOffset * 0.7, -sOffset * 0.7),
        blurRadius: sBlur * 0.8,
      ),
      Shadow(
        color: Colors.black87,
        offset: Offset(-sOffset * 0.7, sOffset * 0.7),
        blurRadius: sBlur * 0.8,
      ),
    ];

    final iconSize = 18.0 * scale;
    final iconGap = 6.0 * scale;

    // 1. App name / Brand header
    TextPainter? brandPainter;
    if (settings.showAppName && settings.appName.trim().isNotEmpty) {
      final brandMaxWidth = logoImage != null
          ? math.max(40.0, maxTextWidth - iconSize - iconGap)
          : maxTextWidth;
      brandPainter = TextPainter(
        text: TextSpan(
          text: settings.appName.trim().toUpperCase(),
          style: TextStyle(
            color: const Color(0xFF60A5FA),
            fontSize: 12.5 * scale,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.0,
            shadows: textShadows,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
        textAlign: textAlign,
      );
      brandPainter.layout(maxWidth: brandMaxWidth);
    }

    // Build detail lines cleanly without trailing blank newline
    final lines = <List<InlineSpan>>[];

    // 2. Bold Clock & Date with crisp proportional spacing (matches CameraScreen 1:1)
    if (settings.showDateTime) {
      lines.add([
        TextSpan(
          text: timeStr,
          style: TextStyle(
            color: Colors.white,
            fontSize: 20.0 * scale,
            fontWeight: FontWeight.w700,
            fontFamily: 'monospace',
            letterSpacing: 0.4,
            shadows: textShadows,
          ),
        ),
        TextSpan(
          text: '  ',
          style: TextStyle(
            fontSize: 11.0 * scale,
          ),
        ),
        TextSpan(
          text: dateStr,
          style: TextStyle(
            color: const Color(0xFFE2E8F0),
            fontSize: 13.0 * scale,
            fontWeight: FontWeight.w500,
            shadows: textShadows,
          ),
        ),
      ]);
    }

    // 3. Coordinates
    if (settings.showCoordinates && coordStr.isNotEmpty) {
      lines.add([
        TextSpan(
          text: coordStr,
          style: TextStyle(
            color: const Color(0xFFF8FAFC),
            fontSize: 13.0 * scale,
            fontWeight: FontWeight.w600,
            fontFamily: 'monospace',
            height: 1.3,
            shadows: textShadows,
          ),
        ),
      ]);
    }

    // 4. Altitude (EGM96 MSL) & Accuracy
    final altAccList = <String>[];
    if (settings.showAltitude && altStr.isNotEmpty) {
      altAccList.add('Cao độ: $altStr');
    }
    if (settings.showAccuracy && accStr.isNotEmpty) {
      altAccList.add('Sai số: $accStr');
    }
    if (altAccList.isNotEmpty) {
      lines.add([
        TextSpan(
          text: altAccList.join(' • '),
          style: TextStyle(
            color: const Color(0xFFE2E8F0),
            fontSize: 12.0 * scale,
            fontWeight: FontWeight.w500,
            height: 1.3,
            shadows: textShadows,
          ),
        ),
      ]);
    }

    // 5. Compass Heading (only when real heading is available — never fake 0° N)
    if (settings.showHeading && headingStr.isNotEmpty) {
      lines.add([
        TextSpan(
          text: 'Hướng: $headingStr',
          style: TextStyle(
            color: const Color(0xFFE2E8F0),
            fontSize: 12.0 * scale,
            fontWeight: FontWeight.w500,
            height: 1.3,
            shadows: textShadows,
          ),
        ),
      ]);
    }

    // 6. Address with full Vietnamese UTF-8 diacritics
    if (settings.showAddress && address != null && address.trim().isNotEmpty) {
      lines.add([
        TextSpan(
          text: address.trim(),
          style: TextStyle(
            color: const Color(0xFFF1F5F9),
            fontSize: 12.0 * scale,
            fontWeight: FontWeight.w500,
            height: 1.35,
            shadows: textShadows,
          ),
        ),
      ]);
    }

    // 7. Custom Survey Note
    if (settings.showCustomNote && settings.customNote.trim().isNotEmpty) {
      lines.add([
        TextSpan(
          text: 'Ghi chú: ${settings.customNote.trim()}',
          style: TextStyle(
            color: const Color(0xFF7DD3FC),
            fontSize: 11.5 * scale,
            fontWeight: FontWeight.w600,
            height: 1.3,
            shadows: textShadows,
          ),
        ),
      ]);
    }

    TextPainter? detailsPainter;
    if (lines.isNotEmpty) {
      final flatSpans = <InlineSpan>[];
      for (int i = 0; i < lines.length; i++) {
        flatSpans.addAll(lines[i]);
        if (i < lines.length - 1) {
          flatSpans.add(const TextSpan(text: '\n'));
        }
      }
      detailsPainter = TextPainter(
        text: TextSpan(children: flatSpans),
        textDirection: ui.TextDirection.ltr,
        textAlign: textAlign,
      );
      detailsPainter.layout(maxWidth: maxTextWidth);
    }

    final brandLineHeight = brandPainter != null
        ? (logoImage != null
            ? math.max(iconSize, brandPainter.height)
            : brandPainter.height)
        : 0.0;
    final brandSpacing =
        (brandPainter != null && detailsPainter != null) ? (4.0 * scale) : 0.0;
    final detailsHeight = detailsPainter?.height ?? 0.0;
    final totalHeight = brandLineHeight + brandSpacing + detailsHeight;

    final brandWidth = brandPainter != null
        ? ((logoImage != null ? (iconSize + iconGap) : 0.0) +
            brandPainter.width)
        : 0.0;
    final totalWidth = math.max(brandWidth, detailsPainter?.width ?? 0.0);

    return _PreparedWatermark(
      brandPainter: brandPainter,
      detailsPainter: detailsPainter,
      logoImage: logoImage,
      iconSize: iconSize,
      iconGap: iconGap,
      brandLineHeight: brandLineHeight,
      brandSpacing: brandSpacing,
      brandWidth: brandWidth,
      totalWidth: totalWidth,
      totalHeight: totalHeight,
      isRightAligned: isRightAligned,
      shadowPad: sBlur + sOffset + 2.0,
    );
  }

  /// Apply watermark directly on raw image bytes using hardware-accelerated
  /// Skia/Impeller Canvas, returning high-quality JPEG (q=92) bytes with zero
  /// leaked GPU images.
  Future<Uint8List> applyWatermarkToBytes({
    required Uint8List imageBytes,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    DateTime? timestamp,
  }) async {
    ui.Codec? codec;
    ui.Image? photo;
    ui.Picture? picture;
    ui.Image? stamped;
    _PreparedWatermark? prepared;

    Uint8List? rgbaBytes;
    Uint8List? fallbackPngBytes;
    int outW = 0;
    int outH = 0;

    try {
      // Note: Flutter's ui.instantiateImageCodec automatically applies EXIF orientation.
      codec = await ui.instantiateImageCodec(imageBytes);
      final frame = await codec.getNextFrame();
      photo = frame.image;

      final isLandscape = photo.width > photo.height;
      double? targetRatio = settings.aspectRatio.portraitRatio;
      if (targetRatio != null && isLandscape) {
        targetRatio = 1.0 / targetRatio;
      }

      double outputWidth = photo.width.toDouble();
      double outputHeight = photo.height.toDouble();
      Rect srcRect = Rect.fromLTWH(0, 0, outputWidth, outputHeight);

      // Crop cleanly to requested aspect ratio
      if (targetRatio != null) {
        final currentRatio = outputWidth / outputHeight;
        if (currentRatio > targetRatio + 0.01) {
          final cropWidth = outputHeight * targetRatio;
          final offsetX = (outputWidth - cropWidth) / 2.0;
          srcRect = Rect.fromLTWH(offsetX, 0, cropWidth, outputHeight);
          outputWidth = cropWidth;
        } else if (currentRatio < targetRatio - 0.01) {
          final cropHeight = outputWidth / targetRatio;
          final offsetY = (outputHeight - cropHeight) / 2.0;
          srcRect = Rect.fromLTWH(0, offsetY, outputWidth, cropHeight);
          outputHeight = cropHeight;
        }
      }

      outW = outputWidth.round().clamp(1, 16384);
      outH = outputHeight.round().clamp(1, 16384);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final dstRect = Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble());
      canvas.drawRect(dstRect, Paint()..color = Colors.black);
      canvas.drawImageRect(
        photo,
        srcRect,
        dstRect,
        Paint()..filterQuality = FilterQuality.high,
      );

      // Responsive scale factor based on minDim (scales cleanly from 720p up to 50MP)
      final minDim = math.min(outW.toDouble(), outH.toDouble());
      final scale = (minDim / 720.0).clamp(0.85, 6.0).toDouble();
      final margin = (minDim * 0.04).clamp(16.0, 160.0).toDouble();
      final double availableTextWidth = math.max(1.0, outW - margin * 2);
      final double maxTextWidth = (outW * 0.78)
          .clamp(math.min(240.0, availableTextWidth), availableTextWidth)
          .toDouble();

      prepared = await _prepareWatermark(
        settings: settings,
        scale: scale,
        maxTextWidth: maxTextWidth,
        position: position,
        address: address,
        compassHeading: compassHeading,
        timestamp: timestamp,
      );

      if (!prepared.isEmpty) {
        double startX;
        double startY;
        switch (settings.watermarkPosition) {
          case WatermarkPosition.topLeft:
            startX = margin;
            startY = margin;
            break;
          case WatermarkPosition.topRight:
            startX = outW - margin - prepared.totalWidth;
            startY = margin;
            break;
          case WatermarkPosition.bottomRight:
            startX = outW - margin - prepared.totalWidth;
            startY = outH - margin - prepared.totalHeight;
            break;
          case WatermarkPosition.bottomLeft:
            startX = margin;
            startY = outH - margin - prepared.totalHeight;
            break;
        }

        // Clamp origin safely inside canvas bounds for very small images
        startX = startX.clamp(0.0, math.max(0.0, outW - prepared.totalWidth));
        startY = startY.clamp(0.0, math.max(0.0, outH - prepared.totalHeight));

        prepared.paint(canvas, Offset(startX, startY));
      }

      picture = recorder.endRecording();
      stamped = await picture.toImage(outW, outH);

      // Fast GPU raw RGBA readback (eliminates slow 3-4s PNG zlib compression on UI thread)
      final rawData = await stamped.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (rawData != null) {
        rgbaBytes = rawData.buffer.asUint8List(
          rawData.offsetInBytes,
          rawData.lengthInBytes,
        );
      } else {
        final pngData = await stamped.toByteData(format: ui.ImageByteFormat.png);
        if (pngData != null) {
          fallbackPngBytes = pngData.buffer.asUint8List(
            pngData.offsetInBytes,
            pngData.lengthInBytes,
          );
        }
      }
    } catch (e) {
      debugPrint('WatermarkService canvas error: $e. Returning original image.');
      return imageBytes;
    } finally {
      // Deterministic disposal of EVERY per-capture native/GPU object BEFORE JPEG encode!
      // (_cachedLogoImage is a singleton and is intentionally NOT disposed.)
      prepared?.dispose();
      stamped?.dispose();
      picture?.dispose();
      photo?.dispose();
      codec?.dispose();
    }

    if (rgbaBytes != null && outW > 0 && outH > 0) {
      try {
        return await compute(
          _encodeJpegFromRgba,
          _JpegEncodeRequest(
            rgbaBytes: rgbaBytes,
            width: outW,
            height: outH,
            quality: _jpegQuality,
          ),
        );
      } catch (e) {
        debugPrint('WatermarkService JPEG encode error: $e');
      }
    }

    if (fallbackPngBytes != null) {
      return fallbackPngBytes;
    }

    return imageBytes;
  }

  /// Render ONLY the crisp transparent watermark block (transparent background,
  /// Fulook logo, shadows, full Vietnamese UTF-8 text) to a temporary PNG file.
  /// Used by CameraScreen + Android `MethodChannel('com.fulook.fulook/video_watermark')`
  /// to burn a 1:1 identical watermark directly into recorded MP4 videos.
  Future<File?> renderWatermarkOverlayPng({
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    DateTime? timestamp,
    int width = 720,
  }) async {
    if (kIsWeb) return null;

    _PreparedWatermark? prepared;
    ui.Picture? picture;
    ui.Image? outImage;

    try {
      final refWidth = width.clamp(240, 3840).toDouble();
      final scale = (refWidth / 720.0).clamp(0.85, 6.0).toDouble();
      final maxTextWidth =
          (refWidth * 0.78).clamp(200.0, refWidth - 32.0).toDouble();

      prepared = await _prepareWatermark(
        settings: settings,
        scale: scale,
        maxTextWidth: maxTextWidth,
        position: position,
        address: address,
        compassHeading: compassHeading,
        timestamp: timestamp,
      );

      if (prepared.isEmpty) {
        return null;
      }

      final pad = prepared.shadowPad.ceilToDouble();
      final imgWidth = (prepared.totalWidth + pad * 2).ceil().clamp(2, 4096);
      final imgHeight = (prepared.totalHeight + pad * 2).ceil().clamp(2, 4096);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      prepared.paint(canvas, Offset(pad, pad));

      picture = recorder.endRecording();
      outImage = await picture.toImage(imgWidth, imgHeight);
      final byteData =
          await outImage.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return null;

      Directory tempDir;
      try {
        tempDir = await getTemporaryDirectory();
      } catch (_) {
        // Graceful fallback for `flutter test` without path_provider mock
        tempDir = Directory.systemTemp;
      }

      final file = File(
        '${tempDir.path}/fulook_wm_overlay_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(
        byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        ),
        flush: true,
      );
      return file;
    } catch (e) {
      debugPrint('WatermarkService renderWatermarkOverlayPng error: $e');
      return null;
    } finally {
      prepared?.dispose();
      outImage?.dispose();
      picture?.dispose();
    }
  }
}

/// Fallback normalizer if ever needed.
String _normalizeVietnamese(String str) {
  String result = str
      .replaceAll('…', '...')
      .replaceAll(RegExp(r'[–—―−‐‑]'), '-')
      .replaceAll(RegExp(r'[“”„‟″«»]'), '"')
      .replaceAll(RegExp(r"[‘’‚‛′‵´`']"), "'")
      .replaceAll(RegExp(r'[•◦‣∙·]'), '-')
      .replaceAll('\u00A0', ' ')
      .replaceAll('\u200B', '');

  const vietnameseMap = {
    'a': 'áàảãạăắằẳẵặâấầẩẫậ',
    'A': 'ÁÀẢÃẠĂẮẰẲẴẶÂẤẦẨẪẬ',
    'd': 'đ',
    'D': 'Đ',
    'e': 'éèẻẽẹêếềểễệ',
    'E': 'ÉÈẺẼẸÊẾỀỂỄỆ',
    'i': 'íìỉĩị',
    'I': 'ÍÌỈĨỊ',
    'o': 'óòỏõọôốồổỗộơớờởỡợ',
    'O': 'ÓÒỎÕỌÔỐỒỔỖỘƠỚỜỞỠỢ',
    'u': 'úùủũụưứừửữự',
    'U': 'ÚÙỦŨỤƯỨỪỬỮỰ',
    'y': 'ýỳỷỹỵ',
    'Y': 'ÝỲỶỸỴ',
  };
  vietnameseMap.forEach((replacement, chars) {
    for (int i = 0; i < chars.length; i++) {
      result = result.replaceAll(chars[i], replacement);
    }
  });
  return result;
}
