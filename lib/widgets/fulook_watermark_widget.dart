import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import '../l10n/app_strings.dart';
import '../models/settings_model.dart';
import '../services/location_service.dart';
import '../services/map_tile_cache_service.dart';
import '../services/seasonal_icon_service.dart';

/// Shared date/telemetry formatting helpers used by both [FulookWatermarkWidget]
/// and [WatermarkService] for 1:1 preview-to-export parity.
class FulookWatermarkFormatter {
  static const double referenceShortEdge = 390.0;
  static const double marginFraction = 0.014;
  static const double maxWidthFraction = 0.972;

  static List<String> get _shortDays => AppStrings.isVietnamese
      ? const ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN']
      : const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static List<String> get _fullDays => AppStrings.isVietnamese
      ? const [
          'Thứ Hai',
          'Thứ Ba',
          'Thứ Tư',
          'Thứ Năm',
          'Thứ Sáu',
          'Thứ Bảy',
          'Chủ Nhật',
        ]
      : const [
          'Monday',
          'Tuesday',
          'Wednesday',
          'Thursday',
          'Friday',
          'Saturday',
          'Sunday',
        ];
  static const List<String> _enMonths = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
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
    return AppStrings.isVietnamese
        ? '$dd Tháng $mm, ${dt.year}'
        : '${_enMonths[(dt.month - 1).clamp(0, 11)]} $dd, ${dt.year}';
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
  /// Splits a full street-level address (`Số nhà + Tên đường, Phường/Xã, Quận, Tỉnh`)
  /// into 2 clean lines:
  ///   Line 1: `Số nhà + Tên đường`
  ///   Line 2: `Phường/Xã, Quận/Huyện, Tỉnh/TP`
  static String formatAddressForWatermark(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.contains('\n')) return trimmed;
    final parts = trimmed
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.length >= 3) {
      return '${parts.first}\n${parts.sublist(1).join(', ')}';
    }
    return trimmed;
  }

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
      return (
        text: formatAddressForWatermark(cleanAddress),
        isPending: false,
      );
    }
    if (includePendingPlaceholder) {
      return (
        text: _isValidPosition(position)
            ? AppStrings.t('Đang xác định địa chỉ...', 'Resolving address...')
            : AppStrings.t('Đang định vị GPS...', 'Acquiring GPS...'),
        isPending: true,
      );
    }
    if (_isValidPosition(position)) {
      return (
        text:
            '${position!.latitude.toStringAsFixed(6)}, ${position.longitude.toStringAsFixed(6)}',
        isPending: false,
      );
    }
    return (text: '', isPending: false);
  }

  static List<String> buildTelemetryItems({
    required SettingsModel settings,
    Position? position,
    double? compassHeading,
    GnssSnapshot? gnss,
    EnvironmentData? env,
    AltitudeReading? altitudeReading,
    bool isCapture = false,
  }) {
    final items = <String>[];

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
        items.add(AppStrings.t(
          'Cao độ: ${altReading.meters!.round()}m$datumTag',
          'Alt: ${altReading.meters!.round()}m$datumTag',
        ));
      }
    }

    if (settings.showAccuracy &&
        position != null &&
        position.accuracy.isFinite &&
        position.accuracy > 0) {
      items.add(AppStrings.t(
        'Sai số: ${LocationService.formatAccuracy(position.accuracy)}',
        'Accuracy: ${LocationService.formatAccuracy(position.accuracy)}',
      ));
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
          items.add(AppStrings.t(
            'Hướng: $headingStr',
            'Heading: $headingStr',
          ));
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
        EnvironmentSource.weatherApi => AppStrings.t(' (thời tiết)', ' (weather)'),
        EnvironmentSource.hardwareSensor => AppStrings.t(' (cảm biến)', ' (sensor)'),
        EnvironmentSource.none => '',
      };
      parts.add('${env.formattedTemperature}$src');
    }
    if (env.hasPressure) {
      final src = switch (env.pressureSource) {
        EnvironmentSource.weatherApi => AppStrings.t(' (thời tiết)', ' (weather)'),
        EnvironmentSource.hardwareSensor => AppStrings.t(' (áp kế)', ' (barometer)'),
        EnvironmentSource.none => '',
      };
      parts.add('${env.formattedPressure}$src');
    }
    return parts.join(' • ');
  }

  static String formatAltitudeSummary(AltitudeReading reading) {
    if (!reading.isValid) {
      return reading.unavailableReason ??
          AppStrings.t(
            'Chưa có cao độ GPS chuẩn (ra nơi thoáng để khóa vệ tinh)',
            'No valid GPS altitude yet (move to open sky for satellite lock)',
          );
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

  /// Consistent pixel size for standalone Mini-Map shapes (`circle`,
  /// `roundedSquare`, `square`) across Preview, Stamp Studio, Photo, and Video.
  static double computeStandaloneMiniMapSize({
    required double frameScale,
    required double shortEdge,
    required double sizePercent,
  }) {
    final safeScale = (frameScale.isFinite ? frameScale : 1.0).clamp(0.25, 24.0);
    final safeShort =
        (shortEdge.isFinite && shortEdge > 0) ? shortEdge : referenceShortEdge;
    final mapScale = sizePercent.clamp(60.0, 150.0) / 100.0;
    final raw = 96.0 * safeScale * mapScale;
    final minSz = math.min(44.0, safeShort * 0.22);
    final maxSz = math.max(minSz, safeShort * 0.44);
    return raw.clamp(minSz, maxSz).toDouble();
  }

  /// Computes the available horizontal span for the watermark text block so
  /// opposite-corner standalone Mini-Maps on the same vertical edge never cover
  /// long addresses/notes — without shifting edge-anchored WYSIWYG placement.
  static double computeEffectiveWatermarkMaxWidth({
    required SettingsModel settings,
    required double availSpan,
    required double shortEdge,
    required double frameScale,
    bool hasMiniMapCoords = true,
  }) {
    final safeAvail = math.max(1.0, availSpan);
    if (settings.isAttachedMistyMiniMap) {
      return safeAvail;
    }
    final baseMax = math.min(safeAvail, shortEdge * maxWidthFraction);
    if (!hasMiniMapCoords || !settings.isStandaloneMiniMap) {
      return baseMax;
    }
    final mapPos = settings.effectiveMiniMapPosition;
    final wmPos = settings.watermarkPosition;
    final bool sameRowOppositeCorner =
        mapPos != wmPos && mapPos == wmPos.oppositeHorizontal;
    if (!sameRowOppositeCorner) return baseMax;
    final mapSize = computeStandaloneMiniMapSize(
      frameScale: frameScale,
      shortEdge: shortEdge,
      sizePercent: settings.miniMapSizePercent,
    );
    final gap = math.max(8.0, 10.0 * frameScale);
    final remaining = safeAvail - mapSize - gap;
    if (remaining <= 0) return math.min(baseMax, safeAvail * 0.5);
    return math.max(math.min(80.0, baseMax), math.min(baseMax, remaining));
  }

  /// Picks the cleanest unoccupied corner for the Compass HUD so it never
  /// collides with the live/burned watermark OR any Mini-Map shape.
  static WatermarkPosition resolveCompassPosition(SettingsModel settings) {
    final occupied = <WatermarkPosition>{};
    if (settings.showWatermark) {
      occupied.add(settings.watermarkPosition);
      if (settings.isAttachedMistyMiniMap) {
        occupied.add(settings.watermarkPosition.oppositeHorizontal);
      } else if (settings.isStandaloneMiniMap) {
        occupied.add(settings.effectiveMiniMapPosition);
      }
    }
    final bool wmIsTop = settings.showWatermark &&
        (settings.watermarkPosition == WatermarkPosition.topLeft ||
            settings.watermarkPosition == WatermarkPosition.topRight);
    final preferredOrder = wmIsTop
        ? const [
            WatermarkPosition.bottomRight,
            WatermarkPosition.bottomLeft,
            WatermarkPosition.topRight,
            WatermarkPosition.topLeft,
          ]
        : const [
            WatermarkPosition.topRight,
            WatermarkPosition.topLeft,
            WatermarkPosition.bottomRight,
            WatermarkPosition.bottomLeft,
          ];
    for (final corner in preferredOrder) {
      if (!occupied.contains(corner)) return corner;
    }
    return preferredOrder.first;
  }
}

/// 5-style live Flutter watermark widget matching [WatermarkService] Skia output 1:1.
class FulookWatermarkWidget extends StatelessWidget {
  static String _cachedRawLogoB64 = '';
  static String _cachedCustomLogoB64 = '';
  static Uint8List? _cachedCustomLogoBytes;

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
  final double previewScale;
  final bool rightAligned;
  final double maxWidth;
  /// When true (e.g. Stamp Studio preview), shows the tactical grid fallback
  /// for same-corner standalone Mini-Map even before GPS locks.
  final bool showStandaloneMapOfflineFallback;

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
    this.previewScale = 1.0,
    this.rightAligned = false,
    this.maxWidth = 340,
    this.showStandaloneMapOfflineFallback = false,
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
    final mapCoords = settings.effectiveMiniMapCoords(
      gpsLat: position?.latitude,
      gpsLng: position?.longitude,
    );
    final hasValidCoords = mapCoords != null;
    final hasAttachedMistyMap =
        settings.isAttachedMistyMiniMap && hasValidCoords;
    final hasSameCornerStandaloneMap = settings.isStandaloneMiniMap &&
        settings.effectiveMiniMapPosition == settings.watermarkPosition &&
        (hasValidCoords || showStandaloneMapOfflineFallback);
    final miniMapScale =
        settings.miniMapSizePercent.clamp(60.0, 150.0) / 100.0;
    final miniMapSize = hasAttachedMistyMap
        ? (math.min(196.0 * s, math.max(88.0, innerMaxW * 0.52)) * miniMapScale)
            .clamp(64.0, innerMaxW * 0.68)
        : 0.0;
    final textColumnMaxW = hasAttachedMistyMap
        ? math.max(40.0, innerMaxW - miniMapSize * 0.58)
        : innerMaxW;

    final timeStr = FulookWatermarkFormatter.formatTime(timestamp, settings);
    final telemetryItems = FulookWatermarkFormatter.buildTelemetryItems(
      settings: settings,
      position: position,
      compassHeading: compassHeading,
      gnss: gnss,
      env: env,
    );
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

    final showBrand = settings.showAppName;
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

    final Widget content = hasAttachedMistyMap
        ? _wrapMiniMap(
            s: s,
            mapSize: miniMapSize,
            textColumnMaxW: textColumnMaxW,
            accentColor: accentColor,
            infoColumn: infoColumn,
            latitude: mapCoords.latitude,
            longitude: mapCoords.longitude,
          )
        : infoColumn;

    final Widget textCard = bgOpacity <= 0.005
        ? ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: content,
          )
        : ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: 12.0 * s,
                vertical: 10.0 * s,
              ),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A).withValues(alpha: bgOpacity),
                borderRadius: BorderRadius.circular(12.0 * s),
                border: Border.all(
                  color: Colors.white.withValues(
                    alpha: (bgOpacity * 0.22).clamp(0.06, 0.16),
                  ),
                  width: 0.75 * s,
                ),
              ),
              child: content,
            ),
          );

    final Widget card;
    if (hasSameCornerStandaloneMap) {
      final refShortEdge =
          safePreviewScale * FulookWatermarkFormatter.referenceShortEdge;
      final standaloneSize = FulookWatermarkFormatter.computeStandaloneMiniMapSize(
        frameScale: safePreviewScale,
        shortEdge: refShortEdge,
        sizePercent: settings.miniMapSizePercent,
      );
      final standaloneGap = math.max(6.0, 8.0 * safePreviewScale);
      final standaloneWidget = FulookStandaloneMiniMapWidget(
        latitude: mapCoords?.latitude,
        longitude: mapCoords?.longitude,
        shape: settings.miniMapShape,
        size: standaloneSize,
        scale: safePreviewScale,
        opacity: settings.miniMapOpacity,
        showOfflineGridFallback: showStandaloneMapOfflineFallback || hasValidCoords,
      );
      card = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: crossAlign,
        children: _isTopAligned
            ? [
                textCard,
                SizedBox(height: standaloneGap),
                standaloneWidget,
              ]
            : [
                standaloneWidget,
                SizedBox(height: standaloneGap),
                textCard,
              ],
      );
    } else {
      card = textCard;
    }

    // Lock text scaling to 1.0 so live stamp layout matches WatermarkService's
    // Skia TextPainter (TextScaler.noScaling) 1:1 across all OS font sizes.
    return RepaintBoundary(
      child: MediaQuery.withNoTextScaling(
        child: card,
      ),
    );
  }

  bool get _isTopAligned =>
      settings.watermarkPosition == WatermarkPosition.topLeft ||
      settings.watermarkPosition == WatermarkPosition.topRight;

  Widget _wrapMiniMap({
    required double s,
    required double mapSize,
    required double textColumnMaxW,
    required Color accentColor,
    required Widget infoColumn,
    required double? latitude,
    required double? longitude,
  }) {
    final isTop = _isTopAligned;
    final miniMap = _RealWatermarkMiniMap(
      latitude: latitude,
      longitude: longitude,
      size: mapSize,
      scale: s,
      accentColor: accentColor,
      gap: 10.0 * s,
      mapOnLeft: rightAligned,
      mapOnTop: isTop,
      mapOpacity: settings.miniMapOpacity,
    );

    return SizedBox(
      width: double.infinity,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: isTop
            ? (rightAligned ? Alignment.topRight : Alignment.topLeft)
            : (rightAligned ? Alignment.bottomRight : Alignment.bottomLeft),
        children: [
          Positioned(
            top: isTop ? 0 : null,
            bottom: isTop ? null : 0,
            left: rightAligned ? 0 : null,
            right: rightAligned ? null : 0,
            child: miniMap,
          ),
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: mapSize),
            child: Align(
              alignment: isTop
                  ? (rightAligned ? Alignment.topRight : Alignment.topLeft)
                  : (rightAligned ? Alignment.bottomRight : Alignment.bottomLeft),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: textColumnMaxW),
                child: infoColumn,
              ),
            ),
          ),
        ],
      ),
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
    final isMinimalStyle = styleIndex == 1;
    final isTelemetryStyle = styleIndex == 2;

    final addressWidget = showAddress
        ? Padding(
            padding: EdgeInsets.only(bottom: (isMinimalStyle ? 1.5 : 2.5) * s),
            child: Text(
              cleanAddress,
              textAlign: textAlign,
              maxLines: isMinimalStyle ? 2 : 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isPendingAddress
                    ? Colors.white.withValues(alpha: 0.78)
                    : Colors.white,
                fontSize: (styleIndex == 0
                        ? 13.0
                        : (isMinimalStyle
                            ? 11.2
                            : (isTelemetryStyle ? 11.8 : 12.2))) *
                    fs,
                fontFamily: isTelemetryStyle ? 'monospace' : null,
                fontWeight: isPendingAddress ? FontWeight.w600 : FontWeight.w700,
                height: isMinimalStyle ? 1.22 : 1.3,
                shadows: shadows,
              ),
            ),
          )
        : null;

    final telemetryWidget = telemetryItems.isNotEmpty
        ? Padding(
            padding: EdgeInsets.only(bottom: (isMinimalStyle ? 1.5 : 2.5) * s),
            child: Text(
              telemetryItems.join(isTelemetryStyle ? ' | ' : ' • '),
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isTelemetryStyle
                    ? const Color(0xFFBAE6FD)
                    : const Color(0xFFF8FAFC),
                fontSize: (styleIndex == 0
                        ? 11.2
                        : (isMinimalStyle ? 10.0 : 10.8)) *
                    fs,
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
              s,
              maxBadgeWidth,
              styleIndex: styleIndex,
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
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment:
                rightAligned ? Alignment.centerRight : Alignment.centerLeft,
            child: Text(
              cleanHash,
              textAlign: textAlign,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                color: const Color(0xFFF8FAFC),
                fontSize: 8.8 * fs,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace',
                letterSpacing: 0.1 * fs,
                shadows: shadows,
              ),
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
      inspectorLabel = settings.showDateTime
          ? null
          : AppStrings.t(
              'Kiểm định: $cleanInspector',
              'Inspector: $cleanInspector',
            );
    } else if (isTelemetryStyle) {
      inspectorLabel = AppStrings.t(
        'NV: $cleanInspector',
        'ID: $cleanInspector',
      );
    } else {
      inspectorLabel = AppStrings.t(
        'Người chụp: $cleanInspector',
        'By: $cleanInspector',
      );
    }

    final String? projectLabel = !showProject
        ? null
        : (styleIndex == 1
            ? cleanProject
            : AppStrings.t('Dự án: $cleanProject', 'Project: $cleanProject'));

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
    double s,
    double maxBadgeWidth, {
    int styleIndex = 0,
  }) {
    final rawLogoPercent = settings.logoSizePercent;
    final logoScale =
        (rawLogoPercent.isFinite ? rawLogoPercent : 100.0).clamp(40.0, 300.0) /
            100.0;
    final baseLogoSide = settings.hasMiniMapEnabled
        ? 40.0
        : (styleIndex == 1 ? 30.0 : (styleIndex == 0 ? 52.0 : 36.0));
    final rawLogoSide = baseLogoSide * s * logoScale;
    final logoSide = math.min(rawLogoSide, maxBadgeWidth);
    final customBytes = _decodeCustomLogo(settings.customLogoBase64);
    final cornerRadius = (logoSide * 0.20).clamp(3.0, 28.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(cornerRadius),
      child: customBytes != null
          ? Image.memory(
              customBytes,
              width: logoSide,
              height: logoSide,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => Image.asset(
                SeasonalIconService.instance.activeInAppAssetPath,
                width: logoSide,
                height: logoSide,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
              ),
            )
          : Image.asset(
              SeasonalIconService.instance.activeInAppAssetPath,
              width: logoSide,
              height: logoSide,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => Icon(
                Icons.location_on_outlined,
                size: logoSide * 0.9,
                color: Colors.white,
              ),
            ),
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
        spacing: 6 * s,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: rightAligned ? WrapAlignment.end : WrapAlignment.start,
        children: [
          Text(
            timeStr,
            style: TextStyle(
              color: Colors.white,
              fontSize: (styleIndex == 1 ? 17.0 : 26.0) * fs,
              fontWeight: FontWeight.w800,
              height: 1.05,
              fontFeatures: const [ui.FontFeature.tabularFigures()],
              shadows: shadows,
            ),
          ),
          Text(
            '•  $dateMeta',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.92),
              fontSize: (styleIndex == 1 ? 11.2 : 11.2) * fs,
              fontWeight: FontWeight.w600,
              shadows: shadows,
            ),
          ),
        ],
      );
    }

    if (styleIndex == 3) {
      final shortDate = FulookWatermarkFormatter.formatShortDate(timestamp);
      final weekdayStr = FulookWatermarkFormatter.weekdayVi(timestamp);
      final metaParts = <String>[
        shortDate,
        if (settings.showWeekday) weekdayStr,
        if (showInspector) cleanInspector,
      ];
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: crossAlign,
        children: [
          Text(
            '$timeStr  ·  ${metaParts.join(' · ')}',
            textAlign: textAlign,
            style: TextStyle(
              color: const Color(0xFFF8FAFC),
              fontSize: 18.0 * fs,
              fontWeight: FontWeight.w600,
              height: 1.12,
              fontFeatures: const [ui.FontFeature.tabularFigures()],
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
        fontSize: (styleIndex == 0 ? 38 : 24) * fs,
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

/// Zoom level used for the real OpenStreetMap watermark mini-map.
const int kWatermarkMiniMapZoom = 16;

/// Fractional `[0.12..0.88]` position of `(lat, lng)` within its slippy tile.
Offset computeMiniMapPinFraction(
  double latitude,
  double longitude,
  MapTileCoord coord,
) {
  final n = 1 << coord.z;
  final frac = MapTileCacheService.latLngToWorldFraction(latitude, longitude);
  final fx = ((frac.dx * n) - coord.x).clamp(0.12, 0.88);
  final fy = ((frac.dy * n) - coord.y).clamp(0.12, 0.88);
  return Offset(fx, fy);
}

/// Real OpenStreetMap mini-map widget for Watermark Style 4.
/// Shows a loading indicator while fetching the real tile, displays the real
/// OSM tile + GPS pin once loaded, and hides completely if unavailable offline.
/// Never draws a fake/synthetic map.
class _RealWatermarkMiniMap extends StatefulWidget {
  final double? latitude;
  final double? longitude;
  final double size;
  final double scale;
  final Color accentColor;
  final double gap;
  final bool mapOnLeft;
  final bool mapOnTop;
  final double mapOpacity;

  const _RealWatermarkMiniMap({
    required this.latitude,
    required this.longitude,
    required this.size,
    required this.scale,
    required this.accentColor,
    required this.gap,
    required this.mapOnLeft,
    required this.mapOnTop,
    this.mapOpacity = 0.62,
  });

  @override
  State<_RealWatermarkMiniMap> createState() => _RealWatermarkMiniMapState();
}

class _RealWatermarkMiniMapState extends State<_RealWatermarkMiniMap> {
  MapTileCoord? _centerCoord;
  final Map<MapTileCoord, Uint8List> _tiles = {};
  bool _isLoading = false;
  int _requestId = 0;

  bool get _hasValidCoords =>
      widget.latitude != null &&
      widget.longitude != null &&
      widget.latitude!.isFinite &&
      widget.longitude!.isFinite;

  @override
  void initState() {
    super.initState();
    _syncTiles();
  }

  @override
  void didUpdateWidget(covariant _RealWatermarkMiniMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.latitude != widget.latitude ||
        oldWidget.longitude != widget.longitude) {
      _syncTiles();
    }
  }

  List<MapTileCoord> _neededTiles(double lat, double lng) {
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

  void _syncTiles() {
    if (!_hasValidCoords) {
      _requestId++;
      _centerCoord = null;
      _tiles.clear();
      _isLoading = false;
      return;
    }

    final lat = widget.latitude!;
    final lng = widget.longitude!;
    final nextCenter =
        MapTileCacheService.latLngToTile(lat, lng, kWatermarkMiniMapZoom);
    final needed = _neededTiles(lat, lng);
    _tiles.removeWhere((k, _) => !needed.contains(k));

    if (_centerCoord == nextCenter &&
        needed.every((c) => _tiles.containsKey(c))) {
      return;
    }

    _centerCoord = nextCenter;
    final cache = MapTileCacheService.instance;
    final missing = <MapTileCoord>[];
    for (final coord in needed) {
      final mem = cache.peekMemoryTile(coord.z, coord.x, coord.y);
      if (mem != null && mem.isNotEmpty) {
        _tiles[coord] = mem;
      } else {
        missing.add(coord);
      }
    }

    if (missing.isEmpty) {
      _isLoading = false;
      return;
    }

    final req = ++_requestId;
    _isLoading = !_tiles.containsKey(nextCenter);

    Future.wait(
      missing.map((coord) async {
        final bytes = await cache.getTileBytes(coord.z, coord.x, coord.y);
        return (coord, bytes);
      }),
    ).then((results) {
      if (!mounted || req != _requestId) return;
      setState(() {
        for (final (coord, bytes) in results) {
          if (bytes != null && bytes.isNotEmpty) {
            _tiles[coord] = bytes;
          }
        }
        _isLoading = false;
      });
    }).catchError((Object _) {
      if (!mounted || req != _requestId) return;
      setState(() => _isLoading = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final centerTileBytes =
        _centerCoord != null ? _tiles[_centerCoord!] : null;
    // If fetch completed with no tile (e.g. offline & uncached), hide cleanly.
    if (!_isLoading && centerTileBytes == null) {
      return const SizedBox.shrink();
    }

    final s = widget.scale;
    final mapSize = widget.size;

    Widget inner;
    if (centerTileBytes != null && _centerCoord != null && _hasValidCoords) {
      final lat = widget.latitude!;
      final lng = widget.longitude!;
      final n = 1 << _centerCoord!.z;
      final frac = MapTileCacheService.latLngToWorldFraction(lat, lng);
      final worldTileX = frac.dx * n;
      final worldTileY = frac.dy * n;

      // Place pin in the clearest outer corner and align the exact GPS pixel right under it
      final pinAnchorX = (widget.mapOnLeft ? 0.26 : 0.74) * mapSize;
      final pinAnchorY = (widget.mapOnTop ? 0.26 : 0.74) * mapSize;
      final tilePx = mapSize * 1.15;
      final pinSize = math.max(14.0, mapSize * 0.16);
      final needed = _neededTiles(lat, lng);

      inner = Stack(
        fit: StackFit.expand,
        children: [
          // Corner-anchored misty radial dissolve:
          // crystal clear at outer+vertical corner & around exact GPS pin, fading softly inward.
          ShaderMask(
            shaderCallback: (bounds) {
              final op = widget.mapOpacity.clamp(0.25, 1.0);
              return RadialGradient(
                center: widget.mapOnTop
                    ? (widget.mapOnLeft
                        ? Alignment.topLeft
                        : Alignment.topRight)
                    : (widget.mapOnLeft
                        ? Alignment.bottomLeft
                        : Alignment.bottomRight),
                radius: 0.76,
                colors: [
                  Colors.white.withValues(alpha: op),
                  Colors.white.withValues(alpha: op),
                  Colors.white.withValues(alpha: op * 0.28),
                  Colors.transparent,
                ],
                stops: const [0.0, 0.36, 0.66, 0.84],
              ).createShader(bounds);
            },
            blendMode: BlendMode.dstIn,
            child: Padding(
              padding: EdgeInsets.only(
                left: widget.mapOnLeft ? 0.0 : 2.0,
                right: widget.mapOnLeft ? 2.0 : 0.0,
                top: widget.mapOnTop ? 0.0 : 2.0,
                bottom: widget.mapOnTop ? 2.0 : 0.0,
              ),
              child: ClipRect(
                child: Stack(
                  clipBehavior: Clip.hardEdge,
                  children: [
                    for (final coord in needed)
                      if (_tiles[coord] != null)
                        Positioned(
                          left: (pinAnchorX + (coord.x - worldTileX) * tilePx) -
                              (widget.mapOnLeft ? 0.0 : 2.0),
                          top: (pinAnchorY + (coord.y - worldTileY) * tilePx) -
                              (widget.mapOnTop ? 0.0 : 2.0),
                          width: tilePx + 0.5,
                          height: tilePx + 0.5,
                          child: Image.memory(
                            _tiles[coord]!,
                            fit: BoxFit.fill,
                            gaplessPlayback: true,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (context, error, stackTrace) =>
                                const SizedBox.shrink(),
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ),
          // Small, crisp red location pin anchored to the EXACT GPS house/street point
          Positioned(
            left: pinAnchorX - pinSize / 2,
            top: pinAnchorY - pinSize * 0.88,
            child: IgnorePointer(
              child: Icon(
                Icons.location_on_rounded,
                size: pinSize,
                color: const Color(0xFFEF4444),
                shadows: [
                  Shadow(
                    color: Colors.white.withValues(alpha: 0.95),
                    blurRadius: 2.5 * s,
                  ),
                  Shadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 4 * s,
                    offset: Offset(0, 1.2 * s),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    } else {
      // Loading real map tile (never show a fake map).
      inner = Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xFF0F172A).withValues(alpha: 0.45),
        ),
        alignment: Alignment.center,
        child: SizedBox(
          width: math.max(16.0, mapSize * 0.28),
          height: math.max(16.0, mapSize * 0.28),
          child: CircularProgressIndicator(
            strokeWidth: math.max(1.8, 2.0 * s),
            valueColor: AlwaysStoppedAnimation<Color>(
              Colors.white.withValues(alpha: 0.85),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(
        left: widget.mapOnLeft ? 0.0 : widget.gap,
        right: widget.mapOnLeft ? widget.gap : 0.0,
      ),
      child: Transform.translate(
        offset: Offset(
          widget.mapOnLeft ? -5.5 * s : 5.5 * s,
          widget.mapOnTop ? -5.5 * s : 5.5 * s,
        ),
        child: SizedBox(
          width: mapSize,
          height: mapSize,
          child: inner,
        ),
      ),
    );
  }
}

/// Independently framed GPS Mini-Map widget (`circle`, `roundedSquare`,
/// `square`) used in live camera preview, Stamp Studio preview, and
/// same-corner watermark stacks. Matches [WatermarkService] Skia output 1:1.
class FulookStandaloneMiniMapWidget extends StatefulWidget {
  final double? latitude;
  final double? longitude;
  final MiniMapShape shape;
  final double size;
  final double scale;
  final double opacity;
  final bool showOfflineGridFallback;

  const FulookStandaloneMiniMapWidget({
    super.key,
    required this.latitude,
    required this.longitude,
    required this.shape,
    required this.size,
    required this.scale,
    this.opacity = 0.62,
    this.showOfflineGridFallback = true,
  });

  @override
  State<FulookStandaloneMiniMapWidget> createState() =>
      _FulookStandaloneMiniMapWidgetState();
}

class _FulookStandaloneMiniMapWidgetState
    extends State<FulookStandaloneMiniMapWidget> {
  MapTileCoord? _centerCoord;
  final Map<MapTileCoord, Uint8List> _tiles = {};
  bool _isLoading = false;
  int _requestId = 0;

  bool get _hasValidCoords =>
      widget.latitude != null &&
      widget.longitude != null &&
      widget.latitude!.isFinite &&
      widget.longitude!.isFinite &&
      (widget.latitude != 0.0 || widget.longitude != 0.0);

  @override
  void initState() {
    super.initState();
    _syncTiles();
  }

  @override
  void didUpdateWidget(covariant FulookStandaloneMiniMapWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.latitude != widget.latitude ||
        oldWidget.longitude != widget.longitude) {
      _syncTiles();
    }
  }

  List<MapTileCoord> _neededTiles(double lat, double lng) {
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

  void _syncTiles() {
    if (!_hasValidCoords) {
      _requestId++;
      _centerCoord = null;
      _tiles.clear();
      _isLoading = false;
      return;
    }

    final lat = widget.latitude!;
    final lng = widget.longitude!;
    final nextCenter =
        MapTileCacheService.latLngToTile(lat, lng, kWatermarkMiniMapZoom);
    final needed = _neededTiles(lat, lng);
    _tiles.removeWhere((k, _) => !needed.contains(k));

    if (_centerCoord == nextCenter &&
        needed.every((c) => _tiles.containsKey(c))) {
      return;
    }

    _centerCoord = nextCenter;
    final cache = MapTileCacheService.instance;
    final missing = <MapTileCoord>[];
    for (final coord in needed) {
      final mem = cache.peekMemoryTile(coord.z, coord.x, coord.y);
      if (mem != null && mem.isNotEmpty) {
        _tiles[coord] = mem;
      } else {
        missing.add(coord);
      }
    }

    if (missing.isEmpty) {
      _isLoading = false;
      return;
    }

    final req = ++_requestId;
    _isLoading = !_tiles.containsKey(nextCenter);

    Future.wait(
      missing.map((coord) async {
        final bytes = await cache.getTileBytes(coord.z, coord.x, coord.y);
        return (coord, bytes);
      }),
    ).then((results) {
      if (!mounted || req != _requestId) return;
      setState(() {
        for (final (coord, bytes) in results) {
          if (bytes != null && bytes.isNotEmpty) {
            _tiles[coord] = bytes;
          }
        }
        _isLoading = false;
      });
    }).catchError((Object _) {
      if (!mounted || req != _requestId) return;
      setState(() => _isLoading = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final centerTileBytes =
        _centerCoord != null ? _tiles[_centerCoord!] : null;
    if (!_hasValidCoords && !widget.showOfflineGridFallback) {
      return const SizedBox.shrink();
    }
    if (_hasValidCoords &&
        !_isLoading &&
        centerTileBytes == null &&
        !widget.showOfflineGridFallback) {
      return const SizedBox.shrink();
    }

    final s = widget.scale.clamp(0.35, 24.0);
    final mapSize = widget.size;
    final op = widget.opacity.clamp(0.25, 1.0);
    final bool isCircle = widget.shape == MiniMapShape.circle;
    final double cornerRadius = switch (widget.shape) {
      MiniMapShape.circle => mapSize / 2.0,
      MiniMapShape.roundedSquare => mapSize * 0.18,
      MiniMapShape.square => math.max(1.5, 2.0 * s),
      MiniMapShape.mistyCorner => mapSize * 0.18,
    };
    final double borderW = math.max(1.2, 1.8 * s);
    final double pinSize = math.max(15.0, mapSize * 0.24);
    final double centerPt = mapSize / 2.0;

    Widget mapLayer;
    if (centerTileBytes != null && _centerCoord != null && _hasValidCoords) {
      final lat = widget.latitude!;
      final lng = widget.longitude!;
      final n = 1 << _centerCoord!.z;
      final frac = MapTileCacheService.latLngToWorldFraction(lat, lng);
      final worldTileX = frac.dx * n;
      final worldTileY = frac.dy * n;
      final tilePx = mapSize * 1.35;
      final needed = _neededTiles(lat, lng);

      mapLayer = Stack(
        fit: StackFit.expand,
        children: [
          for (final coord in needed)
            if (_tiles[coord] != null)
              Positioned(
                left: centerPt + (coord.x - worldTileX) * tilePx,
                top: centerPt + (coord.y - worldTileY) * tilePx,
                width: tilePx + 0.5,
                height: tilePx + 0.5,
                child: Image.memory(
                  _tiles[coord]!,
                  fit: BoxFit.fill,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
        ],
      );
    } else if (_isLoading && _hasValidCoords) {
      mapLayer = ColoredBox(
        color: const Color(0xFF0F172A),
        child: Center(
          child: SizedBox(
            width: math.max(14.0, mapSize * 0.26),
            height: math.max(14.0, mapSize * 0.26),
            child: CircularProgressIndicator(
              strokeWidth: math.max(1.6, 2.0 * s),
              valueColor: AlwaysStoppedAnimation<Color>(
                Colors.white.withValues(alpha: 0.85),
              ),
            ),
          ),
        ),
      );
    } else {
      mapLayer = CustomPaint(
        painter: _OfflineMiniMapGridPainter(scale: s),
      );
    }

    final Widget clippedContent = Stack(
      fit: StackFit.expand,
      children: [
        Opacity(opacity: op, child: mapLayer),
        Positioned(
          left: centerPt - pinSize / 2.0,
          top: centerPt - pinSize * 0.88,
          child: IgnorePointer(
            child: Icon(
              Icons.location_on_rounded,
              size: pinSize,
              color: const Color(0xFFEF4444),
              shadows: [
                Shadow(
                  color: Colors.white.withValues(alpha: 0.95),
                  blurRadius: 2.5 * s,
                ),
                Shadow(
                  color: Colors.black.withValues(alpha: 0.48),
                  blurRadius: 4.0 * s,
                  offset: Offset(0, 1.2 * s),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    return RepaintBoundary(
      child: Container(
        width: mapSize,
        height: mapSize,
        decoration: BoxDecoration(
          shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: isCircle ? null : BorderRadius.circular(cornerRadius),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.36 * op),
              blurRadius: 8.0 * s,
              offset: Offset(0, 2.0 * s),
            ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            isCircle
                ? ClipOval(child: clippedContent)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(cornerRadius),
                    child: clippedContent,
                  ),
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
                  borderRadius:
                      isCircle ? null : BorderRadius.circular(cornerRadius),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: (0.88 * op).clamp(0.45, 0.92)),
                    width: borderW,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfflineMiniMapGridPainter extends CustomPainter {
  final double scale;

  const _OfflineMiniMapGridPainter({required this.scale});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = const Color(0xFF0F172A));
    final minorPaint = Paint()
      ..color = const Color(0xFF94A3B8).withValues(alpha: 0.24)
      ..strokeWidth = math.max(0.7, 0.8 * scale);
    const divs = 6;
    for (int i = 1; i < divs; i++) {
      final t = i / divs;
      final gx = size.width * t;
      final gy = size.height * t;
      canvas.drawLine(Offset(gx, 0), Offset(gx, size.height), minorPaint);
      canvas.drawLine(Offset(0, gy), Offset(size.width, gy), minorPaint);
    }
    final center = Offset(size.width / 2.0, size.height / 2.0);
    final crossPaint = Paint()
      ..color = const Color(0xFF38BDF8).withValues(alpha: 0.42)
      ..strokeWidth = math.max(0.9, 1.0 * scale);
    canvas.drawLine(Offset(center.dx, 0), Offset(center.dx, size.height), crossPaint);
    canvas.drawLine(Offset(0, center.dy), Offset(size.width, center.dy), crossPaint);
    final ringPaint = Paint()
      ..color = const Color(0xFF38BDF8).withValues(alpha: 0.30)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.85, 0.95 * scale);
    canvas.drawCircle(center, size.shortestSide * 0.18, ringPaint);
    canvas.drawCircle(center, size.shortestSide * 0.35, ringPaint);
  }

  @override
  bool shouldRepaint(covariant _OfflineMiniMapGridPainter oldDelegate) =>
      oldDelegate.scale != scale;
}
