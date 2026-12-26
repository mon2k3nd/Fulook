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
import '../l10n/app_strings.dart';
import '../models/settings_model.dart';
import '../widgets/fulook_watermark_widget.dart';
import 'location_service.dart';
import 'map_tile_cache_service.dart';
import 'seasonal_icon_service.dart';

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

class _PngEncodeRequest {
  final Uint8List straightRgbaBytes;
  final int width;
  final int height;

  const _PngEncodeRequest({
    required this.straightRgbaBytes,
    required this.width,
    required this.height,
  });
}

Uint8List _decodeBase64Isolate(String b64) => base64Decode(b64);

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

Uint8List _encodePngFromStraightRgba(_PngEncodeRequest req) {
  final image = img.Image.fromBytes(
    width: req.width,
    height: req.height,
    bytes: req.straightRgbaBytes.buffer,
    bytesOffset: req.straightRgbaBytes.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.rgba,
  );
  return Uint8List.fromList(img.encodePng(image, level: 2));
}

typedef _CanvasDrawOp = void Function(Canvas canvas, Offset contentOrigin);

class _LoadedMiniMapTiles {
  final MapTileCoord centerCoord;
  final double worldTileX;
  final double worldTileY;
  final Map<MapTileCoord, ui.Image> tiles;

  const _LoadedMiniMapTiles({
    required this.centerCoord,
    required this.worldTileX,
    required this.worldTileY,
    required this.tiles,
  });

  bool get isNotEmpty => tiles.isNotEmpty;

  void dispose() {
    for (final img in tiles.values) {
      img.dispose();
    }
    tiles.clear();
  }
}

class _PreparedWatermark {
  final List<TextPainter> _painters;
  final List<_CanvasDrawOp> _drawOps;
  final double contentWidth;
  final double contentHeight;
  final double cardPaddingX;
  final double cardPaddingY;
  final double cardRadius;
  final double bgOpacity;
  final Rect? bgRectOverride;
  final double totalWidth;
  final double totalHeight;
  final double shadowPad;
  final _LoadedMiniMapTiles? miniMapTiles;
  final ui.Image? logoImage;

  const _PreparedWatermark(
    this._painters,
    this._drawOps, {
    required this.contentWidth,
    required this.contentHeight,
    required this.cardPaddingX,
    required this.cardPaddingY,
    required this.cardRadius,
    required this.bgOpacity,
    this.bgRectOverride,
    required this.totalWidth,
    required this.totalHeight,
    required this.shadowPad,
    this.miniMapTiles,
    this.logoImage,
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
        bgRectOverride = null,
        totalWidth = 0,
        totalHeight = 0,
        shadowPad = 0,
        miniMapTiles = null,
        logoImage = null;

  bool get isEmpty => _drawOps.isEmpty || totalWidth <= 0 || totalHeight <= 0;

  void paint(Canvas canvas, Offset origin) {
    if (isEmpty) return;

    if (bgOpacity > 0.005) {
      final Rect cardRect = bgRectOverride != null
          ? bgRectOverride!.shift(origin)
          : Rect.fromLTWH(origin.dx, origin.dy, totalWidth, totalHeight);
      final rrect = RRect.fromRectAndRadius(
        cardRect,
        Radius.circular(cardRadius),
      );
      canvas.drawRRect(
        rrect,
        Paint()..color = const Color(0xFF0F172A).withValues(alpha: bgOpacity),
      );
    }

    final contentOrigin = bgRectOverride != null
        ? origin
        : Offset(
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
    miniMapTiles?.dispose();
    logoImage?.dispose();
  }
}

class _CanvasRenderResult {
  final Uint8List? rgbaBytes;
  final int width;
  final int height;
  final bool skippedNoOp;

  const _CanvasRenderResult({
    this.rgbaBytes,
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

  static const int _jpegQuality = 95;
  static const MethodChannel _imageEncodeChannel =
      MethodChannel('com.fulook.fulook/image_encode');

  static ui.Image? _cachedLogoImage;
  static String? _cachedLogoAssetPath;
  static Future<ui.Image?>? _logoLoadFuture;
  static String _cachedCustomLogoB64 = '';
  static ui.Image? _cachedCustomLogoImage;
  static String _customLogoLoadB64 = '';
  static Future<ui.Image?>? _customLogoLoadFuture;

  /// Disposes idle cached logo GPU textures on OS memory-pressure signals.
  static void trimMemoryCaches() {
    if (_logoLoadFuture == null && _cachedLogoImage != null) {
      final prev = _cachedLogoImage;
      _cachedLogoImage = null;
      prev?.dispose();
    }
    if (_customLogoLoadFuture == null && _cachedCustomLogoImage != null) {
      final prev = _cachedCustomLogoImage;
      _cachedCustomLogoImage = null;
      _cachedCustomLogoB64 = '';
      _customLogoLoadB64 = '';
      prev?.dispose();
    }
  }

  static String normalizeVietnamese(String str) => _normalizeVietnamese(str);

  /// Vulkan/Impeller-safe [ui.Picture] -> pixel buffer readback.
  ///
  /// Mitigates Flutter Engine Issue #196627 (`[Impeller][Android Vulkan]
  /// Image.toByteData after Picture.toImage intermittently returns a blank or
  /// stale texture; a second read is always correct`):
  /// - Performs a double-read Vulkan fence sync on Android (`Platform.isAndroid`).
  /// - For transparent overlays (`isTransparentOverlay: true`), rejects BOTH
  ///   stale screen/SaveLayer textures (opaque outer padding border) AND blank
  ///   unsynchronized textures (zero visible content pixels).
  /// - For opaque full-frame renders (`isTransparentOverlay: false`), verifies
  ///   non-blank output and readback stability across consecutive reads.
  static Future<Uint8List?> rasterizePictureVerified(
    ui.Picture picture, {
    required int width,
    required int height,
    ui.ImageByteFormat format = ui.ImageByteFormat.rawRgba,
    bool isTransparentOverlay = false,
  }) async {
    if (width <= 0 || height <= 0) return null;
    final int expectedLen = width * height * 4;
    final int maxAttempts = Platform.isAndroid ? 4 : 1;

    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      ui.Image? imgObj;
      try {
        imgObj = await picture.toImage(width, height);
        final bd1 = await imgObj.toByteData(format: format);
        final bytes1 = bd1?.buffer.asUint8List(
          bd1.offsetInBytes,
          bd1.lengthInBytes,
        );

        if (!Platform.isAndroid) {
          if (bytes1 != null && bytes1.length >= expectedLen) {
            return bytes1;
          }
          return null;
        }

        // Android Vulkan Impeller (#196627): second read forces render-pass sync.
        final bd2 = await imgObj.toByteData(format: format);
        final candidate = bd2 != null
            ? bd2.buffer.asUint8List(bd2.offsetInBytes, bd2.lengthInBytes)
            : bytes1;

        if (candidate != null && candidate.length >= expectedLen) {
          if (isTransparentOverlay) {
            if (_verifyTransparentOverlayPixels(candidate, width, height)) {
              return candidate;
            }
          } else if (_hasVisibleOpaquePixels(candidate, width, height)) {
            final stableWithFirst = bytes1 != null &&
                bytes1.length >= expectedLen &&
                _sampleBuffersMatch(bytes1, candidate, width, height);
            if (stableWithFirst) {
              return candidate;
            }
            // Read #1 and Read #2 differed (Read #1 was stale/blank) — verify
            // stability with a 3rd read so we never return a half-flushed buffer.
            final bd3 = await imgObj.toByteData(format: format);
            final bytes3 = bd3?.buffer.asUint8List(
              bd3.offsetInBytes,
              bd3.lengthInBytes,
            );
            if (bytes3 != null &&
                bytes3.length >= expectedLen &&
                _sampleBuffersMatch(candidate, bytes3, width, height) &&
                _hasVisibleOpaquePixels(bytes3, width, height)) {
              return bytes3;
            }
          }
        }
      } catch (e) {
        debugPrint(
          'WatermarkService.rasterizePictureVerified attempt ${attempt + 1} failed: $e',
        );
      } finally {
        imgObj?.dispose();
      }

      if (attempt + 1 < maxAttempts) {
        await Future<void>.delayed(Duration(milliseconds: 24 * (attempt + 1)));
      }
    }
    return null;
  }

  /// Validates a padded transparent overlay RGBA buffer:
  /// 1. Outer 1px perimeter must remain transparent (rejects stale Flutter UI
  ///    / SaveLayer screen textures accidentally recycled by Vulkan).
  /// 2. Interior must contain visible drawn pixels (rejects blank readbacks).
  @visibleForTesting
  static bool verifyTransparentOverlayPixelsForTest(
    Uint8List rgba,
    int width,
    int height,
  ) =>
      _verifyTransparentOverlayPixels(rgba, width, height);

  static bool _verifyTransparentOverlayPixels(
    Uint8List rgba,
    int width,
    int height,
  ) {
    final expectedLen = width * height * 4;
    if (width < 2 || height < 2 || rgba.length < expectedLen) return false;

    int alphaAt(int x, int y) => rgba[((y * width) + x) * 4 + 3];

    // Check 8 outer-border probe points (4 corners + 4 edge midpoints).
    // Real padded watermarks are transparent on the outer border; recycled
    // Flutter route/SaveLayer screen textures are opaque (alpha ~ 255).
    final borderPoints = <(int, int)>[
      (0, 0),
      (width - 1, 0),
      (0, height - 1),
      (width - 1, height - 1),
      (width ~/ 2, 0),
      (width ~/ 2, height - 1),
      (0, height ~/ 2),
      (width - 1, height ~/ 2),
    ];
    int opaqueBorderCount = 0;
    for (final (px, py) in borderPoints) {
      if (alphaAt(px, py) > 32) {
        opaqueBorderCount++;
      }
    }
    if (opaqueBorderCount > 1) {
      return false;
    }

    // Check interior 24x16 sample grid for visible non-blank watermark pixels.
    final int startX = math.max(1, (width * 0.08).floor());
    final int endX = math.min(width - 2, (width * 0.92).ceil());
    final int startY = math.max(1, (height * 0.08).floor());
    final int endY = math.min(height - 2, (height * 0.92).ceil());
    final int stepX = math.max(1, (endX - startX) ~/ 24);
    final int stepY = math.max(1, (endY - startY) ~/ 16);

    int visibleCount = 0;
    for (int y = startY; y <= endY; y += stepY) {
      for (int x = startX; x <= endX; x += stepX) {
        if (alphaAt(x, y) > 20) {
          visibleCount++;
          if (visibleCount >= 2) return true;
        }
      }
    }
    return false;
  }

  static bool _hasVisibleOpaquePixels(Uint8List rgba, int width, int height) {
    final expectedLen = width * height * 4;
    if (width <= 0 || height <= 0 || rgba.length < expectedLen) return false;
    final int stepX = math.max(1, width ~/ 8);
    final int stepY = math.max(1, height ~/ 8);
    for (int y = stepY ~/ 2; y < height; y += stepY) {
      for (int x = stepX ~/ 2; x < width; x += stepX) {
        final base = ((y * width) + x) * 4;
        if (rgba[base + 3] > 0 &&
            (rgba[base] != 0 || rgba[base + 1] != 0 || rgba[base + 2] != 0)) {
          return true;
        }
      }
    }
    return false;
  }

  static bool _sampleBuffersMatch(
    Uint8List a,
    Uint8List b,
    int width,
    int height,
  ) {
    final expectedLen = width * height * 4;
    if (a.length < expectedLen || b.length < expectedLen) return false;
    final int stepX = math.max(1, width ~/ 8);
    final int stepY = math.max(1, height ~/ 8);
    for (int y = stepY ~/ 2; y < height; y += stepY) {
      for (int x = stepX ~/ 2; x < width; x += stepX) {
        final base = ((y * width) + x) * 4;
        if (a[base] != b[base] ||
            a[base + 1] != b[base + 1] ||
            a[base + 2] != b[base + 2] ||
            a[base + 3] != b[base + 3]) {
          return false;
        }
      }
    }
    return true;
  }

  static bool _isJpegBytes(Uint8List bytes) =>
      bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;

  static int? _readJpegExifOrientation(Uint8List bytes) {
    if (!_isJpegBytes(bytes)) return null;
    try {
      return img.decodeJpgExif(bytes)?.imageIfd.orientation;
    } catch (_) {
      return null;
    }
  }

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
      final prev = _cachedCustomLogoImage;
      _cachedCustomLogoB64 = '';
      _cachedCustomLogoImage = null;
      _customLogoLoadB64 = '';
      _customLogoLoadFuture = null;
      prev?.dispose();
    } else {
      if (customB64 == _cachedCustomLogoB64 &&
          _cachedCustomLogoImage != null) {
        return _cachedCustomLogoImage!.clone();
      }
      final existingCustomFuture = _customLogoLoadFuture;
      if (existingCustomFuture != null && customB64 == _customLogoLoadB64) {
        final existing = await existingCustomFuture;
        if (existing != null &&
            customB64 == _cachedCustomLogoB64 &&
            identical(existing, _cachedCustomLogoImage)) {
          return existing.clone();
        }
      }
      _customLogoLoadB64 = customB64;
      final customFuture = () async {
        ui.Codec? customCodec;
        try {
          final bytes = customB64.length > 8192
              ? await compute(_decodeBase64Isolate, customB64)
              : base64Decode(customB64);
          if (bytes.isNotEmpty) {
            customCodec = await ui.instantiateImageCodec(
              bytes,
              targetWidth: 256,
            );
            final frame = await customCodec.getNextFrame();
            if (_customLogoLoadB64 == customB64) {
              final prev = _cachedCustomLogoImage;
              _cachedCustomLogoB64 = customB64;
              _cachedCustomLogoImage = frame.image;
              if (prev != null && !identical(prev, frame.image)) {
                prev.dispose();
              }
              return frame.image;
            }
            frame.image.dispose();
            return null;
          }
        } catch (e) {
          debugPrint('WatermarkService: custom logo decode failed: $e');
        } finally {
          customCodec?.dispose();
        }
        return null;
      }();
      _customLogoLoadFuture = customFuture;
      try {
        final loaded = await customFuture;
        if (loaded != null &&
            customB64 == _cachedCustomLogoB64 &&
            identical(loaded, _cachedCustomLogoImage)) {
          return loaded.clone();
        }
      } finally {
        if (identical(_customLogoLoadFuture, customFuture)) {
          _customLogoLoadFuture = null;
        }
      }
    }

    final targetLogoAsset = SeasonalIconService.instance.activeInAppAssetPath;
    if (_cachedLogoImage != null && _cachedLogoAssetPath == targetLogoAsset) {
      return _cachedLogoImage!.clone();
    }
    if (_logoLoadFuture != null && _cachedLogoAssetPath == targetLogoAsset) {
      final loaded = await _logoLoadFuture;
      return loaded?.clone();
    }

    _cachedLogoAssetPath = targetLogoAsset;
    final future = () async {
      ui.Codec? logoCodec;
      try {
        final data = await rootBundle.load(targetLogoAsset);
        logoCodec = await ui.instantiateImageCodec(
          data.buffer.asUint8List(),
          targetWidth: 160,
          targetHeight: 160,
        );
        final logoFrame = await logoCodec.getNextFrame();
        final prev = _cachedLogoImage;
        _cachedLogoImage = logoFrame.image;
        if (prev != null && !identical(prev, logoFrame.image)) {
          prev.dispose();
        }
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
      final loaded = await future;
      return loaded?.clone();
    } finally {
      if (identical(_logoLoadFuture, future)) {
        _logoLoadFuture = null;
      }
    }
  }

  /// Resolves the portrait aspect ratio (`shortSide / longSide`) for photo cropping.
  /// For [CameraAspectRatio.ratioFull], uses [fullScreenPortraitRatio] when provided
  /// so Full captures match the full-screen viewfinder instead of staying raw 4:3.
  static double? _resolveTargetPortraitRatio(
    SettingsModel settings,
    double? fullScreenPortraitRatio,
  ) {
    if (settings.aspectRatio == CameraAspectRatio.ratioFull) {
      if (fullScreenPortraitRatio != null &&
          fullScreenPortraitRatio.isFinite &&
          fullScreenPortraitRatio >= 0.25 &&
          fullScreenPortraitRatio <= 0.99) {
        return fullScreenPortraitRatio;
      }
      return null;
    }
    return settings.aspectRatio.portraitRatio;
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
    bool mirrorPhoto = false,
    double? fullScreenPortraitRatio,
  }) async {
    final rawFile = File(imagePath);

    final hasCompassBurn =
        settings.showCompassHud &&
        compassHeading != null &&
        compassHeading.isFinite;
    final resolvedTargetRatio =
        _resolveTargetPortraitRatio(settings, fullScreenPortraitRatio);

    // Fast-path when watermark & compass HUD are OFF, no mirror, no color filter, and no crop target
    if (!settings.showWatermark &&
        !hasCompassBurn &&
        !mirrorPhoto &&
        settings.colorFilter.colorMatrix == null &&
        resolvedTargetRatio == null) {
      final lower = imagePath.toLowerCase();
      if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
        return rawFile;
      }
    }

    final bytes = await rawFile.readAsBytes();
    String outputPath = imagePath;
    if (!imagePath.toLowerCase().endsWith('.jpg') &&
        !imagePath.toLowerCase().endsWith('.jpeg')) {
      outputPath = _withExtension(imagePath, 'jpg');
    }

    if ((Platform.isAndroid || Platform.isIOS) && _isJpegBytes(bytes)) {
      try {
        final nativeResult = await _applyWatermarkViaNativeComposite(
          imageBytes: bytes,
          settings: settings,
          position: position,
          address: address,
          compassHeading: compassHeading,
          timestamp: timestamp,
          gnss: gnss,
          env: env,
          shortHash: shortHash,
          mirrorPhoto: mirrorPhoto,
          captureQuarterTurns: 0,
          fullScreenPortraitRatio: fullScreenPortraitRatio,
        );
        if (nativeResult != null && nativeResult.isNotEmpty) {
          final outFile = File(outputPath);
          final tmpFile = File(
            '${outFile.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
          );
          try {
            await tmpFile.writeAsBytes(nativeResult, flush: true);
            await tmpFile.rename(outFile.path);
          } catch (e) {
            try {
              if (await tmpFile.exists()) await tmpFile.delete();
            } catch (_) {}
            rethrow;
          }
          if (outputPath != imagePath) {
            try {
              if (await rawFile.exists()) await rawFile.delete();
            } catch (_) {}
          }
          return outFile;
        }
      } catch (e) {
        debugPrint('WatermarkService native composite fallback: $e');
      }
    }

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
      mirrorPhoto: mirrorPhoto,
      fullScreenPortraitRatio: fullScreenPortraitRatio,
    );

    if (rendered.skippedNoOp) {
      return rawFile;
    }

    if (rendered.rgbaBytes != null &&
        rendered.width > 0 &&
        rendered.height > 0) {
      final encoded = await _encodeRgbaViaChannelOrIsolate(
        rendered.rgbaBytes!,
        width: rendered.width,
        height: rendered.height,
        outputPath: outputPath,
      );
      if (encoded.outputFile != null) {
        if (encoded.outputFile!.path != imagePath) {
          try {
            if (await rawFile.exists()) await rawFile.delete();
          } catch (_) {}
        }
        return encoded.outputFile!;
      }
      if (encoded.bytes != null) {
        final outFile = File(outputPath);
        await outFile.writeAsBytes(encoded.bytes!, flush: false);
        if (outputPath != imagePath) {
          try {
            if (await rawFile.exists()) await rawFile.delete();
          } catch (_) {}
        }
        return outFile;
      }
    }

    throw StateError('Failed to encode watermarked image output');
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
    bool mirrorPhoto = false,
    int captureQuarterTurns = 0,
    double? fullScreenPortraitRatio,
    double? exactOutputAspectRatio,
  }) async {
    final hasCompassBurn =
        settings.showCompassHud &&
        compassHeading != null &&
        compassHeading.isFinite;
    final resolvedTargetRatio =
        _resolveTargetPortraitRatio(settings, fullScreenPortraitRatio);
    final double? validExactAspect = (exactOutputAspectRatio != null &&
            exactOutputAspectRatio.isFinite &&
            exactOutputAspectRatio >= 0.25 &&
            exactOutputAspectRatio <= 4.0)
        ? exactOutputAspectRatio
        : null;

    // Fast-path when watermark & compass HUD are OFF, no mirror, no rotation, no color filter, no crop target, and input is JPEG
    if (!settings.showWatermark &&
        !hasCompassBurn &&
        !mirrorPhoto &&
        captureQuarterTurns == 0 &&
        settings.colorFilter.colorMatrix == null &&
        resolvedTargetRatio == null &&
        validExactAspect == null &&
        _isJpegBytes(imageBytes)) {
      return imageBytes;
    }

    // On Android, composite onto native CPU Bitmap (libjpeg-turbo + Skia CPU Canvas)
    // using tight verified RGBA overlay layers. This completely avoids Impeller
    // 12MP picture.toImage() + toByteData() GPU tile corruption on rapid shots.
    if ((Platform.isAndroid || Platform.isIOS) && _isJpegBytes(imageBytes)) {
      try {
        final nativeResult = await _applyWatermarkViaNativeComposite(
          imageBytes: imageBytes,
          settings: settings,
          position: position,
          address: address,
          compassHeading: compassHeading,
          timestamp: timestamp,
          gnss: gnss,
          env: env,
          shortHash: shortHash,
          mirrorPhoto: mirrorPhoto,
          captureQuarterTurns: captureQuarterTurns,
          fullScreenPortraitRatio: fullScreenPortraitRatio,
          exactOutputAspectRatio: validExactAspect,
        );
        if (nativeResult != null && nativeResult.isNotEmpty) {
          return nativeResult;
        }
      } catch (e) {
        debugPrint('WatermarkService native composite fallback: $e');
      }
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
      mirrorPhoto: mirrorPhoto,
      captureQuarterTurns: captureQuarterTurns,
      fullScreenPortraitRatio: fullScreenPortraitRatio,
      exactOutputAspectRatio: validExactAspect,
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
        fallbackBytes: imageBytes,
      );
    }

    return imageBytes;
  }

  /// Rotates raw JPEG bytes captured from a portrait-locked camera session into
  /// the true upright physical orientation without cropping or adding overlays.
  Future<Uint8List> rotateImageBytesQuarterTurns(
    Uint8List imageBytes,
    int quarterTurns,
  ) async {
    final norm = ((quarterTurns % 4) + 4) % 4;
    if (norm == 0 || imageBytes.isEmpty) return imageBytes;
    return applyWatermarkToBytes(
      imageBytes: imageBytes,
      settings: const SettingsModel(
        showWatermark: false,
        showCompassHud: false,
        aspectRatio: CameraAspectRatio.ratioFull,
        colorFilter: CameraFilterPreset.none,
      ),
      captureQuarterTurns: norm,
    );
  }

  static ({int width, int height})? _readJpegDimensions(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
    int i = 2;
    while (i + 3 < bytes.length) {
      if (bytes[i] != 0xFF) {
        i++;
        continue;
      }
      while (i < bytes.length && bytes[i] == 0xFF) {
        i++;
      }
      if (i >= bytes.length) break;
      final marker = bytes[i++];
      if (marker == 0xD9 || marker == 0xDA) break;
      if (marker == 0x00 || (marker >= 0xD0 && marker <= 0xD7)) continue;
      if (i + 1 >= bytes.length) break;
      final segLen = (bytes[i] << 8) | bytes[i + 1];
      if (segLen < 2 || i + segLen > bytes.length) break;
      if ((marker >= 0xC0 && marker <= 0xC3) ||
          (marker >= 0xC5 && marker <= 0xC7) ||
          (marker >= 0xC9 && marker <= 0xCB) ||
          (marker >= 0xCD && marker <= 0xCF)) {
        if (i + 6 < bytes.length) {
          final h = (bytes[i + 3] << 8) | bytes[i + 4];
          final w = (bytes[i + 5] << 8) | bytes[i + 6];
          if (w > 0 && h > 0) return (width: w, height: h);
        }
        break;
      }
      i += segLen;
    }
    return null;
  }

  Future<Uint8List?> _applyWatermarkViaNativeComposite({
    required Uint8List imageBytes,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    DateTime? timestamp,
    GnssSnapshot? gnss,
    EnvironmentData? env,
    String? shortHash,
    required bool mirrorPhoto,
    required int captureQuarterTurns,
    double? fullScreenPortraitRatio,
    double? exactOutputAspectRatio,
  }) async {
    final hasCompassBurn =
        settings.showCompassHud &&
        compassHeading != null &&
        compassHeading.isFinite;
    final targetRatio =
        _resolveTargetPortraitRatio(settings, fullScreenPortraitRatio);

    final dims = _readJpegDimensions(imageBytes);
    final exifOri = _readJpegExifOrientation(imageBytes);
    int exifRotateDeg = 0;
    switch (exifOri) {
      case 6: // ORIENTATION_ROTATE_90
      case 5: // ORIENTATION_TRANSPOSE
        exifRotateDeg = 90;
        break;
      case 3: // ORIENTATION_ROTATE_180
        exifRotateDeg = 180;
        break;
      case 8: // ORIENTATION_ROTATE_270
      case 7: // ORIENTATION_TRANSVERSE
        exifRotateDeg = 270;
        break;
    }
    final double srcW = (dims?.width ?? 1080).toDouble();
    final double srcH = (dims?.height ?? 1440).toDouble();
    final bool exifSwapsDims = exifRotateDeg == 90 || exifRotateDeg == 270;
    final double orientedW = exifSwapsDims ? srcH : srcW;
    final double orientedH = exifSwapsDims ? srcW : srcH;
    final bool orientedIsPortrait = orientedW < orientedH;
    final int normTurns = ((captureQuarterTurns % 4) + 4) % 4;
    int appliedExtraTurns =
        (normTurns == 1 || normTurns == 3) && !orientedIsPortrait
            ? 0
            : normTurns;
    if (normTurns == 2 &&
        (exifOri == 3 ||
            exifOri == 4 ||
            exifOri == 7 ||
            exifOri == 8 ||
            (Platform.isAndroid && mirrorPhoto && exifOri == 6))) {
      appliedExtraTurns = 0;
    }

    final overlayLayers = <Map<String, dynamic>>[];
    if (settings.showWatermark || hasCompassBurn) {
      // Match Kotlin handleCompositePhotoWithOverlay rotation exactly:
      // size logical overlay coordinate space from EXIF-oriented dimensions + appliedExtraTurns.
      final bool extraSwapsDims =
          appliedExtraTurns == 1 || appliedExtraTurns == 3;
      double rawW = extraSwapsDims ? orientedH : orientedW;
      double rawH = extraSwapsDims ? orientedW : orientedH;
      final double? effectiveRatio = exactOutputAspectRatio ??
          ((targetRatio != null && targetRatio > 0)
              ? ((rawW > rawH) ? 1.0 / targetRatio : targetRatio)
              : null);
      if (effectiveRatio != null && effectiveRatio > 0) {
        final cur = rawW / math.max(1.0, rawH);
        if ((cur - effectiveRatio).abs() > 0.01) {
          if (cur > effectiveRatio) {
            rawW = rawH * effectiveRatio;
          } else {
            rawH = rawW / effectiveRatio;
          }
        }
      }
      final minEdge = math.min(rawW, rawH);
      var scaleDown = minEdge > 1080.0 ? (1080.0 / minEdge) : 1.0;
      final maxEdge = math.max(rawW, rawH);
      if (maxEdge * scaleDown > 2160.0) {
        scaleDown = 2160.0 / maxEdge;
      }
      final ovW = (rawW * scaleDown).round().clamp(1, 2160);
      final ovH = (rawH * scaleDown).round().clamp(1, 2160);

      final minOv = math.min(ovW, ovH).toDouble();
      final frameScale =
          (minOv / FulookWatermarkFormatter.referenceShortEdge)
              .clamp(0.42, 6.0)
              .toDouble();
      final margin = (minOv * FulookWatermarkFormatter.marginFraction)
          .clamp(12.0, minOv * 0.22)
          .toDouble();

      // Render tight, explicitly cleared, Vulkan-verified RGBA layers instead of a
      // full-screen 1080x1440 PNG. This avoids Impeller Vulkan stale/blank texture
      // readback (#196627), cuts VRAM/RAM by ~15x, and skips PNG encode/decode.
      if (settings.showWatermark) {
        _PreparedWatermark? prepared;
        ui.Picture? wmPicture;
        try {
          final availW = math.max(1.0, ovW - margin * 2);
          final hasMapCoords = settings.effectiveMiniMapCoords(
                gpsLat: position?.latitude,
                gpsLng: position?.longitude,
              ) !=
              null;
          final maxTextW =
              FulookWatermarkFormatter.computeEffectiveWatermarkMaxWidth(
            settings: settings,
            availSpan: availW,
            shortEdge: minOv,
            frameScale: frameScale,
            hasMiniMapCoords: hasMapCoords,
          );
          prepared = await _prepareWatermark(
            settings: settings,
            scale: frameScale,
            maxTextWidth: maxTextW,
            position: position,
            address: address,
            compassHeading: compassHeading,
            timestamp: timestamp,
            gnss: gnss,
            env: env,
            shortHash: shortHash,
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
                startX = ovW - margin - prepared.totalWidth;
                startY = margin;
                break;
              case WatermarkPosition.bottomRight:
                startX = ovW - margin - prepared.totalWidth;
                startY = ovH - margin - prepared.totalHeight;
                break;
              case WatermarkPosition.bottomLeft:
                startX = margin;
                startY = ovH - margin - prepared.totalHeight;
                break;
            }
            final clampedX =
                startX.clamp(0.0, math.max(0.0, ovW - prepared.totalWidth));
            final clampedY =
                startY.clamp(0.0, math.max(0.0, ovH - prepared.totalHeight));
            final pad = math
                .max(
                  prepared.shadowPad,
                  settings.hasMiniMapEnabled ? 12.0 * frameScale : 6.0,
                )
                .ceilToDouble();
            final wmImgW =
                (prepared.totalWidth + pad * 2).ceil().clamp(2, 2160);
            final wmImgH =
                (prepared.totalHeight + pad * 2).ceil().clamp(2, 2160);

            final wmRec = ui.PictureRecorder();
            final wmCanvas = Canvas(wmRec);
            wmCanvas.drawRect(
              Rect.fromLTWH(0, 0, wmImgW.toDouble(), wmImgH.toDouble()),
              Paint()..blendMode = BlendMode.clear,
            );
            prepared.paint(wmCanvas, Offset(pad, pad));
            wmPicture = wmRec.endRecording();

            final wmRgba = await rasterizePictureVerified(
              wmPicture,
              width: wmImgW,
              height: wmImgH,
              format: ui.ImageByteFormat.rawRgba,
              isTransparentOverlay: true,
            );
            if (wmRgba == null) {
              return null;
            }
            overlayLayers.add({
              'rgba': wmRgba,
              'width': wmImgW,
              'height': wmImgH,
              'left': (clampedX - pad) / ovW,
              'top': (clampedY - pad) / ovH,
              'right': (clampedX + prepared.totalWidth + pad) / ovW,
              'bottom': (clampedY + prepared.totalHeight + pad) / ovH,
            });
          }
        } finally {
          prepared?.dispose();
          wmPicture?.dispose();
        }

        // Independent-corner standalone Mini-Map (`circle`/`roundedSquare`/`square`)
        // when positioned in a different corner from the watermark text block.
        final mapCoords = settings.effectiveMiniMapCoords(
          gpsLat: position?.latitude,
          gpsLng: position?.longitude,
        );
        if (settings.isStandaloneMiniMap &&
            settings.effectiveMiniMapPosition != settings.watermarkPosition &&
            mapCoords != null) {
          _LoadedMiniMapTiles? mapTiles;
          ui.Picture? mapPicture;
          try {
            mapTiles = await _loadMiniMapTiles(
              mapCoords.latitude,
              mapCoords.longitude,
              cacheOnly: settings.offlineMode && !settings.hasCustomMapPin,
            );
            final mapSize = FulookWatermarkFormatter.computeStandaloneMiniMapSize(
              frameScale: frameScale,
              shortEdge: minOv,
              sizePercent: settings.miniMapSizePercent,
            );
            final mapPad = math.max(12.0, 12.0 * frameScale).ceilToDouble();
            final mapImgW = (mapSize + mapPad * 2).ceil().clamp(2, 1024);
            final mapImgH = (mapSize + mapPad * 2).ceil().clamp(2, 1024);
            final mapRec = ui.PictureRecorder();
            final mapCanvas = Canvas(mapRec);
            mapCanvas.drawRect(
              Rect.fromLTWH(0, 0, mapImgW.toDouble(), mapImgH.toDouble()),
              Paint()..blendMode = BlendMode.clear,
            );
            _paintStandaloneMiniMap(
              mapCanvas,
              Rect.fromLTWH(mapPad, mapPad, mapSize, mapSize),
              shape: settings.miniMapShape,
              s: frameScale,
              opacity: settings.miniMapOpacity,
              tiles: mapTiles,
            );
            mapPicture = mapRec.endRecording();
            final mapRgba = await rasterizePictureVerified(
              mapPicture,
              width: mapImgW,
              height: mapImgH,
              format: ui.ImageByteFormat.rawRgba,
              isTransparentOverlay: true,
            );
            if (mapRgba != null) {
              final double mx;
              final double my;
              switch (settings.effectiveMiniMapPosition) {
                case WatermarkPosition.topLeft:
                  mx = margin;
                  my = margin;
                  break;
                case WatermarkPosition.topRight:
                  mx = ovW - margin - mapSize;
                  my = margin;
                  break;
                case WatermarkPosition.bottomRight:
                  mx = ovW - margin - mapSize;
                  my = ovH - margin - mapSize;
                  break;
                case WatermarkPosition.bottomLeft:
                  mx = margin;
                  my = ovH - margin - mapSize;
                  break;
              }
              final cmx = mx.clamp(0.0, math.max(0.0, ovW - mapSize));
              final cmy = my.clamp(0.0, math.max(0.0, ovH - mapSize));
              overlayLayers.add({
                'rgba': mapRgba,
                'width': mapImgW,
                'height': mapImgH,
                'left': (cmx - mapPad) / ovW,
                'top': (cmy - mapPad) / ovH,
                'right': (cmx + mapSize + mapPad) / ovW,
                'bottom': (cmy + mapSize + mapPad) / ovH,
              });
            }
          } finally {
            mapTiles?.dispose();
            mapPicture?.dispose();
          }
        }
      }

      if (hasCompassBurn) {
        final compBounds = _measureCompassHudRect(
          outW: ovW,
          outH: ovH,
          s: frameScale,
          headingDeg: compassHeading,
          settings: settings,
        );
        final compPad = math.max(8.0, 6.0 * frameScale).ceilToDouble();
        final compImgW =
            (compBounds.width + compPad * 2).ceil().clamp(2, 1024);
        final compImgH =
            (compBounds.height + compPad * 2).ceil().clamp(2, 512);
        ui.Picture? compPicture;
        try {
          final compRec = ui.PictureRecorder();
          final compCanvas = Canvas(compRec);
          compCanvas.drawRect(
            Rect.fromLTWH(0, 0, compImgW.toDouble(), compImgH.toDouble()),
            Paint()..blendMode = BlendMode.clear,
          );
          _paintCompassHudOnCanvas(
            compCanvas,
            outW: ovW,
            outH: ovH,
            margin: margin,
            s: frameScale,
            headingDeg: compassHeading,
            settings: settings,
            originOverride: Offset(compPad, compPad),
          );
          compPicture = compRec.endRecording();
          final compRgba = await rasterizePictureVerified(
            compPicture,
            width: compImgW,
            height: compImgH,
            format: ui.ImageByteFormat.rawRgba,
            isTransparentOverlay: true,
          );
          if (compRgba != null) {
            overlayLayers.add({
              'rgba': compRgba,
              'width': compImgW,
              'height': compImgH,
              'left': (compBounds.left - compPad) / ovW,
              'top': (compBounds.top - compPad) / ovH,
              'right': (compBounds.right + compPad) / ovW,
              'bottom': (compBounds.bottom + compPad) / ovH,
            });
          }
        } finally {
          compPicture?.dispose();
        }
      }
    }

    final filterMatrix = settings.colorFilter.colorMatrix;
    final hasGps = position != null &&
        position.latitude.isFinite &&
        position.longitude.isFinite &&
        !(position.latitude == 0.0 && position.longitude == 0.0);
    return _imageEncodeChannel.invokeMethod<Uint8List>(
      'compositePhotoWithOverlay',
      {
        'photoBytes': imageBytes,
        'overlayLayers': overlayLayers,
        'quarterTurns': appliedExtraTurns,
        'mirror': mirrorPhoto,
        'targetRatio': targetRatio,
        'exactOutputAspectRatio': ?exactOutputAspectRatio,
        'colorMatrix': filterMatrix,
        'quality': _jpegQuality,
        if (hasGps) 'gpsLatitude': position.latitude,
        if (hasGps) 'gpsLongitude': position.longitude,
        if (hasGps && position.altitude.isFinite) 'gpsAltitude': position.altitude,
        if (compassHeading != null && compassHeading.isFinite)
          'gpsDirection': compassHeading,
      },
    );
  }

  /// Creates a side-by-side Before / After comparison JPEG from two photos.
  Future<Uint8List?> createBeforeAfterComparisonBytes({
    required Uint8List beforeBytes,
    required Uint8List afterBytes,
  }) async {
    ui.Image? beforeImg;
    ui.Image? afterImg;
    try {
      final beforeCodec = await ui.instantiateImageCodec(
        beforeBytes,
        targetHeight: 1600,
      );
      final beforeFrame = await beforeCodec.getNextFrame();
      beforeCodec.dispose();
      beforeImg = beforeFrame.image;

      final afterCodec = await ui.instantiateImageCodec(
        afterBytes,
        targetHeight: 1600,
      );
      final afterFrame = await afterCodec.getNextFrame();
      afterCodec.dispose();
      afterImg = afterFrame.image;

      final bool bothLandscape =
          beforeImg.width > beforeImg.height &&
          afterImg.width > afterImg.height;
      const int dividerThickness = 6;
      final int outW;
      final int outH;

      final recorder = ui.PictureRecorder();
      final imgPaint = Paint()..filterQuality = FilterQuality.high;
      final Canvas canvas;
      final double badgeScaleRef;
      final Offset afterBadgeOrigin;

      if (bothLandscape) {
        var targetW =
            math.max(beforeImg.width, afterImg.width).clamp(480, 1920);
        var topH =
            (beforeImg.height * (targetW / math.max(1, beforeImg.width)))
                .round()
                .clamp(1, 2400);
        var bottomH =
            (afterImg.height * (targetW / math.max(1, afterImg.width)))
                .round()
                .clamp(1, 2400);
        if (topH + dividerThickness + bottomH > 4096) {
          final s = (4096 - dividerThickness) / (topH + bottomH);
          targetW = (targetW * s).round().clamp(1, 1920);
          topH = (topH * s).round().clamp(1, 2400);
          bottomH = (bottomH * s).round().clamp(1, 2400);
        }
        outW = targetW;
        outH = topH + dividerThickness + bottomH;
        canvas = Canvas(
          recorder,
          Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
        );
        canvas.drawRect(
          Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
          Paint()..color = const Color(0xFF0B0F17),
        );
        canvas.drawImageRect(
          beforeImg,
          Rect.fromLTWH(
            0,
            0,
            beforeImg.width.toDouble(),
            beforeImg.height.toDouble(),
          ),
          Rect.fromLTWH(0, 0, outW.toDouble(), topH.toDouble()),
          imgPaint,
        );
        final afterY = (topH + dividerThickness).toDouble();
        canvas.drawImageRect(
          afterImg,
          Rect.fromLTWH(
            0,
            0,
            afterImg.width.toDouble(),
            afterImg.height.toDouble(),
          ),
          Rect.fromLTWH(0, afterY, outW.toDouble(), bottomH.toDouble()),
          imgPaint,
        );
        badgeScaleRef = math.min(outW, math.max(topH, bottomH)).toDouble();
        afterBadgeOrigin = Offset(0, afterY);
      } else {
        var targetH =
            math.max(beforeImg.height, afterImg.height).clamp(480, 1600);
        var leftW =
            (beforeImg.width * (targetH / math.max(1, beforeImg.height)))
                .round()
                .clamp(1, 2400);
        var rightW =
            (afterImg.width * (targetH / math.max(1, afterImg.height)))
                .round()
                .clamp(1, 2400);
        if (leftW + dividerThickness + rightW > 4096) {
          final s = (4096 - dividerThickness) / (leftW + rightW);
          targetH = (targetH * s).round().clamp(1, 1600);
          leftW = (leftW * s).round().clamp(1, 2400);
          rightW = (rightW * s).round().clamp(1, 2400);
        }
        outW = leftW + dividerThickness + rightW;
        outH = targetH;
        canvas = Canvas(
          recorder,
          Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
        );
        canvas.drawRect(
          Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
          Paint()..color = const Color(0xFF0B0F17),
        );
        canvas.drawImageRect(
          beforeImg,
          Rect.fromLTWH(
            0,
            0,
            beforeImg.width.toDouble(),
            beforeImg.height.toDouble(),
          ),
          Rect.fromLTWH(0, 0, leftW.toDouble(), outH.toDouble()),
          imgPaint,
        );
        final afterX = (leftW + dividerThickness).toDouble();
        canvas.drawImageRect(
          afterImg,
          Rect.fromLTWH(
            0,
            0,
            afterImg.width.toDouble(),
            afterImg.height.toDouble(),
          ),
          Rect.fromLTWH(afterX, 0, rightW.toDouble(), outH.toDouble()),
          imgPaint,
        );
        badgeScaleRef = outH.toDouble();
        afterBadgeOrigin = Offset(afterX, 0);
      }

      void drawSideBadge(String label, Offset origin) {
        final s = (badgeScaleRef / 1200.0).clamp(0.75, 1.4);
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(
              color: Colors.white,
              fontSize: 22 * s,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final padH = 14 * s;
        final padV = 7 * s;
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            origin.dx + 18 * s,
            origin.dy + 18 * s,
            tp.width + padH * 2,
            tp.height + padV * 2,
          ),
          Radius.circular(999 * s),
        );
        canvas.drawRRect(
          rect,
          Paint()..color = const Color(0xAA0B0F17),
        );
        tp.paint(
          canvas,
          Offset(origin.dx + 18 * s + padH, origin.dy + 18 * s + padV),
        );
        tp.dispose();
      }

      drawSideBadge(AppStrings.t('TRƯỚC', 'BEFORE'), Offset.zero);
      drawSideBadge(AppStrings.t('SAU', 'AFTER'), afterBadgeOrigin);

      final picture = recorder.endRecording();
      final Uint8List? rgba;
      try {
        rgba = await rasterizePictureVerified(
          picture,
          width: outW,
          height: outH,
          format: ui.ImageByteFormat.rawRgba,
          isTransparentOverlay: false,
        );
      } finally {
        picture.dispose();
      }
      if (rgba == null) return null;
      return await _encodeRgbaToJpegBytes(
        rgba,
        width: outW,
        height: outH,
        fallbackBytes: afterBytes,
      );
    } catch (e) {
      debugPrint('WatermarkService createBeforeAfterComparisonBytes error: $e');
      return null;
    } finally {
      beforeImg?.dispose();
      afterImg?.dispose();
    }
  }

  Future<({Uint8List? bytes, File? outputFile})> _encodeRgbaViaChannelOrIsolate(
    Uint8List rgbaBytes, {
    required int width,
    required int height,
    String? outputPath,
  }) async {
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        final args = <String, dynamic>{
          'rgbaBytes': rgbaBytes,
          'width': width,
          'height': height,
          'quality': _jpegQuality,
          'outputPath': ?outputPath,
        };
        if (outputPath != null) {
          final encodedPath = await _imageEncodeChannel.invokeMethod<String>(
            'encodeRgbaToJpeg',
            args,
          );
          if (encodedPath != null &&
              encodedPath.isNotEmpty &&
              await File(encodedPath).exists()) {
            return (bytes: null, outputFile: File(encodedPath));
          }
        } else {
          final encoded = await _imageEncodeChannel.invokeMethod<Uint8List>(
            'encodeRgbaToJpeg',
            args,
          );
          if (encoded != null && encoded.isNotEmpty) {
            return (bytes: encoded, outputFile: null);
          }
        }
      } catch (e) {
        debugPrint('WatermarkService native JPEG encode fallback: $e');
      }
    }

    try {
      final jpegBytes = await compute(
        _encodeJpegFromRgba,
        _JpegEncodeRequest(
          rgbaBytes: rgbaBytes,
          width: width,
          height: height,
          quality: _jpegQuality,
        ),
      );
      return (bytes: jpegBytes, outputFile: null);
    } catch (e) {
      debugPrint('WatermarkService JPEG encode error: $e');
      return (bytes: null, outputFile: null);
    }
  }

  Future<Uint8List> _encodeRgbaToJpegBytes(
    Uint8List rgbaBytes, {
    required int width,
    required int height,
    required Uint8List fallbackBytes,
  }) async {
    final encoded = await _encodeRgbaViaChannelOrIsolate(
      rgbaBytes,
      width: width,
      height: height,
    );
    return encoded.bytes ?? fallbackBytes;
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
    ui.Image? logoImage;
    ui.Picture? picture;
    final painters = <TextPainter>[];
    Uint8List? rgbaBytes;
    int outW = 0;
    int outH = 0;

    try {
      codec = await ui.instantiateImageCodec(scanBytes);
      final frame = await codec.getNextFrame();
      docImage = frame.image;
      final rawDocW = docImage.width;
      final rawDocH = docImage.height;
      if (rawDocW <= 0 || rawDocH <= 0) return scanBytes;
      final maxRawDoc = math.max(rawDocW, rawDocH);
      final docDownscale = maxRawDoc > 3600 ? (3600.0 / maxRawDoc) : 1.0;
      final docW = math.max(1, (rawDocW * docDownscale).round());
      final docH = math.max(1, (rawDocH * docDownscale).round());

      logoImage = settings.showAppName ? await _getLogoImage(settings) : null;

      final s = (docW / 1080.0).clamp(0.45, 2.5);
      final padX = 22.0 * s;
      final padY = 14.0 * s;

      final cleanHash = (shortHash ?? '').trim().toUpperCase();
      final showHashBadge =
          cleanHash.isNotEmpty && (settings.showHash || forceFooter);

      // Build right-side seal / SHA-256 verification pill (never ellipsized)
      final String badgeLabel;
      if (!showHashBadge) {
        badgeLabel = 'VERIFIED SCAN';
      } else if (cleanHash.startsWith('SHA:') ||
          cleanHash.startsWith('SHA256:') ||
          cleanHash.startsWith('SHA-256')) {
        badgeLabel = cleanHash;
      } else {
        badgeLabel = 'SHA:$cleanHash';
      }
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
      )..layout(maxWidth: double.infinity);
      painters.add(badgeTp);

      final sealIconSize = 14.0 * s;
      final sealGap = 6.0 * s;
      final badgePadX = 11.0 * s;
      final badgePadY = 7.0 * s;
      final maxBadgeTextW = math.max(
        80.0 * s,
        docW * 0.42 - sealIconSize - sealGap - badgePadX * 2,
      );
      final badgeScale =
          badgeTp.width > maxBadgeTextW ? (maxBadgeTextW / badgeTp.width) : 1.0;
      final badgeTextW = badgeTp.width * badgeScale;
      final badgeTextH = badgeTp.height * badgeScale;
      final rightBadgeW =
          badgeTextW + sealIconSize + sealGap + badgePadX * 2;
      final rightBadgeH =
          math.max(sealIconSize, badgeTextH) + badgePadY * 2;

      final leftMaxW = math.max(
        90.0 * s,
        docW - padX * 2 - rightBadgeW - 16.0 * s,
      );

      // Left header: crisp logo + timestamp (no brand text next to logo)
      final showLogo = settings.showAppName;
      final iconBox = showLogo ? 28.0 * s : 0.0;
      final iconGap = showLogo ? 10.0 * s : 0.0;
      final leftTextMaxW = math.max(60.0 * s, leftMaxW - iconBox - iconGap);

      final String? timestampLabel = (settings.showDateTime || forceFooter)
          ? '${FulookWatermarkFormatter.formatTime(timestamp, settings)} • ${FulookWatermarkFormatter.formatShortDate(timestamp)}'
          : null;
      final TextPainter? headerTp = timestampLabel != null
          ? (TextPainter(
              text: TextSpan(
                text: timestampLabel,
                style: TextStyle(
                  color: const Color(0xFF0F172A),
                  fontSize: 14.5 * s,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                ),
              ),
              textDirection: ui.TextDirection.ltr,
              maxLines: 1,
              ellipsis: '…',
            )..layout(maxWidth: leftTextMaxW))
          : null;
      if (headerTp != null) painters.add(headerTp);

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
            LocationService.effectiveAltitude(position) != null)
          LocationService.formatAltitudeFromNum(
            LocationService.effectiveAltitude(position)!,
          ),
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
        )..layout(maxWidth: leftTextMaxW);
        painters.add(detailTp);
      }

      final leftGap = (headerTp != null && detailTp != null) ? 4.0 * s : 0.0;
      final leftTextH =
          (headerTp?.height ?? 0.0) + leftGap + (detailTp?.height ?? 0.0);
      final leftTotalH = math.max(iconBox, leftTextH);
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

      // Crisp scanned document above footer
      if (docW == docImage.width && docH == docImage.height) {
        canvas.drawImage(docImage, Offset.zero, Paint());
      } else {
        canvas.drawImageRect(
          docImage,
          Rect.fromLTWH(
            0,
            0,
            docImage.width.toDouble(),
            docImage.height.toDouble(),
          ),
          Rect.fromLTWH(0, 0, docW.toDouble(), docH.toDouble()),
          Paint()..filterQuality = FilterQuality.medium,
        );
      }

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
      if (showLogo) {
        final iconRect = Rect.fromLTWH(
          padX,
          leftTop + (leftTotalH - iconBox) / 2.0,
          iconBox,
          iconBox,
        );
        if (logoImage != null) {
          final imgW = logoImage.width.toDouble();
          final imgH = logoImage.height.toDouble();
          final fitScale = math.min(iconBox / imgW, iconBox / imgH);
          final drawW = imgW * fitScale;
          final drawH = imgH * fitScale;
          final dstRect = Rect.fromLTWH(
            iconRect.left + (iconBox - drawW) / 2.0,
            iconRect.top + (iconBox - drawH) / 2.0,
            drawW,
            drawH,
          );
          canvas.save();
          canvas.clipRRect(
            RRect.fromRectAndRadius(iconRect, Radius.circular(6.0 * s)),
          );
          canvas.drawImageRect(
            logoImage,
            Rect.fromLTWH(0, 0, imgW, imgH),
            dstRect,
            Paint()
              ..filterQuality = FilterQuality.high
              ..isAntiAlias = true,
          );
          canvas.restore();
        } else {
          // Minimal geometric pin badge when logo asset is unavailable
          canvas.drawRRect(
            RRect.fromRectAndRadius(iconRect, Radius.circular(6.0 * s)),
            Paint()..color = const Color(0xFF059669),
          );
          canvas.drawCircle(
            iconRect.center,
            iconBox * 0.22,
            Paint()..color = Colors.white,
          );
        }
      }

      final leftTextX = padX + iconBox + iconGap;
      final leftTextTop = footerTop + (footerH - leftTextH) / 2.0;
      if (headerTp != null) {
        headerTp.paint(canvas, Offset(leftTextX, leftTextTop));
      }
      if (detailTp != null) {
        detailTp.paint(
          canvas,
          Offset(
            leftTextX,
            leftTextTop + (headerTp?.height ?? 0.0) + leftGap,
          ),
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

      final badgeTextX = badgeLeft + badgePadX + sealIconSize + sealGap;
      final badgeTextY = badgeTop + (rightBadgeH - badgeTextH) / 2.0;
      if (badgeScale < 1.0) {
        canvas.save();
        canvas.translate(badgeTextX, badgeTextY);
        canvas.scale(badgeScale);
        badgeTp.paint(canvas, Offset.zero);
        canvas.restore();
      } else {
        badgeTp.paint(canvas, Offset(badgeTextX, badgeTextY));
      }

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
      final verifiedRgba = await rasterizePictureVerified(
        picture,
        width: outW,
        height: outH,
        format: ui.ImageByteFormat.rawRgba,
        isTransparentOverlay: false,
      );
      if (verifiedRgba == null) return scanBytes;
      rgbaBytes = verifiedRgba;
    } finally {
      for (final tp in painters) {
        tp.dispose();
      }
      codec?.dispose();
      docImage?.dispose();
      logoImage?.dispose();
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
    bool mirrorPhoto = false,
    int captureQuarterTurns = 0,
    double? fullScreenPortraitRatio,
    double? exactOutputAspectRatio,
  }) async {
    ui.Codec? codec;
    ui.Image? photo;
    ui.Picture? picture;
    _PreparedWatermark? prepared;
    _LoadedMiniMapTiles? standaloneMapTiles;

    try {
      // Bound decode resolution from JPEG headers before instantiating the
      // GPU codec so 48MP–108MP captures cannot trigger OOM/LMK crashes.
      const int maxDecodeDim = 4096;
      int? decodeTargetW;
      int? decodeTargetH;
      final headerDims = _readJpegDimensions(imageBytes);
      if (headerDims != null) {
        final maxDim = math.max(headerDims.width, headerDims.height);
        if (maxDim > maxDecodeDim) {
          if (headerDims.width >= headerDims.height) {
            decodeTargetW = maxDecodeDim;
          } else {
            decodeTargetH = maxDecodeDim;
          }
        }
      }
      codec = await ui.instantiateImageCodec(
        imageBytes,
        targetWidth: decodeTargetW,
        targetHeight: decodeTargetH,
      );
      final frame = await codec.getNextFrame();
      photo = frame.image;
      if (photo.width <= 0 || photo.height <= 0) {
        return const _CanvasRenderResult(skippedNoOp: true);
      }

      // If user held phone in landscape/upside-down while Activity was locked
      // to portrait, rotate raw portrait frame into true physical orientation
      // (e.g. outW > outH for landscape) so both image AND watermark are upright.
      final int normTurns = ((captureQuarterTurns % 4) + 4) % 4;
      final bool rawIsPortrait = photo.width < photo.height;
      int appliedTurns = normTurns;
      if (normTurns == 1 || normTurns == 3) {
        appliedTurns = rawIsPortrait ? normTurns : 0;
      } else if (normTurns == 2) {
        final exifOrientation = _readJpegExifOrientation(imageBytes);
        if (exifOrientation == 3 ||
            exifOrientation == 4 ||
            exifOrientation == 7 ||
            exifOrientation == 8 ||
            (mirrorPhoto && exifOrientation == 6)) {
          appliedTurns = 0;
        }
      }
      final bool swapDims = appliedTurns == 1 || appliedTurns == 3;

      final double baseW =
          swapDims ? photo.height.toDouble() : photo.width.toDouble();
      final double baseH =
          swapDims ? photo.width.toDouble() : photo.height.toDouble();
      final isLandscape = baseW > baseH;
      double? targetRatio;
      if (exactOutputAspectRatio != null &&
          exactOutputAspectRatio.isFinite &&
          exactOutputAspectRatio >= 0.25 &&
          exactOutputAspectRatio <= 4.0) {
        targetRatio = exactOutputAspectRatio;
      } else {
        targetRatio =
            _resolveTargetPortraitRatio(settings, fullScreenPortraitRatio);
        if (targetRatio != null && isLandscape) {
          targetRatio = 1.0 / targetRatio;
        }
      }

      double outputWidth = baseW;
      double outputHeight = baseH;
      Rect srcRect =
          Rect.fromLTWH(0, 0, photo.width.toDouble(), photo.height.toDouble());
      bool needsCrop = false;

      if (targetRatio != null) {
        final currentRatio = outputWidth / outputHeight;
        if (currentRatio > targetRatio + 0.01) {
          final cropWidth = outputHeight * targetRatio;
          if (!swapDims) {
            srcRect = Rect.fromLTWH(
              (photo.width - cropWidth) / 2.0,
              0,
              cropWidth,
              photo.height.toDouble(),
            );
          } else {
            srcRect = Rect.fromLTWH(
              0,
              (photo.height - cropWidth) / 2.0,
              photo.width.toDouble(),
              cropWidth,
            );
          }
          outputWidth = cropWidth;
          needsCrop = true;
        } else if (currentRatio < targetRatio - 0.01) {
          final cropHeight = outputWidth / targetRatio;
          if (!swapDims) {
            srcRect = Rect.fromLTWH(
              0,
              (photo.height - cropHeight) / 2.0,
              photo.width.toDouble(),
              cropHeight,
            );
          } else {
            srcRect = Rect.fromLTWH(
              (photo.width - cropHeight) / 2.0,
              0,
              cropHeight,
              photo.height.toDouble(),
            );
          }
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
          appliedTurns == 0 &&
          filterMatrix == null &&
          _isJpegBytes(imageBytes)) {
        return const _CanvasRenderResult(skippedNoOp: true);
      }

      const maxTexDim = 4096.0;
      final maxOut = math.max(outputWidth, outputHeight);
      if (maxOut > maxTexDim) {
        final s = maxTexDim / maxOut;
        outputWidth *= s;
        outputHeight *= s;
      }
      final outW = outputWidth.round().clamp(1, 4096);
      final outH = outputHeight.round().clamp(1, 4096);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final dstRect = Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble());
      canvas.drawRect(dstRect, Paint()..color = Colors.black);
      final photoPaint = Paint()..filterQuality = FilterQuality.high;
      if (filterMatrix != null) {
        photoPaint.colorFilter = ColorFilter.matrix(filterMatrix);
      }
      canvas.save();
      if (mirrorPhoto) {
        canvas.translate(outW.toDouble(), 0);
        canvas.scale(-1.0, 1.0);
      }
      if (appliedTurns != 0) {
        canvas.translate(outW / 2.0, outH / 2.0);
        canvas.rotate(-appliedTurns * (math.pi / 2.0));
        final drawW = swapDims ? outH.toDouble() : outW.toDouble();
        final drawH = swapDims ? outW.toDouble() : outH.toDouble();
        canvas.drawImageRect(
          photo,
          srcRect,
          Rect.fromLTWH(-drawW / 2.0, -drawH / 2.0, drawW, drawH),
          photoPaint,
        );
      } else {
        canvas.drawImageRect(
          photo,
          srcRect,
          dstRect,
          photoPaint,
        );
      }
      canvas.restore();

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
          final hasMapCoords = settings.effectiveMiniMapCoords(
                gpsLat: position?.latitude,
                gpsLng: position?.longitude,
              ) !=
              null;
          final maxTextWidth =
              FulookWatermarkFormatter.computeEffectiveWatermarkMaxWidth(
            settings: settings,
            availSpan: availableTextWidth,
            shortEdge: minDim,
            frameScale: frameScale,
            hasMiniMapCoords: hasMapCoords,
          );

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

          final mapCoords = settings.effectiveMiniMapCoords(
            gpsLat: position?.latitude,
            gpsLng: position?.longitude,
          );
          if (settings.isStandaloneMiniMap &&
              settings.effectiveMiniMapPosition != settings.watermarkPosition &&
              mapCoords != null) {
            standaloneMapTiles = await _loadMiniMapTiles(
              mapCoords.latitude,
              mapCoords.longitude,
              cacheOnly: settings.offlineMode && !settings.hasCustomMapPin,
            );
            final mapSize = FulookWatermarkFormatter.computeStandaloneMiniMapSize(
              frameScale: frameScale,
              shortEdge: minDim,
              sizePercent: settings.miniMapSizePercent,
            );
            final double mx;
            final double my;
            switch (settings.effectiveMiniMapPosition) {
              case WatermarkPosition.topLeft:
                mx = margin;
                my = margin;
                break;
              case WatermarkPosition.topRight:
                mx = outW - margin - mapSize;
                my = margin;
                break;
              case WatermarkPosition.bottomRight:
                mx = outW - margin - mapSize;
                my = outH - margin - mapSize;
                break;
              case WatermarkPosition.bottomLeft:
                mx = margin;
                my = outH - margin - mapSize;
                break;
            }
            final cmx =
                mx.clamp(0.0, math.max(0.0, outW - mapSize)).toDouble();
            final cmy =
                my.clamp(0.0, math.max(0.0, outH - mapSize)).toDouble();
            _paintStandaloneMiniMap(
              canvas,
              Rect.fromLTWH(cmx, cmy, mapSize, mapSize),
              shape: settings.miniMapShape,
              s: frameScale,
              opacity: settings.miniMapOpacity,
              tiles: standaloneMapTiles,
            );
          }
        }

        if (hasCompassBurn) {
          _paintCompassHudOnCanvas(
            canvas,
            outW: outW,
            outH: outH,
            margin: margin,
            s: frameScale,
            headingDeg: compassHeading,
            settings: settings,
          );
        }
      }

      picture = recorder.endRecording();
      final verifiedRgba = await rasterizePictureVerified(
        picture,
        width: outW,
        height: outH,
        format: ui.ImageByteFormat.rawRgba,
        isTransparentOverlay: false,
      );
      if (verifiedRgba != null) {
        return _CanvasRenderResult(
          rgbaBytes: verifiedRgba,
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
      standaloneMapTiles?.dispose();
      picture?.dispose();
      photo?.dispose();
      codec?.dispose();
    }
  }

  static List<MapTileCoord> _neededMiniMapTiles(double lat, double lng) {
    final c = MapTileCacheService.latLngToTile(lat, lng, kWatermarkMiniMapZoom);
    final n = 1 << c.z;
    final frac = MapTileCacheService.latLngToWorldFraction(lat, lng);
    final fx = (frac.dx * n) - c.x;
    final fy = (frac.dy * n) - c.y;
    final dx = fx < 0.5 ? -1 : 1;
    final dy = fy < 0.5 ? -1 : 1;
    final xs = [c.x, ((c.x + dx) % n + n) % n];
    final ys = [c.y, (c.y + dy).clamp(0, n - 1)];
    final coords = <MapTileCoord>[];
    for (final y in ys) {
      for (final x in xs) {
        final coord = MapTileCoord(c.z, x, y);
        if (!coords.contains(coord)) coords.add(coord);
      }
    }
    return coords;
  }

  Future<_LoadedMiniMapTiles?> _loadMiniMapTiles(
    double lat,
    double lng, {
    required bool cacheOnly,
  }) async {
    final centerCoord =
        MapTileCacheService.latLngToTile(lat, lng, kWatermarkMiniMapZoom);
    final n = 1 << centerCoord.z;
    final frac = MapTileCacheService.latLngToWorldFraction(lat, lng);
    final worldTileX = frac.dx * n;
    final worldTileY = frac.dy * n;
    final needed = _neededMiniMapTiles(lat, lng);
    final cache = MapTileCacheService.instance;

    final rawTiles = <MapTileCoord, Uint8List>{};
    final missing = <MapTileCoord>[];
    for (final coord in needed) {
      final mem = cache.peekMemoryTile(coord.z, coord.x, coord.y);
      if (mem != null && mem.isNotEmpty) {
        rawTiles[coord] = mem;
      } else {
        missing.add(coord);
      }
    }
    if (missing.isNotEmpty) {
      try {
        final fetched = await Future.wait(
          missing.map((coord) async {
            final bytes = await cache
                .getTileBytes(coord.z, coord.x, coord.y, cacheOnly: cacheOnly)
                .timeout(const Duration(milliseconds: 550), onTimeout: () => null);
            return (coord, bytes);
          }),
        );
        for (final (coord, bytes) in fetched) {
          if (bytes != null && bytes.isNotEmpty) {
            rawTiles[coord] = bytes;
          }
        }
      } catch (e) {
        debugPrint('WatermarkService: mini-map tile fetch skipped: $e');
      }
    }
    if (rawTiles.isEmpty) return null;

    final decoded = <MapTileCoord, ui.Image>{};
    try {
      for (final entry in rawTiles.entries) {
        final codec = await ui.instantiateImageCodec(entry.value);
        try {
          final frame = await codec.getNextFrame();
          decoded[entry.key] = frame.image;
        } finally {
          codec.dispose();
        }
      }
    } catch (e) {
      debugPrint('WatermarkService: mini-map tile decode skipped: $e');
    }
    if (decoded.isEmpty) return null;
    return _LoadedMiniMapTiles(
      centerCoord: centerCoord,
      worldTileX: worldTileX,
      worldTileY: worldTileY,
      tiles: decoded,
    );
  }

  static void _paintRedLocationPin(
    Canvas canvas,
    Offset pinTip, {
    required double pinH,
    required double s,
  }) {
    final headR = pinH * 0.30;
    final headCenter = Offset(pinTip.dx, pinTip.dy - pinH * 0.62);
    final pinPath = Path()
      ..moveTo(pinTip.dx, pinTip.dy)
      ..quadraticBezierTo(
        headCenter.dx - headR * 1.15,
        headCenter.dy + headR * 0.85,
        headCenter.dx - headR,
        headCenter.dy,
      )
      ..arcToPoint(
        Offset(headCenter.dx + headR, headCenter.dy),
        radius: Radius.circular(headR),
        largeArc: true,
        clockwise: true,
      )
      ..quadraticBezierTo(
        headCenter.dx + headR * 1.15,
        headCenter.dy + headR * 0.85,
        pinTip.dx,
        pinTip.dy,
      )
      ..close();
    canvas.drawPath(
      pinPath,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.8, 2.0 * s),
    );
    canvas.drawPath(
      pinPath,
      Paint()..color = const Color(0xFFEF4444),
    );
    canvas.drawCircle(
      headCenter,
      headR * 0.40,
      Paint()..color = Colors.white,
    );
  }

  static void _paintOfflineRadarGrid(
    Canvas canvas,
    Rect mapRect,
    Offset centerPt,
    double s,
  ) {
    canvas.drawRect(
      mapRect,
      Paint()..color = const Color(0xFF0F172A),
    );
    final minorGridPaint = Paint()
      ..color = const Color(0xFF94A3B8).withValues(alpha: 0.24)
      ..strokeWidth = math.max(0.7, 0.8 * s);
    const gridDivs = 6;
    for (int i = 1; i < gridDivs; i++) {
      final t = i / gridDivs;
      final gx = mapRect.left + mapRect.width * t;
      final gy = mapRect.top + mapRect.height * t;
      canvas.drawLine(
        Offset(gx, mapRect.top),
        Offset(gx, mapRect.bottom),
        minorGridPaint,
      );
      canvas.drawLine(
        Offset(mapRect.left, gy),
        Offset(mapRect.right, gy),
        minorGridPaint,
      );
    }
    final crosshairPaint = Paint()
      ..color = const Color(0xFF38BDF8).withValues(alpha: 0.42)
      ..strokeWidth = math.max(0.9, 1.0 * s);
    canvas.drawLine(
      Offset(centerPt.dx, mapRect.top),
      Offset(centerPt.dx, mapRect.bottom),
      crosshairPaint,
    );
    canvas.drawLine(
      Offset(mapRect.left, centerPt.dy),
      Offset(mapRect.right, centerPt.dy),
      crosshairPaint,
    );
    final ringPaint = Paint()
      ..color = const Color(0xFF38BDF8).withValues(alpha: 0.30)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.85, 0.95 * s);
    canvas.drawCircle(centerPt, mapRect.shortestSide * 0.18, ringPaint);
    canvas.drawCircle(centerPt, mapRect.shortestSide * 0.35, ringPaint);
  }

  static void _paintStandaloneMiniMap(
    Canvas canvas,
    Rect mapRect, {
    required MiniMapShape shape,
    required double s,
    required double opacity,
    _LoadedMiniMapTiles? tiles,
  }) {
    final op = opacity.clamp(0.25, 1.0);
    final isCircle = shape == MiniMapShape.circle;
    final double cornerRadius = switch (shape) {
      MiniMapShape.circle => mapRect.width / 2.0,
      MiniMapShape.roundedSquare => mapRect.width * 0.18,
      MiniMapShape.square => math.max(1.5, 2.0 * s),
      MiniMapShape.mistyCorner => mapRect.width * 0.18,
    };
    final RRect shapeRRect =
        RRect.fromRectAndRadius(mapRect, Radius.circular(cornerRadius));
    final Path clipPath = isCircle
        ? (Path()..addOval(mapRect))
        : (Path()..addRRect(shapeRRect));

    // Soft outer drop shadow matching FulookStandaloneMiniMapWidget
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.36 * op)
      ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, 4.5 * s);
    canvas.save();
    canvas.translate(0, 2.0 * s);
    canvas.drawPath(clipPath, shadowPaint);
    canvas.restore();

    // Clipped map content with user opacity
    canvas.save();
    canvas.clipPath(clipPath);
    final mapAlpha = (op * 255).round().clamp(1, 255);
    canvas.saveLayer(
      mapRect,
      Paint()..color = Color.fromARGB(mapAlpha, 255, 255, 255),
    );
    final centerPt = mapRect.center;
    if (tiles != null && tiles.isNotEmpty) {
      final tilePx = mapRect.width * 1.35;
      final imgPaint = Paint()
        ..filterQuality = FilterQuality.high
        ..isAntiAlias = true;
      for (final entry in tiles.tiles.entries) {
        final coord = entry.key;
        final img = entry.value;
        final left = centerPt.dx + (coord.x - tiles.worldTileX) * tilePx;
        final top = centerPt.dy + (coord.y - tiles.worldTileY) * tilePx;
        canvas.drawImageRect(
          img,
          Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
          Rect.fromLTWH(left, top, tilePx + 0.5, tilePx + 0.5),
          imgPaint,
        );
      }
    } else {
      _paintOfflineRadarGrid(canvas, mapRect, centerPt, s);
    }
    canvas.restore(); // end opacity layer

    // Crisp red pin centered directly on exact GPS coordinate
    _paintRedLocationPin(
      canvas,
      centerPt,
      pinH: math.max(15.0, mapRect.width * 0.24),
      s: s,
    );
    canvas.restore(); // end clip

    // Crisp translucent white frame border
    final borderPaint = Paint()
      ..color = Colors.white.withValues(alpha: (0.88 * op).clamp(0.45, 0.92))
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.2, 1.8 * s)
      ..isAntiAlias = true;
    if (isCircle) {
      canvas.drawOval(mapRect.deflate(borderPaint.strokeWidth * 0.5), borderPaint);
    } else {
      canvas.drawRRect(
        shapeRRect.deflate(borderPaint.strokeWidth * 0.5),
        borderPaint,
      );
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
  }) async {
    if (!settings.showWatermark) return const _PreparedWatermark.empty();

    final cleanHash = shortHash?.trim() ?? '';
    final cleanProject = settings.projectName.trim();
    final cleanInspector = settings.inspectorName.trim();
    final cleanAddress = FulookWatermarkFormatter.resolveDisplayAddress(
      settings: settings,
      position: position,
      address: address,
      includePendingPlaceholder: false,
    ).text;
    final cleanNote = settings.customNote.trim();

    final showBrand = settings.showAppName;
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
    _LoadedMiniMapTiles? miniMapTiles;
    try {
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

    final mapCoords = settings.effectiveMiniMapCoords(
      gpsLat: position?.latitude,
      gpsLng: position?.longitude,
    );
    final hasAttachedMistyMap =
        settings.isAttachedMistyMiniMap && mapCoords != null;
    final hasSameCornerStandaloneMap = settings.isStandaloneMiniMap &&
        settings.effectiveMiniMapPosition == settings.watermarkPosition &&
        mapCoords != null;
    if (mapCoords != null &&
        (hasAttachedMistyMap || hasSameCornerStandaloneMap)) {
      miniMapTiles = await _loadMiniMapTiles(
        mapCoords.latitude,
        mapCoords.longitude,
        cacheOnly: settings.offlineMode && !settings.hasCustomMapPin,
      );
    }

    final bool renderAttachedMistyMap =
        hasAttachedMistyMap && miniMapTiles != null && miniMapTiles.isNotEmpty;
    final miniMapScale =
        settings.miniMapSizePercent.clamp(60.0, 150.0) / 100.0;
    final miniMapSize = renderAttachedMistyMap
        ? (math.min(196.0 * s, math.max(88.0, innerMaxW * 0.52)) * miniMapScale)
            .clamp(64.0, innerMaxW * 0.68)
        : 0.0;
    final textColumnMaxW = renderAttachedMistyMap
        ? math.max(40.0, innerMaxW - miniMapSize * 0.58)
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

    // 1. Top logo badge only (no brand text next to logo)
    if (showBrand && logoImage != null) {
      final rawLogoPercent = settings.logoSizePercent;
      final logoScale =
          (rawLogoPercent.isFinite ? rawLogoPercent : 100.0).clamp(40.0, 300.0) /
              100.0;
      final baseIconSize = settings.hasMiniMapEnabled
          ? 40.0
          : (styleIndex == 1 ? 30.0 : (styleIndex == 0 ? 52.0 : 36.0));
      final rawIconSize = baseIconSize * s * logoScale;
      final iconSize = math.min(rawIconSize, textColumnMaxW);

      colBlocks.add((
        height: iconSize,
        width: iconSize,
        bottomGap: 4.0 * s,
        paint: (Canvas canvas, double x, double y, double colW) {
          final bx = isRightAligned ? (x + colW - iconSize) : x;
          final imgW = logoImage.width.toDouble();
          final imgH = logoImage.height.toDouble();
          final fitScale = math.min(iconSize / imgW, iconSize / imgH);
          final drawW = imgW * fitScale;
          final drawH = imgH * fitScale;
          final boxRect = Rect.fromLTWH(bx, y, iconSize, iconSize);
          final dst = Rect.fromLTWH(
            bx + (iconSize - drawW) / 2.0,
            y + (iconSize - drawH) / 2.0,
            drawW,
            drawH,
          );
          canvas.save();
          canvas.clipRRect(
            RRect.fromRectAndRadius(
              boxRect,
              Radius.circular((iconSize * 0.20).clamp(3.0 * s, 28.0 * s)),
            ),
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
        },
      ));
    }

    // 2. Date & Time block
    final timeStr = FulookWatermarkFormatter.formatTime(now, settings);
    if (settings.showDateTime) {
      if (styleIndex == 0 || styleIndex == 2) {
        final clockSize = (styleIndex == 0 ? 38.0 : 24.0) * fs;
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
      } else if (styleIndex == 3) {
        final shortDate = FulookWatermarkFormatter.formatShortDate(now);
        final weekdayStr = FulookWatermarkFormatter.weekdayVi(now);
        final metaParts = <String>[
          shortDate,
          if (settings.showWeekday) weekdayStr,
          if (showInspector) cleanInspector,
        ];
        final tp = makePainter(
          TextSpan(
            text: '$timeStr  ·  ${metaParts.join(' · ')}',
            style: TextStyle(
              color: const Color(0xFFF8FAFC),
              fontSize: 18.0 * fs,
              fontWeight: FontWeight.w600,
              height: 1.12,
              fontFeatures: const [ui.FontFeature.tabularFigures()],
              shadows: shadows,
            ),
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
                  fontSize: (styleIndex == 1 ? 17.0 : 26.0) * fs,
                  fontWeight: FontWeight.w800,
                  height: 1.05,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                  shadows: shadows,
                ),
              ),
              TextSpan(
                text: '•  $dateMeta',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.92),
                  fontSize: 11.2 * fs,
                  fontWeight: FontWeight.w600,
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
      final isMinimal = styleIndex == 1;
      final isTelemetry = styleIndex == 2;
      addTextBlock(
        cleanAddress,
        TextStyle(
          color: Colors.white,
          fontSize: (styleIndex == 0
                  ? 13.0
                  : (isMinimal
                      ? 11.2
                      : (isTelemetry ? 11.8 : 12.2))) *
              fs,
          fontFamily: isTelemetry ? 'monospace' : null,
          fontWeight: FontWeight.w700,
          height: isMinimal ? 1.22 : 1.3,
          shadows: shadows,
        ),
        maxLines: isMinimal ? 2 : 3,
        ellipsis: '…',
        bottomGap: (isMinimal ? 1.5 : 2.5) * s,
      );
    }

    void addTelemetry() {
      if (telemetryItems.isEmpty) return;
      final isMinimal = styleIndex == 1;
      final isTelemetry = styleIndex == 2;
      addTextBlock(
        telemetryItems.join(isTelemetry ? ' | ' : ' • '),
        TextStyle(
          color: isTelemetry
              ? const Color(0xFFBAE6FD)
              : const Color(0xFFF8FAFC),
          fontSize: (styleIndex == 0
                  ? 11.2
                  : (isMinimal ? 10.0 : 10.8)) *
              fs,
          fontFamily: isTelemetry ? 'monospace' : null,
          fontWeight: FontWeight.w600,
          height: 1.28,
          shadows: shadows,
        ),
        maxLines: 3,
        ellipsis: '…',
        bottomGap: (isMinimal ? 1.5 : 2.5) * s,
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
      inspectorLabel = settings.showDateTime
          ? null
          : AppStrings.t('Kiểm định: $cleanInspector', 'Inspector: $cleanInspector');
    } else {
      inspectorLabel = styleIndex == 2
          ? AppStrings.t('NV: $cleanInspector', 'ID: $cleanInspector')
          : AppStrings.t('Người chụp: $cleanInspector', 'By: $cleanInspector');
    }

    final String? projectLabel = !showProject
        ? null
        : (styleIndex == 1
            ? cleanProject
            : AppStrings.t('Dự án: $cleanProject', 'Project: $cleanProject'));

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
      final hashTp = makePainter(
        TextSpan(
          text: cleanHash,
          style: TextStyle(
            color: const Color(0xFFF8FAFC),
            fontSize: 8.8 * fs,
            fontWeight: FontWeight.w600,
            fontFamily: 'monospace',
            letterSpacing: 0.1 * fs,
            shadows: shadows,
          ),
        ),
        maxW: double.infinity,
        maxLines: 1,
      );
      final hashScale = hashTp.width > textColumnMaxW
          ? (textColumnMaxW / hashTp.width)
          : 1.0;
      final drawW = hashTp.width * hashScale;
      final drawH = hashTp.height * hashScale;
      colBlocks.add((
        height: drawH,
        width: drawW,
        bottomGap: 2.5 * s,
        paint: (Canvas canvas, double x, double y, double colW) {
          final tx = isRightAligned ? (x + colW - drawW) : x;
          if (hashScale < 1.0) {
            canvas.save();
            canvas.translate(tx, y);
            canvas.scale(hashScale);
            hashTp.paint(canvas, Offset.zero);
            canvas.restore();
          } else {
            hashTp.paint(canvas, Offset(tx, y));
          }
        },
      ));
    }

    if (colBlocks.isEmpty) {
      logoImage?.dispose();
      miniMapTiles?.dispose();
      return const _PreparedWatermark.empty();
    }

    double colW = 0;
    double colH = 0;
    for (int i = 0; i < colBlocks.length; i++) {
      colW = math.max(colW, colBlocks[i].width);
      colH += colBlocks[i].height;
      if (i < colBlocks.length - 1) colH += colBlocks[i].bottomGap;
    }

    double contentW = colW;
    double contentH = colH;
    double totalW = colW + padX * 2;
    double totalH = colH + padY * 2;
    Rect? bgRectOverride;

    if (renderAttachedMistyMap) {
      final loadedTiles = miniMapTiles;
      contentW = innerMaxW;
      contentH = math.max(miniMapSize, colH);
      totalW = contentW + padX * 2;
      totalH = contentH + padY * 2;
      drawOps.add((Canvas canvas, Offset origin) {
        final isTop = settings.watermarkPosition == WatermarkPosition.topLeft ||
            settings.watermarkPosition == WatermarkPosition.topRight;
        final bleed = 5.5 * s;
        final mapX = isRightAligned
            ? (origin.dx - bleed)
            : (origin.dx + contentW - miniMapSize + bleed);
        final mapY = isTop
            ? (origin.dy - bleed)
            : (origin.dy + (contentH - miniMapSize) + bleed);
        final mapRect = Rect.fromLTWH(mapX, mapY, miniMapSize, miniMapSize);
        final pinTip = Offset(
          mapRect.left + (isRightAligned ? 0.26 : 0.74) * miniMapSize,
          mapRect.top + (isTop ? 0.26 : 0.74) * miniMapSize,
        );

        // Corner-anchored misty radial dissolve with multi-tile exact GPS centering
        final mapAlpha =
            (settings.miniMapOpacity.clamp(0.25, 1.0) * 255).round();
        canvas.saveLayer(
          mapRect,
          Paint()..color = Color.fromARGB(mapAlpha, 255, 255, 255),
        );
        canvas.save();
        canvas.clipRect(mapRect);
        final tilePx = miniMapSize * 1.15;
        final imgPaint = Paint()
          ..filterQuality = FilterQuality.high
          ..isAntiAlias = true;
        for (final entry in loadedTiles.tiles.entries) {
          final coord = entry.key;
          final img = entry.value;
          final left = pinTip.dx + (coord.x - loadedTiles.worldTileX) * tilePx;
          final top = pinTip.dy + (coord.y - loadedTiles.worldTileY) * tilePx;
          canvas.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            Rect.fromLTWH(left, top, tilePx + 0.5, tilePx + 0.5),
            imgPaint,
          );
        }
        canvas.restore();
        final cornerAnchor = Offset(
          isRightAligned ? mapRect.left : mapRect.right,
          isTop ? mapRect.top : mapRect.bottom,
        );
        canvas.drawRect(
          mapRect,
          Paint()
            ..blendMode = BlendMode.dstIn
            ..shader = ui.Gradient.radial(
              cornerAnchor,
              miniMapSize * 0.78,
              const [
                Colors.white,
                Colors.white,
                Color(0x44FFFFFF),
                Colors.transparent,
              ],
              const [0.0, 0.38, 0.68, 0.86],
            ),
        );
        canvas.restore();

        _paintRedLocationPin(
          canvas,
          pinTip,
          pinH: math.max(14.0, miniMapSize * 0.16),
          s: s,
        );

        final textStartX =
            isRightAligned ? (origin.dx + contentW - colW) : origin.dx;
        double curY = isTop ? origin.dy : (origin.dy + (contentH - colH));
        for (int i = 0; i < colBlocks.length; i++) {
          final b = colBlocks[i];
          b.paint(canvas, textStartX, curY, colW);
          curY += b.height + (i < colBlocks.length - 1 ? b.bottomGap : 0.0);
        }
      });
    } else if (hasSameCornerStandaloneMap) {
      final loadedTiles = miniMapTiles;
      final isTop = settings.watermarkPosition == WatermarkPosition.topLeft ||
          settings.watermarkPosition == WatermarkPosition.topRight;
      final refShortEdge = scale * FulookWatermarkFormatter.referenceShortEdge;
      final standaloneSize =
          FulookWatermarkFormatter.computeStandaloneMiniMapSize(
        frameScale: scale,
        shortEdge: refShortEdge,
        sizePercent: settings.miniMapSizePercent,
      );
      final standaloneGap = math.max(6.0, 8.0 * scale);
      final textCardW = colW + padX * 2;
      final textCardH = colH + padY * 2;
      totalW = math.max(textCardW, standaloneSize);
      totalH = textCardH + standaloneGap + standaloneSize;
      contentW = totalW;
      contentH = totalH;

      final double mapLocalX = isRightAligned ? (totalW - standaloneSize) : 0.0;
      final double textCardLocalX = isRightAligned ? (totalW - textCardW) : 0.0;
      final double textCardLocalY =
          isTop ? 0.0 : (standaloneSize + standaloneGap);
      final double mapLocalY =
          isTop ? (textCardH + standaloneGap) : 0.0;
      bgRectOverride = Rect.fromLTWH(
        textCardLocalX,
        textCardLocalY,
        textCardW,
        textCardH,
      );

      drawOps.add((Canvas canvas, Offset origin) {
        _paintStandaloneMiniMap(
          canvas,
          Rect.fromLTWH(
            origin.dx + mapLocalX,
            origin.dy + mapLocalY,
            standaloneSize,
            standaloneSize,
          ),
          shape: settings.miniMapShape,
          s: scale,
          opacity: settings.miniMapOpacity,
          tiles: loadedTiles,
        );
        final textStartX = origin.dx + textCardLocalX + padX;
        double curY = origin.dy + textCardLocalY + padY;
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
            .map((sh) => sh.blurRadius * 1.6 + sh.offset.distance)
            .reduce(math.max)
        : 4.0 * s;

    return _PreparedWatermark(
      painters,
      drawOps,
      contentWidth: contentW,
      contentHeight: contentH,
      cardPaddingX: padX,
      cardPaddingY: padY,
      cardRadius: 12.0 * s,
      bgOpacity: bgOpacity,
      bgRectOverride: bgRectOverride,
      totalWidth: totalW,
      totalHeight: totalH,
      shadowPad: math.max(
        shadowBlurMax + 3.0 * s,
        hasSameCornerStandaloneMap ? 12.0 * scale : 0.0,
      ),
      miniMapTiles: miniMapTiles,
      logoImage: logoImage,
    );
    } catch (_) {
      logoImage?.dispose();
      miniMapTiles?.dispose();
      rethrow;
    }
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
    int width = 720,
    double? targetAspectRatio,
  }) async {
    final rendered = await _renderWatermarkOverlayPngWithMetrics(
      settings: settings,
      position: position,
      address: address,
      compassHeading: compassHeading,
      timestamp: timestamp,
      gnss: gnss,
      env: env,
      shortHash: shortHash,
      width: width,
      targetAspectRatio: targetAspectRatio,
    );
    return rendered?.file;
  }

  Future<({File file, double padPx})?> _renderWatermarkOverlayPngWithMetrics({
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    DateTime? timestamp,
    GnssSnapshot? gnss,
    EnvironmentData? env,
    String? shortHash,
    int width = 720,
    double? targetAspectRatio,
  }) async {
    if (!settings.showWatermark) return null;

    _PreparedWatermark? prepared;
    ui.Picture? picture;

    try {
      final refShort = width.clamp(240, 3840).toDouble();
      final frameScale =
          (refShort / FulookWatermarkFormatter.referenceShortEdge)
              .clamp(0.35, 24.0)
              .toDouble();
      final margin = (refShort * FulookWatermarkFormatter.marginFraction)
          .clamp(8.0, refShort * 0.25)
          .toDouble();
      // For landscape videos with Mini-Map enabled, span the full landscape frame
      // width so the corner Mini-Map lands at the true opposite edge of the video.
      final double refFrameW = (targetAspectRatio != null &&
              targetAspectRatio.isFinite &&
              targetAspectRatio > 1.02)
          ? (refShort * targetAspectRatio).clamp(refShort, 3840.0)
          : refShort;
      final availableTextWidth = math.max(1.0, refFrameW - margin * 2);
      final hasMapCoords = settings.effectiveMiniMapCoords(
            gpsLat: position?.latitude,
            gpsLng: position?.longitude,
          ) !=
          null;
      final maxTextWidth =
          FulookWatermarkFormatter.computeEffectiveWatermarkMaxWidth(
        settings: settings,
        availSpan: availableTextWidth,
        shortEdge: refShort,
        frameScale: frameScale,
        hasMiniMapCoords: hasMapCoords,
      );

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
      );

      if (prepared.isEmpty) return null;

      final pad = math
          .max(
            prepared.shadowPad,
            settings.hasMiniMapEnabled ? 12.0 * frameScale : 6.0,
          )
          .ceilToDouble();
      final imgWidth = (prepared.totalWidth + pad * 2).ceil().clamp(2, 4096);
      final imgHeight = (prepared.totalHeight + pad * 2).ceil().clamp(2, 4096);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, imgWidth.toDouble(), imgHeight.toDouble()),
        Paint()..blendMode = BlendMode.clear,
      );
      prepared.paint(canvas, Offset(pad, pad));

      picture = recorder.endRecording();
      final straightRgba = await rasterizePictureVerified(
        picture,
        width: imgWidth,
        height: imgHeight,
        format: ui.ImageByteFormat.rawStraightRgba,
        isTransparentOverlay: true,
      );
      if (straightRgba == null) return null;

      final pngReq = _PngEncodeRequest(
        straightRgbaBytes: straightRgba,
        width: imgWidth,
        height: imgHeight,
      );
      final pngBytes = straightRgba.length > 160 * 1024
          ? await compute(_encodePngFromStraightRgba, pngReq)
          : _encodePngFromStraightRgba(pngReq);

      Directory tempDir;
      try {
        tempDir = await getTemporaryDirectory();
      } catch (_) {
        tempDir = Directory.systemTemp;
      }

      final file = File(
        '${tempDir.path}/fulook_wm_overlay_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(pngBytes, flush: false);
      return (file: file, padPx: pad);
    } catch (e) {
      debugPrint('WatermarkService renderWatermarkOverlayPng error: $e');
      return null;
    } finally {
      prepared?.dispose();
      picture?.dispose();
    }
  }

  Future<({File file, double padPx})?> _renderStandaloneMiniMapPngWithMetrics({
    required SettingsModel settings,
    required double latitude,
    required double longitude,
    int width = 720,
  }) async {
    _LoadedMiniMapTiles? tiles;
    ui.Picture? picture;
    try {
      final refShort = width.clamp(240, 3840).toDouble();
      final frameScale =
          (refShort / FulookWatermarkFormatter.referenceShortEdge)
              .clamp(0.35, 24.0)
              .toDouble();
      final mapSize = FulookWatermarkFormatter.computeStandaloneMiniMapSize(
        frameScale: frameScale,
        shortEdge: refShort,
        sizePercent: settings.miniMapSizePercent,
      );
      tiles = await _loadMiniMapTiles(
        latitude,
        longitude,
        cacheOnly: settings.offlineMode && !settings.hasCustomMapPin,
      );
      final pad = math.max(12.0, 12.0 * frameScale).ceilToDouble();
      final imgW = (mapSize + pad * 2).ceil().clamp(2, 2048);
      final imgH = (mapSize + pad * 2).ceil().clamp(2, 2048);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, imgW.toDouble(), imgH.toDouble()),
        Paint()..blendMode = BlendMode.clear,
      );
      _paintStandaloneMiniMap(
        canvas,
        Rect.fromLTWH(pad, pad, mapSize, mapSize),
        shape: settings.miniMapShape,
        s: frameScale,
        opacity: settings.miniMapOpacity,
        tiles: tiles,
      );
      picture = recorder.endRecording();
      final straightRgba = await rasterizePictureVerified(
        picture,
        width: imgW,
        height: imgH,
        format: ui.ImageByteFormat.rawStraightRgba,
        isTransparentOverlay: true,
      );
      if (straightRgba == null) return null;
      final pngReq = _PngEncodeRequest(
        straightRgbaBytes: straightRgba,
        width: imgW,
        height: imgH,
      );
      final pngBytes = straightRgba.length > 160 * 1024
          ? await compute(_encodePngFromStraightRgba, pngReq)
          : _encodePngFromStraightRgba(pngReq);

      Directory tempDir;
      try {
        tempDir = await getTemporaryDirectory();
      } catch (_) {
        tempDir = Directory.systemTemp;
      }
      final file = File(
        '${tempDir.path}/fulook_map_overlay_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(pngBytes, flush: false);
      return (file: file, padPx: pad);
    } catch (e) {
      debugPrint('WatermarkService renderStandaloneMiniMapPng error: $e');
      return null;
    } finally {
      tiles?.dispose();
      picture?.dispose();
    }
  }

  Future<({File file, double padPx})?> _renderCompassHudOverlayPngWithMetrics({
    required SettingsModel settings,
    required double headingDeg,
    int width = 720,
  }) async {
    ui.Picture? picture;
    try {
      final refShort = width.clamp(240, 3840).toDouble();
      final frameScale =
          (refShort / FulookWatermarkFormatter.referenceShortEdge)
              .clamp(0.35, 24.0)
              .toDouble();
      final rect = _measureCompassHudRect(
        outW: refShort.round(),
        outH: refShort.round(),
        s: frameScale,
        headingDeg: headingDeg,
        settings: settings,
      );
      final pad = math.max(8.0, 10.0 * frameScale).ceilToDouble();
      final imgW = (rect.width + pad * 2).ceil().clamp(2, 1024);
      final imgH = (rect.height + pad * 2).ceil().clamp(2, 1024);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, imgW.toDouble(), imgH.toDouble()),
        Paint()..blendMode = BlendMode.clear,
      );
      _paintCompassHudOnCanvas(
        canvas,
        outW: imgW,
        outH: imgH,
        margin: 0.0,
        s: frameScale,
        headingDeg: headingDeg,
        settings: settings,
        originOverride: Offset(pad, pad),
      );
      picture = recorder.endRecording();
      final straightRgba = await rasterizePictureVerified(
        picture,
        width: imgW,
        height: imgH,
        format: ui.ImageByteFormat.rawStraightRgba,
        isTransparentOverlay: true,
      );
      if (straightRgba == null) return null;
      final pngReq = _PngEncodeRequest(
        straightRgbaBytes: straightRgba,
        width: imgW,
        height: imgH,
      );
      final pngBytes = straightRgba.length > 160 * 1024
          ? await compute(_encodePngFromStraightRgba, pngReq)
          : _encodePngFromStraightRgba(pngReq);

      Directory tempDir;
      try {
        tempDir = await getTemporaryDirectory();
      } catch (_) {
        tempDir = Directory.systemTemp;
      }
      final file = File(
        '${tempDir.path}/fulook_compass_overlay_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(pngBytes, flush: false);
      return (file: file, padPx: pad);
    } catch (e) {
      debugPrint('WatermarkService renderCompassHudOverlayPng error: $e');
      return null;
    } finally {
      picture?.dispose();
    }
  }

  static const MethodChannel _videoWatermarkChannel =
      MethodChannel('com.fulook.fulook/video_watermark');

  /// Hardware-accelerated MP4 watermark burn-in and/or aspect-ratio crop
  /// (Android Media3 Transformer / iOS AVFoundation).
  /// Returns `true` if [outputPath] was written successfully.
  Future<bool> burnWatermarkToVideo({
    required String inputPath,
    required String outputPath,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    DateTime? timestamp,
    GnssSnapshot? gnss,
    EnvironmentData? env,
    String? shortHash,
    double? targetAspectRatio,
    int captureQuarterTurns = 0,
    int referenceWidth = 720,
  }) async {
    final wantsWatermark = settings.showWatermark;
    final wantsCompass = settings.showCompassHud &&
        compassHeading != null &&
        compassHeading.isFinite;
    final wantsCrop = targetAspectRatio != null &&
        targetAspectRatio.isFinite &&
        targetAspectRatio >= 0.2 &&
        targetAspectRatio <= 5.0;
    final normQuarterTurns = ((captureQuarterTurns % 4) + 4) % 4;
    if ((!wantsWatermark &&
            !wantsCompass &&
            !wantsCrop &&
            normQuarterTurns == 0) ||
        !(Platform.isAndroid || Platform.isIOS)) {
      return false;
    }
    File? overlayPng;
    double overlayPadPx = 0.0;
    File? miniMapPng;
    double miniMapPadPx = 0.0;
    File? compassPng;
    double compassPadPx = 0.0;
    try {
      if (wantsWatermark) {
        final rendered = await _renderWatermarkOverlayPngWithMetrics(
          settings: settings,
          position: position,
          address: address,
          compassHeading: compassHeading,
          timestamp: timestamp,
          gnss: gnss,
          env: env,
          shortHash: shortHash,
          width: referenceWidth,
          targetAspectRatio: wantsCrop ? targetAspectRatio : null,
        );
        overlayPng = rendered?.file;
        overlayPadPx = rendered?.padPx ?? 0.0;
        if ((overlayPng == null || !await overlayPng.exists()) &&
            !wantsCompass &&
            !wantsCrop &&
            normQuarterTurns == 0) {
          return false;
        }
        final mapCoords = settings.effectiveMiniMapCoords(
          gpsLat: position?.latitude,
          gpsLng: position?.longitude,
        );
        if (settings.isStandaloneMiniMap &&
            settings.effectiveMiniMapPosition != settings.watermarkPosition &&
            mapCoords != null) {
          final renderedMap = await _renderStandaloneMiniMapPngWithMetrics(
            settings: settings,
            latitude: mapCoords.latitude,
            longitude: mapCoords.longitude,
            width: referenceWidth,
          );
          miniMapPng = renderedMap?.file;
          miniMapPadPx = renderedMap?.padPx ?? 0.0;
        }
      }

      if (wantsCompass) {
        final renderedCompass = await _renderCompassHudOverlayPngWithMetrics(
          settings: settings,
          headingDeg: compassHeading,
          width: referenceWidth,
        );
        compassPng = renderedCompass?.file;
        compassPadPx = renderedCompass?.padPx ?? 0.0;
      }

      if (overlayPng == null &&
          compassPng == null &&
          !wantsCrop &&
          normQuarterTurns == 0) {
        return false;
      }

      final res = await _videoWatermarkChannel.invokeMethod<dynamic>(
        'burnWatermark',
        <String, dynamic>{
          'inputPath': inputPath,
          'outputPath': outputPath,
          'watermarkPngPath': overlayPng?.path ?? '',
          'position': settings.watermarkPosition.name,
          'marginFraction': FulookWatermarkFormatter.marginFraction,
          'referenceWidth': referenceWidth.toDouble(),
          'overlayPadPx': overlayPadPx,
          if (miniMapPng != null) 'secondaryPngPath': miniMapPng.path,
          if (miniMapPng != null)
            'secondaryPosition': settings.effectiveMiniMapPosition.name,
          if (miniMapPng != null) 'secondaryOverlayPadPx': miniMapPadPx,
          if (compassPng != null) 'tertiaryPngPath': compassPng.path,
          if (compassPng != null)
            'tertiaryPosition':
                FulookWatermarkFormatter.resolveCompassPosition(settings).name,
          if (compassPng != null) 'tertiaryOverlayPadPx': compassPadPx,
          if (wantsCrop) 'targetAspectRatio': targetAspectRatio,
          if (normQuarterTurns != 0) 'quarterTurns': normQuarterTurns,
        },
      );
      final ok = res == true || (res is String && res.trim().isNotEmpty);
      if (ok) {
        final outFile = File(outputPath);
        return await outFile.exists() && await outFile.length() > 0;
      }
      return false;
    } catch (e) {
      debugPrint('WatermarkService burnWatermarkToVideo error: $e');
      return false;
    } finally {
      if (overlayPng != null) {
        try {
          if (await overlayPng.exists()) await overlayPng.delete();
        } catch (_) {}
      }
      if (miniMapPng != null) {
        try {
          if (await miniMapPng.exists()) await miniMapPng.delete();
        } catch (_) {}
      }
      if (compassPng != null) {
        try {
          if (await compassPng.exists()) await compassPng.delete();
        } catch (_) {}
      }
    }
  }

  Rect _measureCompassHudRect({
    required int outW,
    required int outH,
    required double s,
    required double headingDeg,
    required SettingsModel settings,
  }) {
    final normalized = ((headingDeg % 360) + 360) % 360;
    final deg = normalized.round() % 360;
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    final dir = dirs[((normalized + 22.5) / 45.0).floor() % 8];

    final dialSize = 24.0 * s;
    final hPad = settings.compassHudBackground ? 10.0 * s : 4.0 * s;
    final vPad = settings.compassHudBackground ? 6.0 * s : 2.0 * s;
    final gap = 6.0 * s;

    final tp = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(
            text: '$deg° ',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12.0 * s,
              fontWeight: FontWeight.w700,
            ),
          ),
          TextSpan(
            text: dir,
            style: TextStyle(
              color: Colors.white,
              fontSize: 11.0 * s,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final totalW = hPad * 2 + dialSize + gap + tp.width;
    final totalH = math.max(dialSize, tp.height) + vPad * 2;
    tp.dispose();

    final compassPos = FulookWatermarkFormatter.resolveCompassPosition(settings);
    final bool compassIsLeft = compassPos == WatermarkPosition.topLeft ||
        compassPos == WatermarkPosition.bottomLeft;
    final bool compassIsTop = compassPos == WatermarkPosition.topLeft ||
        compassPos == WatermarkPosition.topRight;
    final double padEdge = 10.0 * s;
    final double x = compassIsLeft
        ? padEdge
        : math.max(padEdge, outW - padEdge - totalW);
    final double y = compassIsTop
        ? padEdge
        : math.max(padEdge, outH - 14.0 * s - totalH);
    return Rect.fromLTWH(x, y, totalW, totalH);
  }

  void _paintCompassHudOnCanvas(
    Canvas canvas, {
    required int outW,
    required int outH,
    required double margin,
    required double s,
    required double headingDeg,
    required SettingsModel settings,
    Offset? originOverride,
  }) {
    final normalized = ((headingDeg % 360) + 360) % 360;
    final deg = normalized.round() % 360;
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    final dir = dirs[((normalized + 22.5) / 45.0).floor() % 8];

    final dialSize = 24.0 * s;
    final hPad = settings.compassHudBackground ? 10.0 * s : 4.0 * s;
    final vPad = settings.compassHudBackground ? 6.0 * s : 2.0 * s;
    final gap = 6.0 * s;

    final textShadows = [
      Shadow(
        color: const Color(0xCC000000),
        blurRadius: 6.0 * s,
        offset: Offset(0, 1.0 * s),
      ),
    ];

    final tp = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(
            text: '$deg° ',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12.0 * s,
              fontWeight: FontWeight.w700,
              shadows: settings.compassHudBackground ? null : textShadows,
            ),
          ),
          TextSpan(
            text: dir,
            style: TextStyle(
              color: dir == 'N'
                  ? const Color(0xFFF87171)
                  : Colors.white.withValues(alpha: 0.84),
              fontSize: 11.0 * s,
              fontWeight: FontWeight.w700,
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

    final compassPos = FulookWatermarkFormatter.resolveCompassPosition(settings);
    final bool compassIsLeft = compassPos == WatermarkPosition.topLeft ||
        compassPos == WatermarkPosition.bottomLeft;
    final bool compassIsTop = compassPos == WatermarkPosition.topLeft ||
        compassPos == WatermarkPosition.topRight;
    final double padEdge = 10.0 * s;
    final double x = originOverride?.dx ??
        (compassIsLeft ? padEdge : math.max(padEdge, outW - padEdge - totalW));
    final double y = originOverride?.dy ??
        (compassIsTop ? padEdge : math.max(padEdge, outH - 14.0 * s - totalH));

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
