import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import '../models/settings_model.dart';
import '../services/location_service.dart';

/// Shared date/telemetry formatting helpers used by both [FulookWatermarkWidget]
/// and [WatermarkService] for 1:1 preview-to-export parity.
class FulookWatermarkFormatter {
  static const double referenceShortEdge = 390.0;
  static const double marginFraction = 0.036;
  static const double maxWidthFraction = 0.88;

  static const List<String> _shortDays = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];
  static const List<String> _fullDays = [
    'Thứ Hai',
    'Thứ Ba',
    'Thứ Tư',
    'Thứ Năm',
    'Thứ Sáu',
    'Thứ Bảy',
    'Chủ Nhật',
  ];

  static String weekdayVi(DateTime dt, {bool short = false}) {
    final idx = (dt.weekday - 1).clamp(0, 6);
    return short ? _shortDays[idx] : _fullDays[idx];
  }

  static String formatTime(DateTime dt, SettingsModel settings) {
    if (settings.use24HourFormat) {
      return DateFormat(settings.showSeconds ? 'HH:mm:ss' : 'HH:mm').format(dt);
    }
    return DateFormat(settings.showSeconds ? 'hh:mm:ss a' : 'hh:mm a').format(dt);
  }

  static String formatEditorialDate(DateTime dt) {
    final dd = dt.day.toString().padLeft(2, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    return '$dd Tháng $mm, ${dt.year}';
  }

  static String formatShortDate(DateTime dt, {String sep = '/'}) {
    final dd = dt.day.toString().padLeft(2, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    return '$dd$sep$mm$sep${dt.year}';
  }

  static bool _isValidPosition(Position? position) {
    if (position == null) return false;
    return position.latitude.isFinite &&
        position.longitude.isFinite &&
        (position.latitude != 0.0 || position.longitude != 0.0);
  }

  /// Resolves the automatic GPS address line when [SettingsModel.showAddress] is active:
  /// automatic GPS address -> offline place/region lookup -> live searching state.
  /// Manual [SettingsModel.customAddress] is strictly ignored for anti-tamper integrity.
  static ({String text, bool isPending}) resolveDisplayAddress({
    required SettingsModel settings,
    required Position? position,
    required String? address,
    bool includePendingPlaceholder = false,
  }) {
    if (!settings.showAddress) {
      return (text: '', isPending: false);
    }
    final cleanAddress = (address ?? '').trim();
    if (cleanAddress.isNotEmpty) {
      return (text: cleanAddress, isPending: false);
    }
    if (_isValidPosition(position)) {
      final placeLabel = LocationService.lookupOfflineAddressLabel(
        position!.latitude,
        position.longitude,
      );
      if (placeLabel != null && placeLabel.isNotEmpty) {
        return (text: placeLabel, isPending: false);
      }
    }
    if (includePendingPlaceholder) {
      return (text: 'Đang định vị GPS...', isPending: true);
    }
    return (text: '', isPending: false);
  }

  static List<String> buildTelemetryItems({
    required SettingsModel settings,
    Position? position,
    double? compassHeading,
    GnssSnapshot? gnss,
    EnvironmentData? env,
    int? photoNumber,
    AltitudeReading? altitudeReading,
    bool isCapture = false,
  }) {
    final items = <String>[];

    if (settings.showCounter) {
      final number = (photoNumber ?? settings.photoCounter).clamp(1, 999999);
      items.add('#${number.toString().padLeft(3, '0')}');
    }

    if (settings.showCoordinates &&
        position != null &&
        position.latitude.isFinite &&
        position.longitude.isFinite) {
      items.add(
        LocationService.formatCoordinatesWithFormat(
          position,
          settings.coordinateFormat,
        ),
      );
    }

    if (settings.showAltitude) {
      final altReading = altitudeReading ??
          (identical(position, LocationService.instance.currentPosition)
              ? LocationService.instance.currentAltitudeReading
              : LocationService.evaluateAltitude(position));
      if (altReading.isValid &&
          altReading.meters != null &&
          altReading.meters!.isFinite) {
        final datumTag = altReading.datum == AltitudeDatum.msl ? ' MSL' : '';
        items.add('Cao độ: ${altReading.meters!.round()}m$datumTag');
      }
    }

    if (settings.showAccuracy &&
        position != null &&
        position.accuracy.isFinite &&
        position.accuracy > 0) {
      items.add('Sai số: ${LocationService.formatAccuracy(position.accuracy)}');
    }

    if (settings.showHeading) {
      final double? resolvedHeading = (compassHeading != null &&
              compassHeading.isFinite &&
              compassHeading >= 0)
          ? compassHeading
          : LocationService.instance.effectiveHeading(position);
      if (resolvedHeading != null) {
        final headingStr = LocationService.formatHeading(resolvedHeading);
        if (headingStr.isNotEmpty) {
          items.add('Hướng: $headingStr');
        }
      }
    }

    if (settings.showSensorData) {
      if (env != null && env.hasData) {
        final formattedEnv = env.formatted;
        if (formattedEnv.isNotEmpty) {
          items.add(formattedEnv);
        }
      }
      if (gnss != null && gnss.totalCount > 0) {
        items.add('GNSS: ${gnss.usedCount}/${gnss.totalCount}');
      }
    }

    if (settings.showAnchorDistance) {
      final anchorDist = LocationService.instance.distanceFromAnchor(position);
      if (anchorDist != null) {
        items.add(anchorDist.formatted);
      }
    }

    return items;
  }

  static String formatEnvironmentSummary(EnvironmentData env) {
    if (!env.hasData) return '';
    final parts = <String>[];
    if (env.hasTemperature) {
      final src = switch (env.temperatureSource) {
        EnvironmentSource.weatherApi => ' (thời tiết)',
        EnvironmentSource.hardwareSensor => ' (cảm biến)',
        EnvironmentSource.none => '',
      };
      parts.add('${env.formattedTemperature}$src');
    }
    if (env.hasPressure) {
      final src = switch (env.pressureSource) {
        EnvironmentSource.weatherApi => ' (thời tiết)',
        EnvironmentSource.hardwareSensor => ' (áp kế)',
        EnvironmentSource.none => '',
      };
      parts.add('${env.formattedPressure}$src');
    }
    return parts.join(' • ');
  }

  static String formatAltitudeSummary(AltitudeReading reading) {
    if (!reading.isValid) {
      return reading.unavailableReason ??
          'Chưa có cao độ GPS chuẩn (ra nơi thoáng để khóa vệ tinh)';
    }
    final datumLabel = switch (reading.datum) {
      AltitudeDatum.msl => 'MSL',
      AltitudeDatum.wgs84 => 'WGS-84',
      AltitudeDatum.unavailable => '',
    };
    final accLabel =
        (reading.accuracyMeters != null && reading.accuracyMeters! > 0)
            ? ' • ±${reading.accuracyMeters!.round()}m'
            : '';
    return '$datumLabel: ${reading.formatted}$accLabel';
  }

  static List<Shadow> shadowsFor(WatermarkShadowStyle style, double scale) {
    final s = scale.clamp(0.35, 24.0);
    if (style == WatermarkShadowStyle.crisp) {
      return [
        Shadow(
          color: const Color(0x6B000000),
          offset: Offset(0, 1.5 * s),
          blurRadius: 6.0 * s,
        ),
      ];
    }

    return [
      Shadow(
        color: const Color(0x4D000000),
        offset: Offset(0, 1.5 * s),
        blurRadius: 9.0 * s,
      ),
    ];
  }
}

/// 5-style live Flutter watermark widget matching [WatermarkService] Skia output 1:1.
class FulookWatermarkWidget extends StatelessWidget {
  static String _cachedRawLogoB64 = '';
  static String _cachedCustomLogoB64 = '';
  static Uint8List? _cachedCustomLogoBytes;
  static final ui.ImageFilter _stampBlurFilter =
      ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10);

  static Uint8List? _decodeCustomLogo(String rawB64) {
    if (identical(rawB64, _cachedRawLogoB64)) return _cachedCustomLogoBytes;
    final trimmed = rawB64.trim();
    if (trimmed.isEmpty) {
      _cachedRawLogoB64 = rawB64;
      _cachedCustomLogoB64 = '';
      _cachedCustomLogoBytes = null;
      return null;
    }
    if (trimmed == _cachedCustomLogoB64) {
      _cachedRawLogoB64 = rawB64;
      return _cachedCustomLogoBytes;
    }
    try {
      final decoded = base64Decode(trimmed);
      _cachedRawLogoB64 = rawB64;
      _cachedCustomLogoB64 = trimmed;
      _cachedCustomLogoBytes = decoded.isEmpty ? null : decoded;
      return _cachedCustomLogoBytes;
    } catch (_) {
      _cachedRawLogoB64 = rawB64;
      _cachedCustomLogoB64 = trimmed;
      _cachedCustomLogoBytes = null;
      return null;
    }
  }
  final SettingsModel settings;
  final DateTime timestamp;
  final Position? position;
  final String? address;
  final double? compassHeading;
  final GnssSnapshot? gnss;
  final EnvironmentData? env;
  final String? shortHash;
  final int? photoNumber;
  final double previewScale;
  final bool rightAligned;
  final double maxWidth;

  const FulookWatermarkWidget({
    super.key,
    required this.settings,
    required this.timestamp,
    this.position,
    this.address,
    this.compassHeading,
    this.gnss,
    this.env,
    this.shortHash,
    this.photoNumber,
    this.previewScale = 1.0,
    this.rightAligned = false,
    this.maxWidth = 340,
  });

  @override
  Widget build(BuildContext context) {
    if (!settings.showWatermark) {
      return const SizedBox.shrink();
    }

    final rawFontScale = settings.fontScalePercent;
    final clusterScale =
        (rawFontScale.isFinite ? rawFontScale : 100.0).clamp(60.0, 180.0) /
            100.0;
    final safePreviewScale =
        (previewScale.isFinite ? previewScale : 1.0).clamp(0.35, 24.0);
    final s = safePreviewScale * clusterScale;
    final fs = s;
    final styleIndex = settings.watermarkStyle.clamp(0, 4);
    final accentColor = Color(settings.accentBarColorValue);
    final shadows = FulookWatermarkFormatter.shadowsFor(settings.shadowStyle, s);
    final textAlign = rightAligned ? TextAlign.right : TextAlign.left;
    final crossAlign =
        rightAligned ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final rawBgOpacity = settings.stampBgOpacity;
    final bgOpacity =
        (rawBgOpacity.isFinite ? rawBgOpacity : 0.0).clamp(0.0, 0.65);
    final padX = bgOpacity > 0.005 ? 12.0 * s : 0.0;
    final innerMaxW = math.max(40.0, maxWidth - padX * 2);
    final miniMapSize = styleIndex == 4
        ? math.min(64.0 * s, math.max(24.0, innerMaxW * 0.38))
        : 0.0;
    final miniMapGap = styleIndex == 4 ? 10.0 * s : 0.0;
    final textColumnMaxW = styleIndex == 4
        ? math.max(40.0, innerMaxW - miniMapSize - miniMapGap)
        : innerMaxW;

    final timeStr = FulookWatermarkFormatter.formatTime(timestamp, settings);
    final telemetryItems = FulookWatermarkFormatter.buildTelemetryItems(
      settings: settings,
      position: position,
      compassHeading: compassHeading,
      gnss: gnss,
      env: env,
      photoNumber: photoNumber,
    );
    final cleanBrand = settings.appName.trim().toUpperCase();
    final resolvedAddress = FulookWatermarkFormatter.resolveDisplayAddress(
      settings: settings,
      position: position,
      address: address,
      includePendingPlaceholder: true,
    );
    final cleanAddress = resolvedAddress.text;
    final cleanProject = settings.projectName.trim();
    final cleanInspector = settings.inspectorName.trim();
    final cleanNote = settings.customNote.trim();
    final cleanHash = shortHash?.trim() ?? '';

    final hasCustomLogo = settings.customLogoBase64.trim().isNotEmpty;
    final showBrand =
        settings.showAppName && (cleanBrand.isNotEmpty || hasCustomLogo);
    final showProject = settings.showProject && cleanProject.isNotEmpty;
    final showInspector = settings.showInspector && cleanInspector.isNotEmpty;
    final showAddress = settings.showAddress && cleanAddress.isNotEmpty;
    final showNote = settings.showCustomNote && cleanNote.isNotEmpty;
    final showHashRow = settings.showHash && cleanHash.isNotEmpty;

    final hasVisibleContent = showBrand ||
        showProject ||
        showInspector ||
        settings.showDateTime ||
        telemetryItems.isNotEmpty ||
        showAddress ||
        showNote ||
        showHashRow;

    if (!hasVisibleContent) {
      return const SizedBox.shrink();
    }

    final infoColumn = _buildInfoColumn(
      styleIndex: styleIndex,
      s: s,
      fs: fs,
      maxBadgeWidth: textColumnMaxW,
      accentColor: accentColor,
      shadows: shadows,
      textAlign: textAlign,
      crossAlign: crossAlign,
      timeStr: timeStr,
      telemetryItems: telemetryItems,
      cleanBrand: cleanBrand,
      cleanAddress: cleanAddress,
      isPendingAddress: resolvedAddress.isPending,
      cleanProject: cleanProject,
      cleanInspector: cleanInspector,
      cleanNote: cleanNote,
      cleanHash: cleanHash,
      showBrand: showBrand,
      showProject: showProject,
      showInspector: showInspector,
      showAddress: showAddress,
      showNote: showNote,
      showHashRow: showHashRow,
    );

    final Widget content = styleIndex == 4
        ? _wrapMiniMap(
            s: s,
            mapSize: miniMapSize,
            accentColor: accentColor,
            infoColumn: infoColumn,
          )
        : infoColumn;

    final Widget card = bgOpacity <= 0.005
        ? ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: content,
          )
        : ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12.0 * s),
              child: BackdropFilter(
                filter: _stampBlurFilter,
                child: Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: 12.0 * s,
                    vertical: 10.0 * s,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A).withValues(alpha: bgOpacity),
                    borderRadius: BorderRadius.circular(12.0 * s),
                  ),
                  child: content,
                ),
              ),
            ),
          );

    // Lock text scaling to 1.0 so live stamp layout matches WatermarkService's
    // Skia TextPainter (TextScaler.noScaling) 1:1 across all OS font sizes.
    return RepaintBoundary(
      child: MediaQuery.withNoTextScaling(
        child: card,
      ),
    );
  }

  Widget _wrapMiniMap({
    required double s,
    required double mapSize,
    required Color accentColor,
    required Widget infoColumn,
  }) {
    final miniMap = Container(
      width: mapSize,
      height: mapSize,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12 * s),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.72),
          width: 1.2 * s,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 6 * s,
            offset: Offset(0, 2 * s),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(11 * s),
        child: CustomPaint(
          size: Size(mapSize, mapSize),
          painter: _MiniVectorMapPainter(
            latitude: position?.latitude ?? 21.0361,
            longitude: position?.longitude ?? 105.7908,
            accentColor: accentColor,
          ),
        ),
      ),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: rightAligned
          ? [
              Flexible(child: infoColumn),
              SizedBox(width: 10 * s),
              miniMap,
            ]
          : [
              miniMap,
              SizedBox(width: 10 * s),
              Flexible(child: infoColumn),
            ],
    );
  }

  Widget _buildInfoColumn({
    required int styleIndex,
    required double s,
    required double fs,
    required double maxBadgeWidth,
    required Color accentColor,
    required List<Shadow> shadows,
    required TextAlign textAlign,
    required CrossAxisAlignment crossAlign,
    required String timeStr,
    required List<String> telemetryItems,
    required String cleanBrand,
    required String cleanAddress,
    bool isPendingAddress = false,
    required String cleanProject,
    required String cleanInspector,
    required String cleanNote,
    required String cleanHash,
    required bool showBrand,
    required bool showProject,
    required bool showInspector,
    required bool showAddress,
    required bool showNote,
    required bool showHashRow,
  }) {
    final isTelemetryStyle = styleIndex == 2;

    final addressWidget = showAddress
        ? Padding(
            padding: EdgeInsets.only(bottom: 2.5 * s),
            child: Text(
              cleanAddress,
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isPendingAddress
                    ? Colors.white.withValues(alpha: 0.78)
                    : Colors.white,
                fontSize: (styleIndex == 0
                        ? 13.0
                        : (styleIndex == 4 ? 12.0 : (isTelemetryStyle ? 12.2 : 12.5))) *
                    fs,
                fontWeight: isPendingAddress ? FontWeight.w600 : FontWeight.w700,
                height: 1.3,
                shadows: shadows,
              ),
            ),
          )
        : null;

    final telemetryWidget = telemetryItems.isNotEmpty
        ? Padding(
            padding: EdgeInsets.only(bottom: 2.5 * s),
            child: Text(
              telemetryItems.join(isTelemetryStyle ? ' | ' : ' • '),
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isTelemetryStyle
                    ? Colors.white
                    : const Color(0xFFF8FAFC),
                fontSize: (styleIndex == 0 ? 11.2 : 10.8) * fs,
                fontFamily: isTelemetryStyle ? 'monospace' : null,
                fontWeight: FontWeight.w600,
                height: 1.28,
                shadows: shadows,
              ),
            ),
          )
        : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: crossAlign,
      children: [
        if (showBrand)
          Padding(
            padding: EdgeInsets.only(bottom: 4.0 * s),
            child: _buildBrandBadge(
              cleanBrand,
              s,
              fs,
              maxBadgeWidth,
              shadows,
            ),
          ),
        if (settings.showDateTime)
          Padding(
            padding: EdgeInsets.only(bottom: 4.0 * s),
            child: _buildDateTimeBlock(
              styleIndex: styleIndex,
              s: s,
              fs: fs,
              accentColor: accentColor,
              shadows: shadows,
              textAlign: textAlign,
              crossAlign: crossAlign,
              timeStr: timeStr,
              cleanInspector: cleanInspector,
              showInspector: showInspector,
            ),
          ),
        if (isTelemetryStyle) ...[
          ?telemetryWidget,
          ?addressWidget,
        ] else ...[
          ?addressWidget,
          ?telemetryWidget,
        ],
        ..._buildInspectorAndProjectLines(
          styleIndex: styleIndex,
          s: s,
          fs: fs,
          shadows: shadows,
          textAlign: textAlign,
          cleanInspector: cleanInspector,
          cleanProject: cleanProject,
          showInspector: showInspector,
          showProject: showProject,
        ),
        if (showNote)
          Padding(
            padding: EdgeInsets.only(bottom: 2.5 * s),
            child: Text(
              isTelemetryStyle ? 'NOTE: $cleanNote' : '“$cleanNote”',
              textAlign: textAlign,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFFF8FAFC),
                fontSize: 11.2 * fs,
                fontStyle: FontStyle.italic,
                fontWeight: FontWeight.w600,
                height: 1.28,
                shadows: shadows,
              ),
            ),
          ),
        if (showHashRow)
          Text(
            cleanHash,
            textAlign: textAlign,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: const Color(0xFFF8FAFC),
              fontSize: 9.8 * fs,
              fontWeight: FontWeight.w600,
              fontFamily: 'monospace',
              letterSpacing: 0.2 * fs,
              shadows: shadows,
            ),
          ),
      ],
    );
  }

  List<Widget> _buildInspectorAndProjectLines({
    required int styleIndex,
    required double s,
    required double fs,
    required List<Shadow> shadows,
    required TextAlign textAlign,
    required String cleanInspector,
    required String cleanProject,
    required bool showInspector,
    required bool showProject,
  }) {
    final isTelemetryStyle = styleIndex == 2;
    final double fontSize =
        (styleIndex == 1 ? 10.5 : (styleIndex == 3 ? 11.0 : 10.8)) * fs;
    final String? fontFamily = isTelemetryStyle ? 'monospace' : null;

    Widget buildLine(String text, {required double bottomGap}) {
      return Padding(
        padding: EdgeInsets.only(bottom: bottomGap),
        child: Text(
          text,
          textAlign: textAlign,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: const Color(0xFFF8FAFC),
            fontSize: fontSize,
            fontFamily: fontFamily,
            fontWeight: FontWeight.w600,
            shadows: shadows,
          ),
        ),
      );
    }

    final String? inspectorLabel;
    if (!showInspector) {
      inspectorLabel = null;
    } else if (styleIndex == 1) {
      inspectorLabel = cleanInspector;
    } else if (styleIndex == 3) {
      inspectorLabel = settings.showDateTime ? null : 'Kiểm định: $cleanInspector';
    } else if (isTelemetryStyle) {
      inspectorLabel = 'NV: $cleanInspector';
    } else {
      inspectorLabel = 'Người chụp: $cleanInspector';
    }

    final String? projectLabel = !showProject
        ? null
        : (styleIndex == 1 ? cleanProject : 'Dự án: $cleanProject');

    return [
      if (inspectorLabel != null)
        buildLine(
          inspectorLabel,
          bottomGap: (styleIndex == 1 && showProject ? 2.0 : 2.5) * s,
        ),
      if (projectLabel != null) buildLine(projectLabel, bottomGap: 2.5 * s),
    ];
  }

  Widget _buildBrandBadge(
    String name,
    double s,
    double fs,
    double maxBadgeWidth,
    List<Shadow> shadows,
  ) {
    final rawLogoPercent = settings.logoSizePercent;
    final logoScale =
        (rawLogoPercent.isFinite ? rawLogoPercent : 100.0).clamp(40.0, 300.0) /
            100.0;
    final rawLogoSide = 18.0 * s * logoScale;
    final maxLogoSide = name.isEmpty
        ? maxBadgeWidth
        : math.max(12.0 * s, maxBadgeWidth - 6.0 * s - 24.0 * fs);
    final logoSide = math.min(rawLogoSide, maxLogoSide);
    final customBytes = _decodeCustomLogo(settings.customLogoBase64);
    final Widget logoWidget = ClipRRect(
      borderRadius: BorderRadius.circular(4 * s),
      child: customBytes != null
          ? Image.memory(
              customBytes,
              width: logoSide,
              height: logoSide,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => Image.asset(
                'assets/images/fulook_icon.png',
                width: logoSide,
                height: logoSide,
                fit: BoxFit.contain,
              ),
            )
          : Image.asset(
              'assets/images/fulook_icon.png',
              width: logoSide,
              height: logoSide,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => Icon(
                Icons.location_on_outlined,
                size: logoSide * 0.9,
                color: Colors.white,
              ),
            ),
    );

    if (name.isEmpty) {
      return logoWidget;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        logoWidget,
        SizedBox(width: 6 * s),
        Flexible(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white,
              fontSize: 11 * fs,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.0 * fs,
              height: 1.1,
              shadows: shadows,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDateTimeBlock({
    required int styleIndex,
    required double s,
    required double fs,
    required Color accentColor,
    required List<Shadow> shadows,
    required TextAlign textAlign,
    required CrossAxisAlignment crossAlign,
    required String timeStr,
    required String cleanInspector,
    required bool showInspector,
  }) {
    if (styleIndex == 1 || styleIndex == 4) {
      final shortDate = FulookWatermarkFormatter.formatShortDate(timestamp);
      final dayShort = FulookWatermarkFormatter.weekdayVi(timestamp, short: true);
      final dateMeta = settings.showWeekday ? '$shortDate · $dayShort' : shortDate;
      return Wrap(
        spacing: 7 * s,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: rightAligned ? WrapAlignment.end : WrapAlignment.start,
        children: [
          Text(
            timeStr,
            style: TextStyle(
              color: Colors.white,
              fontSize: (styleIndex == 1 ? 30 : 26) * fs,
              fontWeight: FontWeight.w700,
              height: 1.05,
              fontFeatures: const [ui.FontFeature.tabularFigures()],
              shadows: shadows,
            ),
          ),
          Text(
            dateMeta,
            style: TextStyle(
              color: Colors.white,
              fontSize: (styleIndex == 1 ? 12.0 : 11.2) * fs,
              fontWeight: FontWeight.w700,
              shadows: shadows,
            ),
          ),
        ],
      );
    }

    final clockWidget = Text(
      timeStr,
      style: TextStyle(
        color: Colors.white,
        fontSize: (styleIndex == 0 ? 38 : (styleIndex == 3 ? 32 : 26)) * fs,
        fontWeight: FontWeight.w700,
        fontFamily: styleIndex == 2 ? 'monospace' : null,
        height: 1.0,
        letterSpacing: styleIndex == 2 ? 0.0 : -0.8 * fs,
        fontFeatures: const [ui.FontFeature.tabularFigures()],
        shadows: shadows,
      ),
    );

    final barH = (styleIndex == 2 ? 24 : (styleIndex == 3 ? 26 : 30)) * fs;
    final gap = (styleIndex == 0 ? 10 : (styleIndex == 3 ? 9 : 8)) * s;
    final barWidget = Container(
      width: 3.0 * s,
      height: barH,
      decoration: BoxDecoration(
        color: accentColor,
        borderRadius: BorderRadius.circular(2 * s),
      ),
    );

    final Widget metaColumn;
    if (styleIndex == 2) {
      final dashDate =
          FulookWatermarkFormatter.formatShortDate(timestamp, sep: '-');
      final dayShort = FulookWatermarkFormatter.weekdayVi(timestamp, short: true);
      final accText = (position != null &&
              position!.accuracy.isFinite &&
              position!.accuracy > 0)
          ? LocationService.formatAccuracy(position!.accuracy)
          : '';
      final gnssLine = [
        if (gnss != null && gnss!.totalCount > 0)
          'GNSS ${gnss!.usedCount}/${gnss!.totalCount}'
        else
          'GNSS FIX',
        if (accText.isNotEmpty) accText,
      ].join(' ');
      metaColumn = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: crossAlign,
        children: [
          Text(
            settings.showWeekday ? '$dashDate ($dayShort)' : dashDate,
            textAlign: textAlign,
            style: TextStyle(
              color: const Color(0xFFF8FAFC),
              fontSize: 11.2 * fs,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
              shadows: shadows,
            ),
          ),
          Text(
            gnssLine,
            textAlign: textAlign,
            style: TextStyle(
              color: const Color(0xFFF8FAFC),
              fontSize: 10.5 * fs,
              fontWeight: FontWeight.w600,
              fontFamily: 'monospace',
              shadows: shadows,
            ),
          ),
        ],
      );
    } else {
      final dateStr = FulookWatermarkFormatter.formatEditorialDate(timestamp);
      final weekdayStr = FulookWatermarkFormatter.weekdayVi(timestamp);
      final subLine = styleIndex == 3
          ? [
              if (settings.showWeekday) weekdayStr,
              if (showInspector) cleanInspector,
            ].join(' · ')
          : (settings.showWeekday ? weekdayStr : '');
      metaColumn = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: crossAlign,
        children: [
          Text(
            dateStr,
            textAlign: textAlign,
            style: TextStyle(
              color: Colors.white,
              fontSize: (styleIndex == 3 ? 12.0 : 12.5) * fs,
              fontWeight: FontWeight.w700,
              height: 1.2,
              shadows: shadows,
            ),
          ),
          if (subLine.isNotEmpty)
            Text(
              subLine,
              textAlign: textAlign,
              style: TextStyle(
                color: const Color(0xFFF8FAFC),
                fontSize: (styleIndex == 3 ? 11.0 : 11.5) * fs,
                fontWeight: FontWeight.w600,
                height: 1.2,
                shadows: shadows,
              ),
            ),
        ],
      );
    }

    final mirror = rightAligned && styleIndex == 0;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: rightAligned ? Alignment.centerRight : Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: mirror
            ? [
                metaColumn,
                SizedBox(width: gap),
                barWidget,
                SizedBox(width: gap),
                clockWidget,
              ]
            : [
                clockWidget,
                SizedBox(width: gap),
                barWidget,
                SizedBox(width: gap),
                metaColumn,
              ],
      ),
    );
  }
}

class _MiniVectorMapPainter extends CustomPainter {
  final double latitude;
  final double longitude;
  final Color accentColor;

  const _MiniVectorMapPainter({
    required this.latitude,
    required this.longitude,
    required this.accentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    paintOfflineMiniVectorMap(
      canvas: canvas,
      rect: Offset.zero & size,
      latitude: latitude,
      longitude: longitude,
      accentColor: accentColor,
    );
  }

  @override
  bool shouldRepaint(covariant _MiniVectorMapPainter oldDelegate) =>
      oldDelegate.latitude != latitude ||
      oldDelegate.longitude != longitude ||
      oldDelegate.accentColor != accentColor;
}

/// Pure-Canvas offline mini-map renderer shared between [FulookWatermarkWidget]
/// (Style 4) and [WatermarkService].
void paintOfflineMiniVectorMap({
  required Canvas canvas,
  required Rect rect,
  required double latitude,
  required double longitude,
  required Color accentColor,
}) {
  final w = rect.width;
  final h = rect.height;

  canvas.save();
  canvas.translate(rect.left, rect.top);

  canvas.drawRect(
    Rect.fromLTWH(0, 0, w, h),
    Paint()..color = const Color(0xFFF4F4F5),
  );

  final safeLat = latitude.isFinite ? latitude : 21.0361;
  final safeLng = longitude.isFinite ? longitude : 105.7908;
  final phaseX = ((safeLng * 1000.0) % 1.0) - 0.5;
  final phaseY = ((safeLat * 1000.0) % 1.0) - 0.5;

  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.58, h * 0.10, w * 0.32, h * 0.28),
      Radius.circular(w * 0.06),
    ),
    Paint()..color = const Color(0xFFD1FAE5),
  );

  final riverPath = Path()
    ..moveTo(-w * 0.05, h * (0.76 + phaseY * 0.08))
    ..quadraticBezierTo(w * 0.45, h * 0.56, w * 1.05, h * (0.82 - phaseY * 0.08));
  canvas.drawPath(
    riverPath,
    Paint()
      ..color = const Color(0xFFE2E8F0)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(3.0, w * 0.09)
      ..strokeCap = StrokeCap.round,
  );

  final gridPaint = Paint()
    ..color = const Color(0x1F0F172A)
    ..strokeWidth = math.max(0.6, w * 0.012);
  for (final frac in [0.25, 0.5, 0.75]) {
    canvas.drawLine(Offset(w * frac, 0), Offset(w * frac, h), gridPaint);
    canvas.drawLine(Offset(0, h * frac), Offset(w, h * frac), gridPaint);
  }

  final roadCasing = Paint()
    ..color = const Color(0xFFCBD5E1)
    ..style = PaintingStyle.stroke
    ..strokeWidth = math.max(2.6, w * 0.08)
    ..strokeCap = StrokeCap.round;
  final roadFill = Paint()
    ..color = Colors.white
    ..style = PaintingStyle.stroke
    ..strokeWidth = math.max(1.8, w * 0.055)
    ..strokeCap = StrokeCap.round;

  final road1 = Path()
    ..moveTo(0, h * (0.36 + phaseY * 0.1))
    ..lineTo(w * 0.55, h * 0.48)
    ..lineTo(w, h * (0.30 - phaseY * 0.08));
  final road2 = Path()
    ..moveTo(w * (0.38 + phaseX * 0.12), 0)
    ..lineTo(w * 0.52, h * 0.52)
    ..lineTo(w * (0.64 - phaseX * 0.1), h);

  canvas.drawPath(road1, roadCasing);
  canvas.drawPath(road2, roadCasing);
  canvas.drawPath(road1, roadFill);
  canvas.drawPath(road2, roadFill);

  final pinCenter = Offset(w / 2.0, h / 2.0);
  canvas.drawCircle(
    pinCenter,
    w * 0.18,
    Paint()..color = accentColor.withValues(alpha: 0.25),
  );
  canvas.drawCircle(
    pinCenter,
    math.max(3.5, w * 0.095),
    Paint()..color = Colors.white,
  );
  canvas.drawCircle(
    pinCenter,
    math.max(2.5, w * 0.068),
    Paint()..color = const Color(0xFF0F172A),
  );

  canvas.drawCircle(
    Offset(w / 2.0, h * 0.12),
    math.max(1.2, w * 0.025),
    Paint()..color = const Color(0xFF475569),
  );

  canvas.restore();
}
