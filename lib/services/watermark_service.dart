import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import '../models/settings_model.dart';
import '../widgets/fulook_watermark_widget.dart';
import 'location_service.dart';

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

typedef _CanvasDrawOp = void Function(Canvas canvas, Offset contentOrigin);

class _PreparedWatermark {
  final List<TextPainter> _painters;
  final List<_CanvasDrawOp> _drawOps;
  final double contentWidth;
  final double contentHeight;
  final double cardPaddingX;
  final double cardPaddingY;
  final double cardRadius;
  final double bgOpacity;
  final double totalWidth;
  final double totalHeight;
  final double shadowPad;

  const _PreparedWatermark(
    this._painters,
    this._drawOps, {
    required this.contentWidth,
    required this.contentHeight,
    required this.cardPaddingX,
    required this.cardPaddingY,
    required this.cardRadius,
    required this.bgOpacity,
    required this.totalWidth,
    required this.totalHeight,
    required this.shadowPad,
  });

  const _PreparedWatermark.empty()
      : _painters = const [],
        _drawOps = const [],
        contentWidth = 0,
        contentHeight = 0,
        cardPaddingX = 0,
        cardPaddingY = 0,
        cardRadius = 0,
        bgOpacity = 0,
        totalWidth = 0,
        totalHeight = 0,
        shadowPad = 0;

  bool get isEmpty => _drawOps.isEmpty || totalWidth <= 0 || totalHeight <= 0;

  void paint(Canvas canvas, Offset origin) {
    if (isEmpty) return;

    if (bgOpacity > 0.005) {
      final rrect = RRect.fromRectAndRadius(
        Rect.fromLTWH(origin.dx, origin.dy, totalWidth, totalHeight),
        Radius.circular(cardRadius),
      );
      canvas.drawRRect(
        rrect,
        Paint()..color = const Color(0xFF0F172A).withValues(alpha: bgOpacity),
      );
    }

    final contentOrigin = Offset(
      origin.dx + cardPaddingX,
      origin.dy + cardPaddingY,
    );
    for (final op in _drawOps) {
      op(canvas, contentOrigin);
    }
  }

  void dispose() {
    for (final p in _painters) {
      p.dispose();
    }
  }
}

class _CanvasRenderResult {
  final Uint8List? rgbaBytes;
  final Uint8List? fallbackPngBytes;
  final int width;
  final int height;
  final bool skippedNoOp;

  const _CanvasRenderResult({
    this.rgbaBytes,
    this.fallbackPngBytes,
    this.width = 0,
    this.height = 0,
    this.skippedNoOp = false,
  });
}

/// High-performance Skia/Impeller watermark renderer with native Android
/// hardware JPEG encoding (`com.fulook.fulook/image_encode`) and isolate fallback.
class WatermarkService {
  static final WatermarkService instance = WatermarkService._();
  WatermarkService._();

  factory WatermarkService() => instance;

  static const int _jpegQuality = 92;
  static const MethodChannel _imageEncodeChannel =
      MethodChannel('com.fulook.fulook/image_encode');

  static ui.Image? _cachedLogoImage;
  static Future<ui.Image?>? _logoLoadFuture;
  static String _cachedCustomLogoB64 = '';
  static ui.Image? _cachedCustomLogoImage;

  static String normalizeVietnamese(String str) => _normalizeVietnamese(str);

  static bool _isJpegBytes(Uint8List bytes) =>
      bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;

  static bool _isPngBytes(Uint8List bytes) =>
      bytes.length > 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47;

  static String _withExtension(String path, String ext) {
    final lastSlash = math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
    final lastDot = path.lastIndexOf('.');
    if (lastDot > lastSlash) {
      return '${path.substring(0, lastDot)}.$ext';
    }
    return '$path.$ext';
  }

  Future<ui.Image?> _getLogoImage(SettingsModel settings) async {
    final customB64 = settings.customLogoBase64.trim();
    if (customB64.isEmpty) {
      _cachedCustomLogoB64 = '';
      _cachedCustomLogoImage = null;
    } else {
      if (customB64 == _cachedCustomLogoB64 &&
          _cachedCustomLogoImage != null) {
        return _cachedCustomLogoImage;
      }
      ui.Codec? customCodec;
      try {
        final bytes = base64Decode(customB64);
        if (bytes.isNotEmpty) {
          customCodec = await ui.instantiateImageCodec(bytes);
          final frame = await customCodec.getNextFrame();
          _cachedCustomLogoB64 = customB64;
          _cachedCustomLogoImage = frame.image;
          return _cachedCustomLogoImage;
        }
      } catch (e) {
        debugPrint('WatermarkService: custom logo decode failed: $e');
      } finally {
        customCodec?.dispose();
      }
    }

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

  /// Apply watermark (and optional aspect-ratio crop / color filter / horizontal mirror) to image file at [imagePath].
  Future<File> applyWatermark({
    required String imagePath,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    DateTime? timestamp,
    GnssSnapshot? gnss,
    EnvironmentData? env,
    String? shortHash,
    int? photoNumber,
    bool mirrorPhoto = false,
  }) async {
    if (kIsWeb) {
      throw UnsupportedError(
        'applyWatermark(File) is unsupported on Web; use applyWatermarkToBytes.',
      );
    }
    final rawFile = File(imagePath);

    final hasCompassBurn =
        settings.showCompassHud &&
        compassHeading != null &&
        compassHeading.isFinite;

    // Fast-path when watermark & compass HUD are OFF, no mirror, no color filter, and full aspect ratio is already JPEG
    if (!settings.showWatermark &&
        !hasCompassBurn &&
        !mirrorPhoto &&
        settings.colorFilter.colorMatrix == null &&
        settings.aspectRatio == CameraAspectRatio.ratioFull) {
      final lower = imagePath.toLowerCase();
      if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
        return rawFile;
      }
    }

    final bytes = await rawFile.readAsBytes();
    final rendered = await _renderToRgba(
      imageBytes: bytes,
      settings: settings,
      position: position,
      address: address,
      compassHeading: compassHeading,
      timestamp: timestamp,
      gnss: gnss,
      env: env,
      shortHash: shortHash,
      photoNumber: photoNumber,
      mirrorPhoto: mirrorPhoto,
    );

    if (rendered.skippedNoOp) {
      return rawFile;
    }

    String outputPath = imagePath;
    if (!imagePath.toLowerCase().endsWith('.jpg') &&
        !imagePath.toLowerCase().endsWith('.jpeg')) {
      outputPath = _withExtension(imagePath, 'jpg');
    }

    if (rendered.rgbaBytes != null &&
        rendered.width > 0 &&
        rendered.height > 0) {
      // Fast Android native hardware JPEG compression straight to outputPath (~30ms)
      if (!kIsWeb && Platform.isAndroid) {
        try {
          final encodedPath = await _imageEncodeChannel.invokeMethod<String>(
            'encodeRgbaToJpeg',
            {
              'rgbaBytes': rendered.rgbaBytes!,
              'width': rendered.width,
              'height': rendered.height,
              'quality': _jpegQuality,
              'outputPath': outputPath,
            },
          );
          if (encodedPath != null &&
              encodedPath.isNotEmpty &&
              await File(encodedPath).exists()) {
            if (encodedPath != imagePath) {
              try {
                if (await rawFile.exists()) await rawFile.delete();
              } catch (_) {}
            }
            return File(encodedPath);
          }
        } catch (e) {
          debugPrint('WatermarkService native JPEG file encode fallback: $e');
        }
      }

      // Isolate fallback
      try {
        final jpegBytes = await compute(
          _encodeJpegFromRgba,
          _JpegEncodeRequest(
            rgbaBytes: rendered.rgbaBytes!,
            width: rendered.width,
            height: rendered.height,
            quality: _jpegQuality,
          ),
        );
        final outFile = File(outputPath);
        await outFile.writeAsBytes(jpegBytes, flush: false);
        if (outputPath != imagePath) {
          try {
            if (await rawFile.exists()) await rawFile.delete();
          } catch (_) {}
        }
        return outFile;
      } catch (e) {
        debugPrint('WatermarkService isolate JPEG encode error: $e');
      }
    }

    if (rendered.fallbackPngBytes != null) {
      final pngPath = _isPngBytes(rendered.fallbackPngBytes!)
          ? _withExtension(imagePath, 'png')
          : outputPath;
      final outFile = File(pngPath);
      await outFile.writeAsBytes(rendered.fallbackPngBytes!, flush: false);
      if (pngPath != imagePath) {
        try {
          if (await rawFile.exists()) await rawFile.delete();
        } catch (_) {}
      }
      return outFile;
    }

    return rawFile;
  }

  /// Apply watermark directly on raw image bytes, returning JPEG (q=92) bytes.
  Future<Uint8List> applyWatermarkToBytes({
    required Uint8List imageBytes,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    DateTime? timestamp,
    GnssSnapshot? gnss,
    EnvironmentData? env,
    String? shortHash,
    int? photoNumber,
    bool mirrorPhoto = false,
  }) async {
    final hasCompassBurn =
        settings.showCompassHud &&
        compassHeading != null &&
        compassHeading.isFinite;

    // Fast-path when watermark & compass HUD are OFF, no mirror, no color filter, ratioFull is selected, and input is JPEG
    if (!settings.showWatermark &&
        !hasCompassBurn &&
        !mirrorPhoto &&
        settings.colorFilter.colorMatrix == null &&
        settings.aspectRatio == CameraAspectRatio.ratioFull &&
        _isJpegBytes(imageBytes)) {
      return imageBytes;
    }

    final rendered = await _renderToRgba(
      imageBytes: imageBytes,
      settings: settings,
      position: position,
      address: address,
      compassHeading: compassHeading,
      timestamp: timestamp,
      gnss: gnss,
      env: env,
      shortHash: shortHash,
      photoNumber: photoNumber,
      mirrorPhoto: mirrorPhoto,
    );

    if (rendered.skippedNoOp) {
      return imageBytes;
    }

    if (rendered.rgbaBytes != null &&
        rendered.width > 0 &&
        rendered.height > 0) {
      return _encodeRgbaToJpegBytes(
        rendered.rgbaBytes!,
        width: rendered.width,
        height: rendered.height,
        fallbackBytes: rendered.fallbackPngBytes ?? imageBytes,
      );
    }

    return rendered.fallbackPngBytes ?? imageBytes;
  }

  Future<Uint8List> _encodeRgbaToJpegBytes(
    Uint8List rgbaBytes, {
    required int width,
    required int height,
    required Uint8List fallbackBytes,
  }) async {
    // Native Android C++/Bitmap hardware JPEG encoder (~25-50ms)
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final encoded = await _imageEncodeChannel.invokeMethod<Uint8List>(
          'encodeRgbaToJpeg',
          {
            'rgbaBytes': rgbaBytes,
            'width': width,
            'height': height,
            'quality': _jpegQuality,
          },
        );
        if (encoded != null && encoded.isNotEmpty) {
          return encoded;
        }
      } catch (e) {
        debugPrint('WatermarkService native JPEG encode fallback: $e');
      }
    }

    try {
      return await compute(
        _encodeJpegFromRgba,
        _JpegEncodeRequest(
          rgbaBytes: rgbaBytes,
          width: width,
          height: height,
          quality: _jpegQuality,
        ),
      );
    } catch (e) {
      debugPrint('WatermarkService JPEG encode error: $e');
    }

    return fallbackBytes;
  }

  /// Append a crisp, non-overlapping Scan Footer Strip strictly BELOW [scanBytes]
  /// (extending canvas height rather than floating watermark text over document
  /// contents). Returns [scanBytes] untouched when `settings.showWatermark == false`
  /// unless [forceFooter] is `true`.
  Future<Uint8List> applyScanFooterToBytes(
    Uint8List scanBytes, {
    required SettingsModel settings,
    required DateTime timestamp,
    Position? position,
    String? address,
    double? compassHeading,
    String? shortHash,
    String? projectName,
    String? inspectorName,
    bool forceFooter = false,
  }) async {
    if (scanBytes.isEmpty) return scanBytes;
    if (!settings.showWatermark && !forceFooter) {
      return scanBytes;
    }

    ui.Codec? codec;
    ui.Image? docImage;
    ui.Picture? picture;
    ui.Image? outImage;
    final painters = <TextPainter>[];
    Uint8List? rgbaBytes;
    int outW = 0;
    int outH = 0;

    try {
      codec = await ui.instantiateImageCodec(scanBytes);
      final frame = await codec.getNextFrame();
      docImage = frame.image;
      final docW = docImage.width;
      final docH = docImage.height;
      if (docW <= 0 || docH <= 0) return scanBytes;

      final logoImage = settings.showAppName ? await _getLogoImage(settings) : null;

      final s = (docW / 1080.0).clamp(0.45, 2.5);
      final padX = 22.0 * s;
      final padY = 14.0 * s;

      final cleanHash = (shortHash ?? '').trim().toUpperCase();
      final showHashBadge =
          cleanHash.isNotEmpty && (settings.showHash || forceFooter);

      // Build right-side seal / SHA-256 verification pill
      final String badgeLabel =
          showHashBadge ? 'SHA-256 $cleanHash' : 'VERIFIED SCAN';
      final badgeTp = TextPainter(
        text: TextSpan(
          text: badgeLabel,
          style: TextStyle(
            color: const Color(0xFF047857),
            fontSize: 13.5 * s,
            fontWeight: FontWeight.w700,
            fontFamily: showHashBadge ? 'monospace' : null,
            letterSpacing: showHashBadge ? 0.3 * s : 0.4 * s,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(80.0 * s, docW * 0.34));
      painters.add(badgeTp);

      final sealIconSize = 14.0 * s;
      final sealGap = 6.0 * s;
      final badgePadX = 11.0 * s;
      final badgePadY = 7.0 * s;
      final rightBadgeW =
          badgeTp.width + sealIconSize + sealGap + badgePadX * 2;
      final rightBadgeH =
          math.max(sealIconSize, badgeTp.height) + badgePadY * 2;

      final leftMaxW = math.max(
        90.0 * s,
        docW - padX * 2 - rightBadgeW - 16.0 * s,
      );

      // Left header: mini icon + "FULOOK SCAN" badge + timestamp
      final headerParts = <String>[
        'FULOOK SCAN',
        if (settings.showDateTime || forceFooter)
          '${FulookWatermarkFormatter.formatTime(timestamp, settings)} • ${FulookWatermarkFormatter.formatShortDate(timestamp)}',
      ];
      final iconBox = 16.0 * s;
      final iconGap = 7.0 * s;

      final headerTp = TextPainter(
        text: TextSpan(
          children: [
            TextSpan(
              text: headerParts.first,
              style: TextStyle(
                color: const Color(0xFF0F172A),
                fontSize: 15.0 * s,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.7 * s,
              ),
            ),
            if (headerParts.length > 1)
              TextSpan(
                text: '   ${headerParts[1]}',
                style: TextStyle(
                  color: const Color(0xFF334155),
                  fontSize: 14.0 * s,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(60.0 * s, leftMaxW - iconBox - iconGap));
      painters.add(headerTp);

      final headerRowH = math.max(iconBox, headerTp.height);

      // Optional GPS coordinates / altitude / compass / address / project / inspector
      final telemetryParts = <String>[
        if (settings.showCoordinates &&
            position != null &&
            position.latitude.isFinite &&
            position.longitude.isFinite &&
            (position.latitude != 0.0 || position.longitude != 0.0))
          LocationService.formatCoordinatesWithFormat(
            position,
            settings.coordinateFormat,
          ),
        if (settings.showAltitude &&
            position != null &&
            position.altitude.isFinite &&
            position.altitude != 0.0)
          LocationService.formatAltitudeFromNum(position.altitude),
        if (settings.showHeading &&
            compassHeading != null &&
            compassHeading.isFinite &&
            compassHeading >= 0)
          LocationService.formatHeading(compassHeading),
      ];

      final resolvedAddr = settings.showAddress
          ? FulookWatermarkFormatter.resolveDisplayAddress(
              settings: settings,
              position: position,
              address: address,
              includePendingPlaceholder: false,
            ).text
          : '';

      final effInspector = (inspectorName ?? settings.inspectorName).trim();
      final effProject = (projectName ?? settings.projectName).trim();
      final showInsp = effInspector.isNotEmpty &&
          (settings.showInspector ||
              (inspectorName != null && inspectorName.trim().isNotEmpty));
      final showProj = effProject.isNotEmpty &&
          (settings.showProject ||
              (projectName != null && projectName.trim().isNotEmpty));

      final detailLines = <String>[
        if (resolvedAddr.isNotEmpty) resolvedAddr,
        if (telemetryParts.isNotEmpty) telemetryParts.join(' • '),
        if (showInsp || showProj)
          [
            if (showInsp) effInspector,
            if (showProj) effProject,
          ].join(' • '),
      ];

      TextPainter? detailTp;
      if (detailLines.isNotEmpty) {
        detailTp = TextPainter(
          text: TextSpan(
            text: detailLines.join('\n'),
            style: TextStyle(
              color: const Color(0xFF475569),
              fontSize: 13.0 * s,
              fontWeight: FontWeight.w500,
              height: 1.28,
            ),
          ),
          textDirection: ui.TextDirection.ltr,
          maxLines: 3,
          ellipsis: '…',
        )..layout(maxWidth: leftMaxW);
        painters.add(detailTp);
      }

      final leftGap = detailTp != null ? 5.0 * s : 0.0;
      final leftTotalH = headerRowH + leftGap + (detailTp?.height ?? 0.0);
      final footerH = math
          .max(62.0 * s, math.max(leftTotalH, rightBadgeH) + padY * 2)
          .ceil();

      outW = docW;
      outH = docH + footerH;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);

      // Base ground
      canvas.drawRect(
        Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
        Paint()..color = Colors.white,
      );

      // Crisp scanned document above footer (100% untouched)
      canvas.drawImage(docImage, Offset.zero, Paint());

      // Scan Footer Strip below document
      final footerTop = docH.toDouble();
      canvas.drawRect(
        Rect.fromLTWH(0, footerTop, outW.toDouble(), footerH.toDouble()),
        Paint()..color = const Color(0xFFF8FAFC),
      );
      canvas.drawLine(
        Offset(0, footerTop),
        Offset(outW.toDouble(), footerTop),
        Paint()
          ..color = const Color(0xFFE2E8F0)
          ..strokeWidth = math.max(1.0, 1.2 * s),
      );

      // Left column content
      final leftTop = footerTop + (footerH - leftTotalH) / 2.0;
      final iconRect = Rect.fromLTWH(
        padX,
        leftTop + (headerRowH - iconBox) / 2.0,
        iconBox,
        iconBox,
      );
      if (logoImage != null) {
        canvas.drawImageRect(
          logoImage,
          Rect.fromLTWH(
            0,
            0,
            logoImage.width.toDouble(),
            logoImage.height.toDouble(),
          ),
          iconRect,
          Paint()..filterQuality = FilterQuality.high,
        );
      } else {
        // Minimal geometric pin badge when logo asset is unavailable
        canvas.drawRRect(
          RRect.fromRectAndRadius(iconRect, Radius.circular(4.0 * s)),
          Paint()..color = const Color(0xFF059669),
        );
        canvas.drawCircle(
          iconRect.center,
          iconBox * 0.22,
          Paint()..color = Colors.white,
        );
      }

      headerTp.paint(
        canvas,
        Offset(
          padX + iconBox + iconGap,
          leftTop + (headerRowH - headerTp.height) / 2.0,
        ),
      );

      if (detailTp != null) {
        detailTp.paint(
          canvas,
          Offset(padX, leftTop + headerRowH + leftGap),
        );
      }

      // Right SHA-256 verification badge + subtle corner seal mark
      final badgeLeft = outW - padX - rightBadgeW;
      final badgeTop = footerTop + (footerH - rightBadgeH) / 2.0;
      final badgeRRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(badgeLeft, badgeTop, rightBadgeW, rightBadgeH),
        Radius.circular(8.0 * s),
      );
      canvas.drawRRect(
        badgeRRect,
        Paint()..color = const Color(0xFFECFDF5),
      );
      canvas.drawRRect(
        badgeRRect,
        Paint()
          ..color = const Color(0xFFA7F3D0)
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.0, 1.0 * s),
      );

      final checkCenter = Offset(
        badgeLeft + badgePadX + sealIconSize / 2.0,
        badgeTop + rightBadgeH / 2.0,
      );
      canvas.drawCircle(
        checkCenter,
        sealIconSize / 2.0,
        Paint()..color = const Color(0xFF059669),
      );
      final checkPath = Path()
        ..moveTo(
          checkCenter.dx - sealIconSize * 0.24,
          checkCenter.dy + sealIconSize * 0.02,
        )
        ..lineTo(
          checkCenter.dx - sealIconSize * 0.04,
          checkCenter.dy + sealIconSize * 0.22,
        )
        ..lineTo(
          checkCenter.dx + sealIconSize * 0.28,
          checkCenter.dy - sealIconSize * 0.18,
        );
      canvas.drawPath(
        checkPath,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.2, 1.6 * s)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );

      badgeTp.paint(
        canvas,
        Offset(
          badgeLeft + badgePadX + sealIconSize + sealGap,
          badgeTop + (rightBadgeH - badgeTp.height) / 2.0,
        ),
      );

      // Subtle corner seal accent mark at bottom-right edge
      final sealCorner = Path()
        ..moveTo(outW.toDouble(), outH - 12.0 * s)
        ..lineTo(outW.toDouble(), outH.toDouble())
        ..lineTo(outW - 12.0 * s, outH.toDouble())
        ..close();
      canvas.drawPath(
        sealCorner,
        Paint()..color = const Color(0x33059669),
      );

      picture = recorder.endRecording();
      outImage = await picture.toImage(outW, outH);
      final raw = await outImage.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (raw == null) return scanBytes;
      rgbaBytes = raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
    } finally {
      for (final tp in painters) {
        tp.dispose();
      }
      codec?.dispose();
      docImage?.dispose();
      outImage?.dispose();
      picture?.dispose();
    }

    return _encodeRgbaToJpegBytes(
      rgbaBytes,
      width: outW,
      height: outH,
      fallbackBytes: scanBytes,
    );
  }

  Future<_CanvasRenderResult> _renderToRgba({
    required Uint8List imageBytes,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    DateTime? timestamp,
    GnssSnapshot? gnss,
    EnvironmentData? env,
    String? shortHash,
    int? photoNumber,
    bool mirrorPhoto = false,
  }) async {
    ui.Codec? codec;
    ui.Image? photo;
    ui.Picture? picture;
    ui.Image? stamped;
    _PreparedWatermark? prepared;

    try {
      codec = await ui.instantiateImageCodec(imageBytes);
      final frame = await codec.getNextFrame();
      photo = frame.image;
      if (photo.width <= 0 || photo.height <= 0) {
        return const _CanvasRenderResult(skippedNoOp: true);
      }

      final isLandscape = photo.width > photo.height;
      double? targetRatio = settings.aspectRatio.portraitRatio;
      if (targetRatio != null && isLandscape) {
        targetRatio = 1.0 / targetRatio;
      }

      double outputWidth = photo.width.toDouble();
      double outputHeight = photo.height.toDouble();
      Rect srcRect = Rect.fromLTWH(0, 0, outputWidth, outputHeight);
      bool needsCrop = false;

      if (targetRatio != null) {
        final currentRatio = outputWidth / outputHeight;
        if (currentRatio > targetRatio + 0.01) {
          final cropWidth = outputHeight * targetRatio;
          srcRect = Rect.fromLTWH(
            (outputWidth - cropWidth) / 2.0,
            0,
            cropWidth,
            outputHeight,
          );
          outputWidth = cropWidth;
          needsCrop = true;
        } else if (currentRatio < targetRatio - 0.01) {
          final cropHeight = outputWidth / targetRatio;
          srcRect = Rect.fromLTWH(
            0,
            (outputHeight - cropHeight) / 2.0,
            outputWidth,
            cropHeight,
          );
          outputHeight = cropHeight;
          needsCrop = true;
        }
      }

      final filterMatrix = settings.colorFilter.colorMatrix;

      final hasCompassBurn =
          settings.showCompassHud &&
          compassHeading != null &&
          compassHeading.isFinite;

      // Fast-path: watermark & compass HUD OFF, no aspect-ratio crop needed, no mirror, no color filter, already JPEG
      if (!settings.showWatermark &&
          !hasCompassBurn &&
          !needsCrop &&
          !mirrorPhoto &&
          filterMatrix == null &&
          _isJpegBytes(imageBytes)) {
        return const _CanvasRenderResult(skippedNoOp: true);
      }

      final outW = outputWidth.round().clamp(1, 16384);
      final outH = outputHeight.round().clamp(1, 16384);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final dstRect = Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble());
      canvas.drawRect(dstRect, Paint()..color = Colors.black);
      final photoPaint = Paint()..filterQuality = FilterQuality.high;
      if (filterMatrix != null) {
        photoPaint.colorFilter = ColorFilter.matrix(filterMatrix);
      }
      if (mirrorPhoto) {
        canvas.save();
        canvas.translate(outW.toDouble(), 0);
        canvas.scale(-1.0, 1.0);
        canvas.drawImageRect(
          photo,
          srcRect,
          dstRect,
          photoPaint,
        );
        canvas.restore();
      } else {
        canvas.drawImageRect(
          photo,
          srcRect,
          dstRect,
          photoPaint,
        );
      }

      if (settings.showWatermark || hasCompassBurn) {
        final minDim = math.min(outW.toDouble(), outH.toDouble());
        final frameScale =
            (minDim / FulookWatermarkFormatter.referenceShortEdge)
                .clamp(0.35, 24.0)
                .toDouble();
        final margin = (minDim * FulookWatermarkFormatter.marginFraction)
            .clamp(8.0, minDim * 0.25)
            .toDouble();

        if (settings.showWatermark) {
          final availableTextWidth = math.max(1.0, outW - margin * 2);
          final maxTextWidth = math
              .min(
                availableTextWidth,
                minDim * FulookWatermarkFormatter.maxWidthFraction,
              )
              .toDouble();

          prepared = await _prepareWatermark(
            settings: settings,
            scale: frameScale,
            maxTextWidth: maxTextWidth,
            position: position,
            address: address,
            compassHeading: compassHeading,
            timestamp: timestamp,
            gnss: gnss,
            env: env,
            shortHash: shortHash,
            photoNumber: photoNumber,
          );

          if (!prepared.isEmpty) {
            final double startX;
            final double startY;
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

            prepared.paint(
              canvas,
              Offset(
                startX.clamp(0.0, math.max(0.0, outW - prepared.totalWidth)),
                startY.clamp(0.0, math.max(0.0, outH - prepared.totalHeight)),
              ),
            );
          }
        }

        if (hasCompassBurn) {
          _paintCompassHudOnCanvas(
            canvas,
            outW: outW,
            margin: margin,
            s: frameScale,
            headingDeg: compassHeading,
            settings: settings,
          );
        }
      }

      picture = recorder.endRecording();
      stamped = await picture.toImage(outW, outH);

      final rawData = await stamped.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (rawData != null) {
        return _CanvasRenderResult(
          rgbaBytes: rawData.buffer.asUint8List(
            rawData.offsetInBytes,
            rawData.lengthInBytes,
          ),
          width: outW,
          height: outH,
        );
      }

      final pngData = await stamped.toByteData(format: ui.ImageByteFormat.png);
      if (pngData != null) {
        return _CanvasRenderResult(
          fallbackPngBytes: pngData.buffer.asUint8List(
            pngData.offsetInBytes,
            pngData.lengthInBytes,
          ),
          width: outW,
          height: outH,
        );
      }
      return const _CanvasRenderResult(skippedNoOp: true);
    } catch (e) {
      debugPrint('WatermarkService canvas error: $e');
      return const _CanvasRenderResult(skippedNoOp: true);
    } finally {
      prepared?.dispose();
      stamped?.dispose();
      picture?.dispose();
      photo?.dispose();
      codec?.dispose();
    }
  }

  Future<_PreparedWatermark> _prepareWatermark({
    required SettingsModel settings,
    required double scale,
    required double maxTextWidth,
    Position? position,
    String? address,
    double? compassHeading,
    DateTime? timestamp,
    GnssSnapshot? gnss,
    EnvironmentData? env,
    String? shortHash,
    int? photoNumber,
  }) async {
    if (!settings.showWatermark) return const _PreparedWatermark.empty();

    final cleanHash = shortHash?.trim() ?? '';
    final cleanBrand = settings.appName.trim().toUpperCase();
    final cleanProject = settings.projectName.trim();
    final cleanInspector = settings.inspectorName.trim();
    final cleanAddress = FulookWatermarkFormatter.resolveDisplayAddress(
      settings: settings,
      position: position,
      address: address,
      includePendingPlaceholder: false,
    ).text;
    final cleanNote = settings.customNote.trim();

    final hasCustomLogo = settings.customLogoBase64.trim().isNotEmpty;
    final showBrand =
        settings.showAppName && (cleanBrand.isNotEmpty || hasCustomLogo);
    final showProject = settings.showProject && cleanProject.isNotEmpty;
    final showInspector = settings.showInspector && cleanInspector.isNotEmpty;
    final showAddress = settings.showAddress && cleanAddress.isNotEmpty;
    final showNote = settings.showCustomNote && cleanNote.isNotEmpty;
    final showHashRow = settings.showHash && cleanHash.isNotEmpty;

    final telemetryItems = FulookWatermarkFormatter.buildTelemetryItems(
      settings: settings,
      position: position,
      compassHeading: compassHeading,
      gnss: gnss,
      env: env,
      photoNumber: photoNumber,
      isCapture: true,
    );

    final hasContent = showBrand ||
        settings.showDateTime ||
        telemetryItems.isNotEmpty ||
        showAddress ||
        showNote ||
        showProject ||
        showInspector ||
        showHashRow;

    if (!hasContent) return const _PreparedWatermark.empty();

    final logoImage = showBrand ? await _getLogoImage(settings) : null;
    final now = timestamp ?? DateTime.now();
    final rawFontScale = settings.fontScalePercent;
    final clusterScale =
        (rawFontScale.isFinite ? rawFontScale : 100.0).clamp(60.0, 180.0) /
            100.0;
    final s = scale * clusterScale;
    final fs = s;
    final styleIndex = settings.watermarkStyle.clamp(0, 4);
    final accentColor = Color(settings.accentBarColorValue);
    final shadows = FulookWatermarkFormatter.shadowsFor(settings.shadowStyle, s);
    final rawBgOpacity = settings.stampBgOpacity;
    final bgOpacity =
        (rawBgOpacity.isFinite ? rawBgOpacity : 0.0).clamp(0.0, 0.65);

    final padX = bgOpacity > 0.005 ? 12.0 * s : 0.0;
    final padY = bgOpacity > 0.005 ? 10.0 * s : 0.0;
    final innerMaxW = math.max(40.0, maxTextWidth - padX * 2);

    final isRightAligned =
        settings.watermarkPosition == WatermarkPosition.topRight ||
            settings.watermarkPosition == WatermarkPosition.bottomRight;
    final textAlign = isRightAligned ? TextAlign.right : TextAlign.left;

    final painters = <TextPainter>[];
    final drawOps = <_CanvasDrawOp>[];

    TextPainter makePainter(
      InlineSpan span, {
      double? maxW,
      TextAlign? align,
      int? maxLines,
      String? ellipsis,
    }) {
      final tp = TextPainter(
        text: span,
        textDirection: ui.TextDirection.ltr,
        textAlign: align ?? textAlign,
        maxLines: maxLines,
        ellipsis: ellipsis,
      );
      tp.layout(maxWidth: maxW ?? innerMaxW);
      painters.add(tp);
      return tp;
    }

    final miniMapSize = styleIndex == 4
        ? math.min(64.0 * s, math.max(24.0, innerMaxW * 0.38))
        : 0.0;
    final miniMapGap = styleIndex == 4 ? 10.0 * s : 0.0;
    final textColumnMaxW = styleIndex == 4
        ? math.max(40.0, innerMaxW - miniMapSize - miniMapGap)
        : innerMaxW;

    final colBlocks = <({
      double height,
      double width,
      double bottomGap,
      void Function(Canvas, double x, double y, double colW) paint,
    })>[];

    void addTextBlock(
      String text,
      TextStyle style, {
      int? maxLines,
      String? ellipsis,
      double? bottomGap,
    }) {
      final tp = makePainter(
        TextSpan(text: text, style: style),
        maxW: textColumnMaxW,
        maxLines: maxLines,
        ellipsis: ellipsis,
      );
      colBlocks.add((
        height: tp.height,
        width: tp.width,
        bottomGap: bottomGap ?? 2.5 * s,
        paint: (Canvas canvas, double x, double y, double colW) {
          final tx = isRightAligned ? (x + colW - tp.width) : x;
          tp.paint(canvas, Offset(tx, y));
        },
      ));
    }

    // 1. Top badge row (Brand logo & name only; project renders below inspector without background)
    if (showBrand) {
      final rawLogoPercent = settings.logoSizePercent;
      final logoScale =
          (rawLogoPercent.isFinite ? rawLogoPercent : 100.0).clamp(40.0, 300.0) /
              100.0;
      final rawIconSize = 18.0 * s * logoScale;
      final iconGap = cleanBrand.isNotEmpty ? 6.0 * s : 0.0;
      final maxIconSize = cleanBrand.isNotEmpty
          ? math.max(12.0 * s, textColumnMaxW - iconGap - 24.0 * fs)
          : textColumnMaxW;
      final iconSize = math.min(rawIconSize, maxIconSize);

      final brandTp = cleanBrand.isNotEmpty
          ? makePainter(
              TextSpan(
                text: cleanBrand,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 11.0 * fs,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.0 * fs,
                  height: 1.1,
                  shadows: shadows,
                ),
              ),
              maxW: math.max(
                1.0,
                textColumnMaxW - (logoImage != null ? iconSize + iconGap : 0.0),
              ),
              maxLines: 1,
              ellipsis: '…',
            )
          : null;

      final brandW = (logoImage != null ? iconSize + iconGap : 0.0) +
          (brandTp?.width ?? 0.0);
      final brandH = logoImage != null
          ? math.max(iconSize, brandTp?.height ?? 0.0)
          : (brandTp?.height ?? 0.0);

      colBlocks.add((
        height: brandH,
        width: brandW,
        bottomGap: 4.0 * s,
        paint: (Canvas canvas, double x, double y, double colW) {
          final bx = isRightAligned ? (x + colW - brandW) : x;
          if (logoImage != null) {
            final imgW = logoImage.width.toDouble();
            final imgH = logoImage.height.toDouble();
            final fitScale = math.min(iconSize / imgW, iconSize / imgH);
            final drawW = imgW * fitScale;
            final drawH = imgH * fitScale;
            final boxRect = Rect.fromLTWH(
              bx,
              y + (brandH - iconSize) / 2.0,
              iconSize,
              iconSize,
            );
            final dst = Rect.fromLTWH(
              bx + (iconSize - drawW) / 2.0,
              y + (brandH - drawH) / 2.0,
              drawW,
              drawH,
            );
            canvas.save();
            canvas.clipRRect(
              RRect.fromRectAndRadius(boxRect, Radius.circular(4.0 * s)),
            );
            canvas.drawImageRect(
              logoImage,
              Rect.fromLTWH(0, 0, imgW, imgH),
              dst,
              Paint()
                ..filterQuality = FilterQuality.high
                ..isAntiAlias = true,
            );
            canvas.restore();
            if (brandTp != null) {
              brandTp.paint(
                canvas,
                Offset(bx + iconSize + iconGap, y + (brandH - brandTp.height) / 2.0),
              );
            }
          } else if (brandTp != null) {
            brandTp.paint(canvas, Offset(bx, y + (brandH - brandTp.height) / 2.0));
          }
        },
      ));
    }

    // 2. Date & Time block
    final timeStr = FulookWatermarkFormatter.formatTime(now, settings);
    if (settings.showDateTime) {
      if (styleIndex == 0 || styleIndex == 2 || styleIndex == 3) {
        final clockSize =
            (styleIndex == 0 ? 38.0 : (styleIndex == 3 ? 32.0 : 26.0)) * fs;
        final clockTp = makePainter(
          TextSpan(
            text: timeStr,
            style: TextStyle(
              color: Colors.white,
              fontSize: clockSize,
              fontWeight: FontWeight.w700,
              fontFamily: styleIndex == 2 ? 'monospace' : null,
              height: 1.0,
              letterSpacing: styleIndex == 2 ? 0.0 : -0.8 * fs,
              fontFeatures: const [ui.FontFeature.tabularFigures()],
              shadows: shadows,
            ),
          ),
          maxW: double.infinity,
          align: TextAlign.left,
          maxLines: 1,
        );

        final barW = 3.0 * s;
        final barH = (styleIndex == 2 ? 24.0 : (styleIndex == 3 ? 26.0 : 30.0)) * fs;
        final gap = (styleIndex == 0 ? 10.0 : (styleIndex == 3 ? 9.0 : 8.0)) * s;

        final TextPainter metaTp;
        if (styleIndex == 2) {
          final dashDate =
              FulookWatermarkFormatter.formatShortDate(now, sep: '-');
          final dayShort = FulookWatermarkFormatter.weekdayVi(now, short: true);
          final accText = (position != null &&
                  position.accuracy.isFinite &&
                  position.accuracy > 0)
              ? LocationService.formatAccuracy(position.accuracy)
              : '';
          final gnssLine = [
            if (gnss != null && gnss.totalCount > 0)
              'GNSS ${gnss.usedCount}/${gnss.totalCount}'
            else
              'GNSS FIX',
            if (accText.isNotEmpty) accText,
          ].join(' ');
          metaTp = makePainter(
            TextSpan(
              children: [
                TextSpan(
                  text: settings.showWeekday
                      ? '$dashDate ($dayShort)\n'
                      : '$dashDate\n',
                  style: TextStyle(
                    color: const Color(0xFFF8FAFC),
                    fontSize: 11.2 * fs,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'monospace',
                    shadows: shadows,
                  ),
                ),
                TextSpan(
                  text: gnssLine,
                  style: TextStyle(
                    color: const Color(0xFFF8FAFC),
                    fontSize: 10.5 * fs,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                    shadows: shadows,
                  ),
                ),
              ],
            ),
            maxW: double.infinity,
          );
        } else {
          final dateStr = FulookWatermarkFormatter.formatEditorialDate(now);
          final weekdayStr = FulookWatermarkFormatter.weekdayVi(now);
          final subLine = styleIndex == 3
              ? [
                  if (settings.showWeekday) weekdayStr,
                  if (showInspector) cleanInspector,
                ].join(' · ')
              : (settings.showWeekday ? weekdayStr : '');

          metaTp = makePainter(
            TextSpan(
              children: [
                TextSpan(
                  text: subLine.isNotEmpty ? '$dateStr\n' : dateStr,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: (styleIndex == 3 ? 12.0 : 12.5) * fs,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    shadows: shadows,
                  ),
                ),
                if (subLine.isNotEmpty)
                  TextSpan(
                    text: subLine,
                    style: TextStyle(
                      color: const Color(0xFFF8FAFC),
                      fontSize: (styleIndex == 3 ? 11.0 : 11.5) * fs,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                      shadows: shadows,
                    ),
                  ),
              ],
            ),
            maxW: double.infinity,
          );
        }

        final rawRowW = clockTp.width + gap + barW + gap + metaTp.width;
        final rawRowH = math.max(clockTp.height, math.max(barH, metaTp.height));
        final rowScale =
            rawRowW > textColumnMaxW ? (textColumnMaxW / rawRowW) : 1.0;
        final rowW = rawRowW * rowScale;
        final rowH = rawRowH * rowScale;
        final mirrorRow = isRightAligned && styleIndex == 0;

        colBlocks.add((
          height: rowH,
          width: rowW,
          bottomGap: 4.0 * s,
          paint: (Canvas canvas, double x, double y, double colW) {
            final startX = isRightAligned ? (x + colW - rowW) : x;
            canvas.save();
            canvas.translate(startX, y);
            if (rowScale < 1.0) canvas.scale(rowScale);
            final leftTp = mirrorRow ? metaTp : clockTp;
            final rightTp = mirrorRow ? clockTp : metaTp;
            leftTp.paint(canvas, Offset(0, (rawRowH - leftTp.height) / 2.0));
            final bx = leftTp.width + gap;
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromLTWH(bx, (rawRowH - barH) / 2.0, barW, barH),
                Radius.circular(2.0 * s),
              ),
              Paint()..color = accentColor,
            );
            rightTp.paint(
              canvas,
              Offset(bx + barW + gap, (rawRowH - rightTp.height) / 2.0),
            );
            canvas.restore();
          },
        ));
      } else {
        final shortDate = FulookWatermarkFormatter.formatShortDate(now);
        final dayShort = FulookWatermarkFormatter.weekdayVi(now, short: true);
        final dateMeta =
            settings.showWeekday ? '$shortDate · $dayShort' : shortDate;
        final tp = makePainter(
          TextSpan(
            children: [
              TextSpan(
                text: '$timeStr  ',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: (styleIndex == 1 ? 30.0 : 26.0) * fs,
                  fontWeight: FontWeight.w700,
                  height: 1.05,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                  shadows: shadows,
                ),
              ),
              TextSpan(
                text: dateMeta,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: (styleIndex == 1 ? 12.0 : 11.2) * fs,
                  fontWeight: FontWeight.w700,
                  shadows: shadows,
                ),
              ),
            ],
          ),
          maxW: textColumnMaxW,
        );
        colBlocks.add((
          height: tp.height,
          width: tp.width,
          bottomGap: 4.0 * s,
          paint: (Canvas canvas, double x, double y, double colW) {
            tp.paint(canvas, Offset(isRightAligned ? (x + colW - tp.width) : x, y));
          },
        ));
      }
    }

    // 3. Address & telemetry

    void addAddress() {
      if (!showAddress) return;
      addTextBlock(
        cleanAddress,
        TextStyle(
          color: Colors.white,
          fontSize: (styleIndex == 0
                  ? 13.0
                  : (styleIndex == 4 ? 12.0 : (styleIndex == 2 ? 12.2 : 12.5))) *
              fs,
          fontWeight: FontWeight.w700,
          height: 1.3,
          shadows: shadows,
        ),
        maxLines: 3,
        ellipsis: '…',
      );
    }

    void addTelemetry() {
      if (telemetryItems.isEmpty) return;
      addTextBlock(
        telemetryItems.join(styleIndex == 2 ? ' | ' : ' • '),
        TextStyle(
          color: styleIndex == 2 ? Colors.white : const Color(0xFFF8FAFC),
          fontSize: (styleIndex == 0 ? 11.2 : 10.8) * fs,
          fontFamily: styleIndex == 2 ? 'monospace' : null,
          fontWeight: FontWeight.w600,
          height: 1.28,
          shadows: shadows,
        ),
        maxLines: 3,
        ellipsis: '…',
      );
    }

    if (styleIndex == 2) {
      addTelemetry();
      addAddress();
    } else {
      addAddress();
      addTelemetry();
    }

    // 4. Inspector / Project (below inspector, backgroundless) / Note / Hash
    final metaFontSize =
        (styleIndex == 1 ? 10.5 : (styleIndex == 3 ? 11.0 : 10.8)) * fs;
    final metaStyle = TextStyle(
      color: const Color(0xFFF8FAFC),
      fontSize: metaFontSize,
      fontFamily: styleIndex == 2 ? 'monospace' : null,
      fontWeight: FontWeight.w600,
      shadows: shadows,
    );

    final String? inspectorLabel;
    if (!showInspector) {
      inspectorLabel = null;
    } else if (styleIndex == 1) {
      inspectorLabel = cleanInspector;
    } else if (styleIndex == 3) {
      inspectorLabel =
          settings.showDateTime ? null : 'Kiểm định: $cleanInspector';
    } else {
      inspectorLabel =
          styleIndex == 2 ? 'NV: $cleanInspector' : 'Người chụp: $cleanInspector';
    }

    final String? projectLabel = !showProject
        ? null
        : (styleIndex == 1 ? cleanProject : 'Dự án: $cleanProject');

    if (inspectorLabel != null) {
      addTextBlock(
        inspectorLabel,
        metaStyle,
        maxLines: 1,
        ellipsis: '…',
        bottomGap: (styleIndex == 1 && showProject ? 2.0 : 2.5) * s,
      );
    }
    if (projectLabel != null) {
      addTextBlock(
        projectLabel,
        metaStyle,
        maxLines: 1,
        ellipsis: '…',
        bottomGap: 2.5 * s,
      );
    }

    if (showNote) {
      addTextBlock(
        styleIndex == 2 ? 'NOTE: $cleanNote' : '“$cleanNote”',
        TextStyle(
          color: const Color(0xFFF8FAFC),
          fontSize: 11.2 * fs,
          fontStyle: FontStyle.italic,
          fontWeight: FontWeight.w600,
          height: 1.28,
          shadows: shadows,
        ),
        maxLines: 2,
        ellipsis: '…',
      );
    }

    if (showHashRow) {
      addTextBlock(
        cleanHash,
        TextStyle(
          color: const Color(0xFFF8FAFC),
          fontSize: 9.8 * fs,
          fontWeight: FontWeight.w600,
          fontFamily: 'monospace',
          letterSpacing: 0.2 * fs,
          shadows: shadows,
        ),
        maxLines: 1,
        ellipsis: '…',
      );
    }

    if (colBlocks.isEmpty) return const _PreparedWatermark.empty();

    double colW = 0;
    double colH = 0;
    for (int i = 0; i < colBlocks.length; i++) {
      colW = math.max(colW, colBlocks[i].width);
      colH += colBlocks[i].height;
      if (i < colBlocks.length - 1) colH += colBlocks[i].bottomGap;
    }

    double contentW = colW;
    double contentH = colH;

    if (styleIndex == 4) {
      contentW = miniMapSize + miniMapGap + colW;
      contentH = math.max(miniMapSize, colH);
      drawOps.add((Canvas canvas, Offset origin) {
        final mapX = isRightAligned ? (origin.dx + colW + miniMapGap) : origin.dx;
        final mapY = origin.dy + (contentH - miniMapSize) / 2.0;
        final mapRect = Rect.fromLTWH(mapX, mapY, miniMapSize, miniMapSize);
        final mapRRect =
            RRect.fromRectAndRadius(mapRect, Radius.circular(11.0 * s));

        canvas.save();
        canvas.clipRRect(mapRRect);
        paintOfflineMiniVectorMap(
          canvas: canvas,
          rect: mapRect,
          latitude: position?.latitude ?? 21.0361,
          longitude: position?.longitude ?? 105.7908,
          accentColor: accentColor,
        );
        canvas.restore();

        canvas.drawRRect(
          mapRRect,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.78)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2 * s,
        );

        final textStartX =
            isRightAligned ? origin.dx : (origin.dx + miniMapSize + miniMapGap);
        double curY = origin.dy + (contentH - colH) / 2.0;
        for (int i = 0; i < colBlocks.length; i++) {
          final b = colBlocks[i];
          b.paint(canvas, textStartX, curY, colW);
          curY += b.height + (i < colBlocks.length - 1 ? b.bottomGap : 0.0);
        }
      });
    } else {
      drawOps.add((Canvas canvas, Offset origin) {
        double curY = origin.dy;
        for (int i = 0; i < colBlocks.length; i++) {
          final b = colBlocks[i];
          b.paint(canvas, origin.dx, curY, colW);
          curY += b.height + (i < colBlocks.length - 1 ? b.bottomGap : 0.0);
        }
      });
    }

    final shadowBlurMax = shadows.isNotEmpty
        ? shadows
            .map((sh) => sh.blurRadius * 2.5 + sh.offset.distance)
            .reduce(math.max)
        : 6.0;

    return _PreparedWatermark(
      painters,
      drawOps,
      contentWidth: contentW,
      contentHeight: contentH,
      cardPaddingX: padX,
      cardPaddingY: padY,
      cardRadius: 12.0 * s,
      bgOpacity: bgOpacity,
      totalWidth: contentW + padX * 2,
      totalHeight: contentH + padY * 2,
      shadowPad: shadowBlurMax + 6.0,
    );
  }

  /// Render transparent watermark PNG for MP4 burn-in, or null if watermark is OFF/empty.
  Future<File?> renderWatermarkOverlayPng({
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    DateTime? timestamp,
    GnssSnapshot? gnss,
    EnvironmentData? env,
    String? shortHash,
    int? photoNumber,
    int width = 720,
  }) async {
    if (kIsWeb || !settings.showWatermark) return null;

    _PreparedWatermark? prepared;
    ui.Picture? picture;
    ui.Image? outImage;

    try {
      final refWidth = width.clamp(240, 3840).toDouble();
      final frameScale =
          (refWidth / FulookWatermarkFormatter.referenceShortEdge)
              .clamp(0.35, 24.0)
              .toDouble();
      final margin = (refWidth * FulookWatermarkFormatter.marginFraction)
          .clamp(8.0, refWidth * 0.25)
          .toDouble();
      final availableTextWidth = math.max(1.0, refWidth - margin * 2);
      final maxTextWidth = math
          .min(
            availableTextWidth,
            refWidth * FulookWatermarkFormatter.maxWidthFraction,
          )
          .toDouble();

      prepared = await _prepareWatermark(
        settings: settings,
        scale: frameScale,
        maxTextWidth: maxTextWidth,
        position: position,
        address: address,
        compassHeading: compassHeading,
        timestamp: timestamp,
        gnss: gnss,
        env: env,
        shortHash: shortHash,
        photoNumber: photoNumber,
      );

      if (prepared.isEmpty) return null;

      final pad = prepared.shadowPad.ceilToDouble();
      final imgWidth = (prepared.totalWidth + pad * 2).ceil().clamp(2, 4096);
      final imgHeight = (prepared.totalHeight + pad * 2).ceil().clamp(2, 4096);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      prepared.paint(canvas, Offset(pad, pad));

      picture = recorder.endRecording();
      outImage = await picture.toImage(imgWidth, imgHeight);
      final byteData = await outImage.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return null;

      Directory tempDir;
      try {
        tempDir = await getTemporaryDirectory();
      } catch (_) {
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
        flush: false,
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

  void _paintCompassHudOnCanvas(
    Canvas canvas, {
    required int outW,
    required double margin,
    required double s,
    required double headingDeg,
    required SettingsModel settings,
  }) {
    final normalized = ((headingDeg % 360) + 360) % 360;
    final deg = normalized.round() % 360;
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    final dir = dirs[((normalized + 22.5) / 45.0).floor() % 8];

    final dialSize = 26.0 * s;
    final hPad = settings.compassHudBackground ? 10.0 * s : 2.0 * s;
    final vPad = settings.compassHudBackground ? 5.0 * s : 2.0 * s;
    final gap = 6.0 * s;

    const textShadows = [
      Shadow(
        color: Color(0xCC000000),
        blurRadius: 6,
        offset: Offset(0, 1),
      ),
    ];

    final tp = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(
            text: '$deg° ',
            style: TextStyle(
              color: Colors.white,
              fontSize: 13.5 * s,
              fontWeight: FontWeight.w800,
              shadows: settings.compassHudBackground ? null : textShadows,
            ),
          ),
          TextSpan(
            text: dir,
            style: TextStyle(
              color: dir == 'N'
                  ? const Color(0xFFFF6B6B)
                  : Colors.white.withValues(alpha: 0.92),
              fontSize: 13.0 * s,
              fontWeight: FontWeight.w800,
              shadows: settings.compassHudBackground ? null : textShadows,
            ),
          ),
        ],
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    final totalW = hPad * 2 + dialSize + gap + tp.width;
    final totalH = math.max(dialSize, tp.height) + vPad * 2;

    final bool placeTopLeft =
        settings.showWatermark &&
        settings.watermarkPosition == WatermarkPosition.topRight;
    final double x = placeTopLeft
        ? margin
        : math.max(margin, outW - margin - totalW);
    final double y = margin;

    if (settings.compassHudBackground) {
      final rrect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, totalW, totalH),
        Radius.circular(totalH / 2),
      );
      canvas.drawRRect(
        rrect,
        Paint()..color = const Color(0xA60B1120),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.22)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8 * s,
      );
    }

    final dialCenter = Offset(x + hPad + dialSize / 2, y + totalH / 2);
    final radius = dialSize / 2;
    canvas.drawCircle(
      dialCenter,
      radius,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.28)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      dialCenter,
      radius,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9 * s,
    );

    final dialAngle = -normalized * math.pi / 180.0;
    canvas.save();
    canvas.translate(dialCenter.dx, dialCenter.dy);
    canvas.rotate(dialAngle);
    for (int i = 0; i < 12; i++) {
      final a = (i * 30.0 - 90.0) * math.pi / 180.0;
      final isCardinal = i % 3 == 0;
      final r1 = radius * (isCardinal ? 0.72 : 0.82);
      final r2 = radius * 0.94;
      canvas.drawLine(
        Offset(math.cos(a) * r1, math.sin(a) * r1),
        Offset(math.cos(a) * r2, math.sin(a) * r2),
        Paint()
          ..color = i == 0
              ? const Color(0xFFFF6B6B)
              : Colors.white.withValues(alpha: isCardinal ? 0.88 : 0.45)
          ..strokeWidth = (isCardinal ? 1.4 : 0.8) * s
          ..strokeCap = StrokeCap.round,
      );
    }
    final northNeedle = Path()
      ..moveTo(0, -radius * 0.68)
      ..lineTo(radius * 0.16, 0)
      ..lineTo(-radius * 0.16, 0)
      ..close();
    canvas.drawPath(northNeedle, Paint()..color = const Color(0xFFFF5252));
    final southNeedle = Path()
      ..moveTo(0, radius * 0.68)
      ..lineTo(radius * 0.16, 0)
      ..lineTo(-radius * 0.16, 0)
      ..close();
    canvas.drawPath(
      southNeedle,
      Paint()..color = Colors.white.withValues(alpha: 0.88),
    );
    canvas.drawCircle(
      Offset.zero,
      radius * 0.12,
      Paint()..color = Colors.white,
    );
    canvas.restore();

    tp.paint(
      canvas,
      Offset(x + hPad + dialSize + gap, y + (totalH - tp.height) / 2),
    );
    tp.dispose();
  }
}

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
