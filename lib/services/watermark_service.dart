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

/// Draw operation inside the unified Skia watermark layout.
typedef _CanvasDrawOp = void Function(Canvas canvas, Offset contentOrigin);

/// Prepared watermark layout & painters shared 1:1 between still photo stamping
/// and transparent PNG overlay rendering for native MP4 video burn-in.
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
        Paint()..color = Colors.black.withValues(alpha: bgOpacity),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.22)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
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

/// Flagship High-Performance image & video-overlay watermark stamping service.
/// Uses hardware-accelerated Skia/Impeller Canvas & TextPainter to render all 5
/// FULOOK Offline Pro styles with crisp Vietnamese UTF-8 typography, contrast
/// shadows, offline vector mini-map, deterministic GPU resource cleanup, and
/// off-thread JPEG quality-92 encoding.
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
    GnssSnapshot? gnss,
    EnvironmentData? env,
    String? shortHash,
  }) async {
    if (kIsWeb) {
      throw UnsupportedError('applyWatermark(File) is unsupported on Web; use applyWatermarkToBytes.');
    }
    final rawFile = File(imagePath);
    final bytes = await rawFile.readAsBytes();
    final stampedBytes = await applyWatermarkToBytes(
      imageBytes: bytes,
      settings: settings,
      position: position,
      address: address,
      compassHeading: compassHeading,
      timestamp: timestamp,
      gnss: gnss,
      env: env,
      shortHash: shortHash,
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

  /// Build shared watermark layout & typography matching [FulookWatermarkWidget] 1:1.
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
    final cleanHash = shortHash?.trim() ?? '';
    final cleanBrand = settings.appName.trim().toUpperCase();
    final cleanProject = settings.projectName.trim();
    final cleanInspector = settings.inspectorName.trim();
    final cleanAddress = address?.trim() ?? '';
    final cleanNote = settings.customNote.trim();

    final bool hasAnyCoreContent = (settings.showAppName && cleanBrand.isNotEmpty) ||
        settings.showDateTime ||
        settings.showCoordinates ||
        settings.showAltitude ||
        settings.showAccuracy ||
        settings.showHeading ||
        (settings.showAddress && cleanAddress.isNotEmpty) ||
        (settings.showCustomNote && cleanNote.isNotEmpty) ||
        (settings.showProject && cleanProject.isNotEmpty) ||
        (settings.showInspector && cleanInspector.isNotEmpty) ||
        settings.showSensorData ||
        (settings.showHash && cleanHash.isNotEmpty);

    if (!hasAnyCoreContent) {
      return const _PreparedWatermark.empty();
    }

    final logoImage = settings.showAppName ? await _getLogoImage() : null;
    final now = timestamp ?? DateTime.now();
    final s = scale;
    final fs = s * (settings.fontScalePercent.clamp(85.0, 115.0) / 100.0);
    final styleIndex = settings.watermarkStyle.clamp(0, 4);
    final accentColor = Color(settings.accentBarColorValue);
    final shadows = FulookWatermarkFormatter.shadowsFor(settings.shadowStyle, s);
    final bgOpacity = settings.stampBgOpacity.clamp(0.0, 0.65);

    final padX = bgOpacity > 0.005 ? 12.0 * s : 0.0;
    final padY = bgOpacity > 0.005 ? 10.0 * s : 0.0;
    final double innerMaxW = math.max(80.0, maxTextWidth - padX * 2);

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

    // Reserve Style 4 mini-map width if active without overflowing innerMaxW
    final double miniMapSize = styleIndex == 4 ? 64.0 * s : 0.0;
    final double miniMapGap = styleIndex == 4 ? 10.0 * s : 0.0;
    final double textColumnMaxW = styleIndex == 4
        ? math.max(40.0, innerMaxW - miniMapSize - miniMapGap)
        : innerMaxW;

    // Collect vertical blocks for the text column (drawn right or left of mini-map)
    final colBlocks = <({double height, double width, void Function(Canvas, double x, double y, double colW) paint})>[];

    final showBrand = settings.showAppName && cleanBrand.isNotEmpty;
    final showProject = settings.showProject && cleanProject.isNotEmpty;
    final showInspector = settings.showInspector && cleanInspector.isNotEmpty;
    final showAddress = settings.showAddress && cleanAddress.isNotEmpty;
    final showNote = settings.showCustomNote && cleanNote.isNotEmpty;
    final showHashRow = settings.showHash && cleanHash.isNotEmpty;

    // Helper: add top badge row (Brand + optional Project pill)
    void addTopBadgeRow({required bool projectFirst}) {
      if (!showBrand && !showProject) return;

      final iconSize = 15.0 * s;
      final iconGap = 5.0 * s;
      final gapBetween = 6.0 * s;

      TextPainter? brandTp;
      if (showBrand) {
        brandTp = makePainter(
          TextSpan(
            text: cleanBrand,
            style: TextStyle(
              color: const Color(0xFF7DD3FC),
              fontSize: 11.0 * fs,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
              shadows: shadows,
            ),
          ),
          maxW: math.max(40.0, textColumnMaxW - (logoImage != null ? iconSize + iconGap : 0.0)),
        );
      }

      TextPainter? projTp;
      double pillW = 0;
      double pillH = 0;
      final double pillPadX = 8.0 * s;
      final double pillPadY = 3.0 * s;
      if (showProject) {
        projTp = makePainter(
          TextSpan(
            text: cleanProject,
            style: TextStyle(
              color: Colors.white,
              fontSize: 10.5 * fs,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
          maxW: math.max(40.0, textColumnMaxW - pillPadX * 2),
          maxLines: 1,
          ellipsis: '…',
        );
        pillW = projTp.width + pillPadX * 2;
        pillH = projTp.height + pillPadY * 2;
      }

      final brandW = brandTp != null
          ? (logoImage != null ? iconSize + iconGap : 0.0) + brandTp.width
          : 0.0;
      final brandH = brandTp != null
          ? (logoImage != null ? math.max(iconSize, brandTp.height) : brandTp.height)
          : 0.0;

      final bool singleLine =
          (brandW + (brandTp != null && projTp != null ? gapBetween : 0.0) + pillW) <=
              textColumnMaxW;

      final double blockW = singleLine
          ? brandW + (brandTp != null && projTp != null ? gapBetween : 0.0) + pillW
          : math.max(brandW, pillW);
      final double blockH = singleLine
          ? math.max(brandH, pillH)
          : brandH + (brandTp != null && projTp != null ? 4.0 * s : 0.0) + pillH;

      colBlocks.add((
        height: blockH,
        width: blockW,
        paint: (Canvas canvas, double x, double y, double colW) {
          void paintBrand(double bx, double by) {
            if (brandTp == null) return;
            if (logoImage != null) {
              final src = Rect.fromLTWH(
                0,
                0,
                logoImage.width.toDouble(),
                logoImage.height.toDouble(),
              );
              final dst = Rect.fromLTWH(
                bx,
                by + (brandH - iconSize) / 2.0,
                iconSize,
                iconSize,
              );
              canvas.drawImageRect(
                logoImage,
                src,
                dst,
                Paint()
                  ..filterQuality = FilterQuality.high
                  ..isAntiAlias = true,
              );
              brandTp.paint(
                canvas,
                Offset(bx + iconSize + iconGap, by + (brandH - brandTp.height) / 2.0),
              );
            } else {
              brandTp.paint(canvas, Offset(bx, by + (brandH - brandTp.height) / 2.0));
            }
          }

          void paintPill(double px, double py) {
            if (projTp == null) return;
            final rr = RRect.fromRectAndRadius(
              Rect.fromLTWH(px, py, pillW, pillH),
              Radius.circular(6.0 * s),
            );
            canvas.drawRRect(rr, Paint()..color = const Color(0xD90EA5E9));
            projTp.paint(canvas, Offset(px + pillPadX, py + pillPadY));
          }

          final double startX = isRightAligned ? (x + colW - blockW) : x;
          if (singleLine) {
            double curX = startX;
            if (projectFirst) {
              if (projTp != null) {
                paintPill(curX, y + (blockH - pillH) / 2.0);
                curX += pillW + gapBetween;
              }
              if (brandTp != null) {
                paintBrand(curX, y + (blockH - brandH) / 2.0);
              }
            } else {
              if (brandTp != null) {
                paintBrand(curX, y + (blockH - brandH) / 2.0);
                curX += brandW + gapBetween;
              }
              if (projTp != null) {
                paintPill(curX, y + (blockH - pillH) / 2.0);
              }
            }
          } else {
            double curY = y;
            if (projectFirst) {
              if (projTp != null) {
                final px = isRightAligned ? (x + colW - pillW) : x;
                paintPill(px, curY);
                curY += pillH + 4.0 * s;
              }
              if (brandTp != null) {
                final bx = isRightAligned ? (x + colW - brandW) : x;
                paintBrand(bx, curY);
              }
            } else {
              if (brandTp != null) {
                final bx = isRightAligned ? (x + colW - brandW) : x;
                paintBrand(bx, curY);
                curY += brandH + 4.0 * s;
              }
              if (projTp != null) {
                final px = isRightAligned ? (x + colW - pillW) : x;
                paintPill(px, curY);
              }
            }
          }
        },
      ));
    }

    // Build top badge row according to style
    if (styleIndex == 1) {
      // Minimal: brand only at top
      if (showBrand) {
        final iconSize = 15.0 * s;
        final iconGap = 5.0 * s;
        final brandTp = makePainter(
          TextSpan(
            text: cleanBrand,
            style: TextStyle(
              color: const Color(0xFF7DD3FC),
              fontSize: 11.0 * fs,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
              shadows: shadows,
            ),
          ),
          maxW: math.max(40.0, textColumnMaxW - (logoImage != null ? iconSize + iconGap : 0.0)),
        );
        final brandW = (logoImage != null ? iconSize + iconGap : 0.0) + brandTp.width;
        final brandH = logoImage != null ? math.max(iconSize, brandTp.height) : brandTp.height;
        colBlocks.add((
          height: brandH,
          width: brandW,
          paint: (Canvas canvas, double x, double y, double colW) {
            final bx = isRightAligned ? (x + colW - brandW) : x;
            if (logoImage != null) {
              canvas.drawImageRect(
                logoImage,
                Rect.fromLTWH(0, 0, logoImage.width.toDouble(), logoImage.height.toDouble()),
                Rect.fromLTWH(bx, y + (brandH - iconSize) / 2.0, iconSize, iconSize),
                Paint()
                  ..filterQuality = FilterQuality.high
                  ..isAntiAlias = true,
              );
              brandTp.paint(canvas, Offset(bx + iconSize + iconGap, y + (brandH - brandTp.height) / 2.0));
            } else {
              brandTp.paint(canvas, Offset(bx, y));
            }
          },
        ));
      }
    } else {
      addTopBadgeRow(projectFirst: styleIndex == 3);
    }

    // Time + Date / Accent bar block
    final timeStr = FulookWatermarkFormatter.formatTime(now, settings);
    if (settings.showDateTime) {
      if (styleIndex == 0 || styleIndex == 2 || styleIndex == 3) {
        final double clockSize = styleIndex == 0
            ? 38.0 * fs
            : (styleIndex == 3 ? 32.0 * fs : 26.0 * fs);
        final clockTp = makePainter(
          TextSpan(
            text: timeStr,
            style: TextStyle(
              color: Colors.white,
              fontSize: clockSize,
              fontWeight: styleIndex == 2 ? FontWeight.w600 : FontWeight.w300,
              fontFamily: styleIndex == 2 ? 'monospace' : null,
              height: 1.0,
              letterSpacing: styleIndex == 2 ? 0.0 : -0.8,
              fontFeatures: const [ui.FontFeature.tabularFigures()],
              shadows: shadows,
            ),
          ),
          maxW: double.infinity,
          align: TextAlign.left,
          maxLines: 1,
        );

        final barW = 2.5 * s;
        final barH = (styleIndex == 2 ? 24.0 : (styleIndex == 3 ? 26.0 : 30.0)) * fs;
        final gap = (styleIndex == 0 ? 10.0 : (styleIndex == 3 ? 9.0 : 8.0)) * s;

        TextPainter metaTp;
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
                  text: settings.showWeekday ? '$dashDate ($dayShort)\n' : '$dashDate\n',
                  style: TextStyle(
                    color: const Color(0xFFF8FAFC),
                    fontSize: 11.2 * fs,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                    shadows: shadows,
                  ),
                ),
                TextSpan(
                  text: gnssLine,
                  style: TextStyle(
                    color: const Color(0xFF7DD3FC),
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
                    color: const Color(0xFFF8FAFC),
                    fontSize: (styleIndex == 3 ? 12.0 : 12.5) * fs,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    shadows: shadows,
                  ),
                ),
                if (subLine.isNotEmpty)
                  TextSpan(
                    text: subLine,
                    style: TextStyle(
                      color: const Color(0xFFE2E8F0),
                      fontSize: (styleIndex == 3 ? 11.0 : 11.5) * fs,
                      fontWeight: FontWeight.w400,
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
        final double rowScale =
            rawRowW > textColumnMaxW ? (textColumnMaxW / rawRowW) : 1.0;
        final rowW = rawRowW * rowScale;
        final rowH = rawRowH * rowScale;
        final bool mirrorRow = isRightAligned && styleIndex == 0;

        colBlocks.add((
          height: rowH,
          width: rowW,
          paint: (Canvas canvas, double x, double y, double colW) {
            final startX = isRightAligned ? (x + colW - rowW) : x;
            canvas.save();
            canvas.translate(startX, y);
            if (rowScale < 1.0) {
              canvas.scale(rowScale);
            }
            if (mirrorRow) {
              metaTp.paint(canvas, Offset(0, (rawRowH - metaTp.height) / 2.0));
              final bx = metaTp.width + gap;
              final barRect = RRect.fromRectAndRadius(
                Rect.fromLTWH(bx, (rawRowH - barH) / 2.0, barW, barH),
                Radius.circular(2.0 * s),
              );
              canvas.drawRRect(barRect, Paint()..color = accentColor);
              clockTp.paint(
                canvas,
                Offset(bx + barW + gap, (rawRowH - clockTp.height) / 2.0),
              );
            } else {
              clockTp.paint(canvas, Offset(0, (rawRowH - clockTp.height) / 2.0));
              final bx = clockTp.width + gap;
              final barRect = RRect.fromRectAndRadius(
                Rect.fromLTWH(bx, (rawRowH - barH) / 2.0, barW, barH),
                Radius.circular(2.0 * s),
              );
              canvas.drawRRect(barRect, Paint()..color = accentColor);
              metaTp.paint(
                canvas,
                Offset(bx + barW + gap, (rawRowH - metaTp.height) / 2.0),
              );
            }
            canvas.restore();
          },
        ));
      } else {
        // Style 1 & Style 4: inline clock + short date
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
                  fontWeight: styleIndex == 1 ? FontWeight.w300 : FontWeight.w400,
                  height: 1.05,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                  shadows: shadows,
                ),
              ),
              TextSpan(
                text: dateMeta,
                style: TextStyle(
                  color: const Color(0xFFE2E8F0),
                  fontSize: (styleIndex == 1 ? 12.0 : 11.2) * fs,
                  fontWeight: FontWeight.w500,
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
          paint: (Canvas canvas, double x, double y, double colW) {
            final tx = isRightAligned ? (x + colW - tp.width) : x;
            tp.paint(canvas, Offset(tx, y));
          },
        ));
      }
    }

    // Telemetry lines
    final telemetryItems = FulookWatermarkFormatter.buildTelemetryItems(
      settings: settings,
      position: position,
      compassHeading: compassHeading,
      gnss: gnss,
      env: env,
    );

    void addTextBlock(
      String text,
      TextStyle style, {
      int? maxLines,
      String? ellipsis,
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
        paint: (Canvas canvas, double x, double y, double colW) {
          final tx = isRightAligned ? (x + colW - tp.width) : x;
          tp.paint(canvas, Offset(tx, y));
        },
      ));
    }

    if (styleIndex == 2) {
      // Telemetry style places telemetry strip before address
      if (telemetryItems.isNotEmpty) {
        addTextBlock(
          telemetryItems.join(' | '),
          TextStyle(
            color: const Color(0xFFF1F5F9),
            fontSize: 10.8 * fs,
            fontFamily: 'monospace',
            fontWeight: FontWeight.w500,
            height: 1.32,
            shadows: shadows,
          ),
          maxLines: 3,
          ellipsis: '…',
        );
      }
      if (showAddress) {
        addTextBlock(
          cleanAddress,
          TextStyle(
            color: Colors.white,
            fontSize: 11.8 * fs,
            fontWeight: FontWeight.w600,
            height: 1.3,
            shadows: shadows,
          ),
          maxLines: 3,
          ellipsis: '…',
        );
      }
    } else {
      if (showAddress) {
        addTextBlock(
          cleanAddress,
          TextStyle(
            color: Colors.white,
            fontSize: (styleIndex == 0 ? 12.5 : (styleIndex == 4 ? 11.6 : 12.0)) * fs,
            fontWeight: FontWeight.w600,
            height: 1.3,
            shadows: shadows,
          ),
          maxLines: 3,
          ellipsis: '…',
        );
      }
      if (telemetryItems.isNotEmpty) {
        addTextBlock(
          telemetryItems.join(' • '),
          TextStyle(
            color: const Color(0xFFE2E8F0),
            fontSize: (styleIndex == 0 ? 11.2 : 10.8) * fs,
            fontWeight: FontWeight.w500,
            height: 1.3,
            shadows: shadows,
          ),
          maxLines: 3,
          ellipsis: '…',
        );
      }
    }

    // Minimal style compact project/inspector line
    if (styleIndex == 1 && (showProject || showInspector)) {
      addTextBlock(
        [
          if (showProject) cleanProject,
          if (showInspector) cleanInspector,
        ].join(' · '),
        TextStyle(
          color: const Color(0xFFBAE6FD),
          fontSize: 10.5 * fs,
          fontWeight: FontWeight.w500,
          shadows: shadows,
        ),
        maxLines: 1,
        ellipsis: '…',
      );
    } else if (styleIndex != 3 && showInspector) {
      addTextBlock(
        styleIndex == 2 ? 'NV: $cleanInspector' : 'Người chụp: $cleanInspector',
        TextStyle(
          color: const Color(0xFFBAE6FD),
          fontSize: 10.8 * fs,
          fontFamily: styleIndex == 2 ? 'monospace' : null,
          fontWeight: FontWeight.w500,
          shadows: shadows,
        ),
        maxLines: 1,
        ellipsis: '…',
      );
    } else if (styleIndex == 3 && !settings.showDateTime && showInspector) {
      addTextBlock(
        'Kiểm định: $cleanInspector',
        TextStyle(
          color: const Color(0xFFBAE6FD),
          fontSize: 11.0 * fs,
          fontWeight: FontWeight.w600,
          shadows: shadows,
        ),
        maxLines: 1,
        ellipsis: '…',
      );
    }

    if (showNote) {
      addTextBlock(
        styleIndex == 2 ? 'NOTE: $cleanNote' : '“$cleanNote”',
        TextStyle(
          color: const Color(0xFF7DD3FC),
          fontSize: 11.2 * fs,
          fontStyle: FontStyle.italic,
          fontWeight: FontWeight.w500,
          height: 1.3,
          shadows: shadows,
        ),
        maxLines: 2,
        ellipsis: '…',
      );
    }

    if (showHashRow) {
      final hashTp = makePainter(
        TextSpan(
          children: [
            TextSpan(
              text: '✓ ',
              style: TextStyle(
                color: const Color(0xFF34D399),
                fontSize: 10.6 * fs,
                fontWeight: FontWeight.w700,
                shadows: shadows,
              ),
            ),
            TextSpan(
              text: cleanHash,
              style: TextStyle(
                color: const Color(0xFF6EE7B7),
                fontSize: 10.2 * fs,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace',
                letterSpacing: 0.2,
                shadows: shadows,
              ),
            ),
          ],
        ),
        maxW: textColumnMaxW,
        maxLines: 1,
        ellipsis: '…',
      );
      colBlocks.add((
        height: hashTp.height,
        width: hashTp.width,
        paint: (Canvas canvas, double x, double y, double colW) {
          final tx = isRightAligned ? (x + colW - hashTp.width) : x;
          hashTp.paint(canvas, Offset(tx, y));
        },
      ));
    }

    if (colBlocks.isEmpty) {
      return const _PreparedWatermark.empty();
    }

    final blockGap = 3.2 * s;
    double colW = 0;
    double colH = 0;
    for (int i = 0; i < colBlocks.length; i++) {
      colW = math.max(colW, colBlocks[i].width);
      colH += colBlocks[i].height;
      if (i < colBlocks.length - 1) colH += blockGap;
    }

    double contentW = colW;
    double contentH = colH;

    if (styleIndex == 4) {
      contentW = miniMapSize + miniMapGap + colW;
      contentH = math.max(miniMapSize, colH);

      drawOps.add((Canvas canvas, Offset origin) {
        final double mapX =
            isRightAligned ? (origin.dx + colW + miniMapGap) : origin.dx;
        final double mapY = origin.dy + (contentH - miniMapSize) / 2.0;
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

        final double textStartX =
            isRightAligned ? origin.dx : (origin.dx + miniMapSize + miniMapGap);
        double curY = origin.dy + (contentH - colH) / 2.0;
        for (final b in colBlocks) {
          b.paint(canvas, textStartX, curY, colW);
          curY += b.height + blockGap;
        }
      });
    } else {
      drawOps.add((Canvas canvas, Offset origin) {
        double curY = origin.dy;
        for (final b in colBlocks) {
          b.paint(canvas, origin.dx, curY, colW);
          curY += b.height + blockGap;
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
      cardRadius: 14.0 * s,
      bgOpacity: bgOpacity,
      totalWidth: contentW + padX * 2,
      totalHeight: contentH + padY * 2,
      shadowPad: shadowBlurMax + 6.0,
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
    GnssSnapshot? gnss,
    EnvironmentData? env,
    String? shortHash,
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
      final double maxTextWidth = (outW * 0.80)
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
        gnss: gnss,
        env: env,
        shortHash: shortHash,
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
    GnssSnapshot? gnss,
    EnvironmentData? env,
    String? shortHash,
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
          (refWidth * 0.80).clamp(200.0, refWidth - 32.0).toDouble();

      prepared = await _prepareWatermark(
        settings: settings,
        scale: scale,
        maxTextWidth: maxTextWidth,
        position: position,
        address: address,
        compassHeading: compassHeading,
        timestamp: timestamp,
        gnss: gnss,
        env: env,
        shortHash: shortHash,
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
