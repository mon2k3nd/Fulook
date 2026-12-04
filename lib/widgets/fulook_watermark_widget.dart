import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import '../models/settings_model.dart';
import '../services/location_service.dart';

/// Shared Vietnamese weekday & date helpers used by both the live Flutter widget
/// and the offscreen Skia Canvas watermark renderer for 1:1 visual parity.
class FulookWatermarkFormatter {
  static String weekdayVi(DateTime dt, {bool short = false}) {
    if (short) {
      switch (dt.weekday) {
        case DateTime.monday:
          return 'T2';
        case DateTime.tuesday:
          return 'T3';
        case DateTime.wednesday:
          return 'T4';
        case DateTime.thursday:
          return 'T5';
        case DateTime.friday:
          return 'T6';
        case DateTime.saturday:
          return 'T7';
        case DateTime.sunday:
        default:
          return 'CN';
      }
    }
    switch (dt.weekday) {
      case DateTime.monday:
        return 'Thứ Hai';
      case DateTime.tuesday:
        return 'Thứ Ba';
      case DateTime.wednesday:
        return 'Thứ Tư';
      case DateTime.thursday:
        return 'Thứ Năm';
      case DateTime.friday:
        return 'Thứ Sáu';
      case DateTime.saturday:
        return 'Thứ Bảy';
      case DateTime.sunday:
      default:
        return 'Chủ Nhật';
    }
  }

  static String formatTime(DateTime dt, SettingsModel settings) {
    if (settings.use24HourFormat) {
      return DateFormat(settings.showSeconds ? 'HH:mm:ss' : 'HH:mm').format(dt);
    }
    final pattern = settings.showSeconds ? 'hh:mm:ss a' : 'hh:mm a';
    return DateFormat(pattern).format(dt);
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

  static List<String> buildTelemetryItems({
    required SettingsModel settings,
    Position? position,
    double? compassHeading,
    GnssSnapshot? gnss,
    EnvironmentData? env,
  }) {
    final items = <String>[];

    if (settings.showCoordinates) {
      if (position != null) {
        items.add(
          LocationService.formatCoordinatesWithFormat(
            position,
            settings.coordinateFormat,
          ),
        );
      } else {
        items.add('GPS: Đang tìm tọa độ...');
      }
    }

    if (settings.showAltitude) {
      final effAlt = LocationService.effectiveAltitude(position);
      if (effAlt != null) {
        items.add('Cao độ: ${LocationService.formatAltitudeFromNum(effAlt)}');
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
        items.add(env.formatted);
      }
      if (gnss != null && gnss.totalCount > 0) {
        items.add('GNSS: ${gnss.usedCount}/${gnss.totalCount}');
      }
    }

    return items;
  }

  static List<Shadow> shadowsFor(WatermarkShadowStyle style, double scale) {
    final s = scale.clamp(0.5, 6.0);
    if (style == WatermarkShadowStyle.crisp) {
      final off = (1.1 * s).clamp(1.0, 4.0);
      final blur = (1.6 * s).clamp(1.2, 4.5);
      return [
        Shadow(
          color: const Color(0xEB000000),
          offset: Offset(off, off),
          blurRadius: blur,
        ),
        Shadow(
          color: const Color(0xD9000000),
          offset: Offset(-off * 0.7, -off * 0.7),
          blurRadius: blur,
        ),
        Shadow(
          color: const Color(0xCC000000),
          offset: Offset(off * 0.7, -off * 0.7),
          blurRadius: blur,
        ),
        Shadow(
          color: const Color(0xCC000000),
          offset: Offset(-off * 0.7, off * 0.7),
          blurRadius: blur,
        ),
      ];
    }

    final sOffset = (1.4 * s).clamp(1.2, 5.5);
    final sBlur = (4.0 * s).clamp(3.0, 11.0);
    return [
      Shadow(
        color: const Color(0xCC000000),
        offset: Offset(0, sOffset),
        blurRadius: sBlur,
      ),
      Shadow(
        color: const Color(0x99000000),
        offset: Offset(sOffset * 0.7, sOffset * 0.7),
        blurRadius: sBlur * 0.9,
      ),
      Shadow(
        color: const Color(0x88000000),
        offset: Offset(-sOffset * 0.6, -sOffset * 0.6),
        blurRadius: sBlur * 0.75,
      ),
    ];
  }
}

/// Reusable 5-style live Flutter watermark widget matching the Skia Canvas
/// burn-in output (`WatermarkService`) 1:1.
class FulookWatermarkWidget extends StatelessWidget {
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
  });

  @override
  Widget build(BuildContext context) {
    final s = previewScale.clamp(0.4, 3.0);
    final fs = s * (settings.fontScalePercent.clamp(85.0, 115.0) / 100.0);
    final styleIndex = settings.watermarkStyle.clamp(0, 4);
    final accentColor = Color(settings.accentBarColorValue);
    final shadows = FulookWatermarkFormatter.shadowsFor(settings.shadowStyle, s);
    final textAlign = rightAligned ? TextAlign.right : TextAlign.left;
    final crossAlign =
        rightAligned ? CrossAxisAlignment.end : CrossAxisAlignment.start;

    final timeStr = FulookWatermarkFormatter.formatTime(timestamp, settings);
    final telemetryItems = FulookWatermarkFormatter.buildTelemetryItems(
      settings: settings,
      position: position,
      compassHeading: compassHeading,
      gnss: gnss,
      env: env,
    );
    final cleanBrand = settings.appName.trim().toUpperCase();
    final cleanAddress = address?.trim() ?? '';
    final cleanProject = settings.projectName.trim();
    final cleanInspector = settings.inspectorName.trim();
    final cleanNote = settings.customNote.trim();
    final cleanHash = shortHash?.trim() ?? '';

    final showBrand = settings.showAppName && cleanBrand.isNotEmpty;
    final showProjectBadge =
        styleIndex != 1 && settings.showProject && cleanProject.isNotEmpty;
    final showMinimalProjectOrInspector = styleIndex == 1 &&
        ((settings.showProject && cleanProject.isNotEmpty) ||
            (settings.showInspector && cleanInspector.isNotEmpty));
    final showInspectorRow =
        settings.showInspector && cleanInspector.isNotEmpty;
    final showAddressRow = settings.showAddress && cleanAddress.isNotEmpty;
    final showNoteRow = settings.showCustomNote && cleanNote.isNotEmpty;
    final showHashRow = settings.showHash && cleanHash.isNotEmpty;

    final hasVisibleContent = showBrand ||
        showProjectBadge ||
        showMinimalProjectOrInspector ||
        settings.showDateTime ||
        telemetryItems.isNotEmpty ||
        showAddressRow ||
        showInspectorRow ||
        showNoteRow ||
        showHashRow;

    if (!hasVisibleContent) {
      return const SizedBox.shrink();
    }

    Widget content;
    switch (styleIndex) {
      case 1:
        content = _buildMinimalStyle(
          s: s,
          fs: fs,
          shadows: shadows,
          textAlign: textAlign,
          crossAlign: crossAlign,
          timeStr: timeStr,
          telemetryItems: telemetryItems,
          cleanAddress: cleanAddress,
          cleanProject: cleanProject,
          cleanInspector: cleanInspector,
          cleanNote: cleanNote,
          cleanHash: cleanHash,
          showProjectBadge: settings.showProject && cleanProject.isNotEmpty,
          showInspectorRow: showInspectorRow,
          showAddressRow: showAddressRow,
          showNoteRow: showNoteRow,
          showHashRow: showHashRow,
        );
        break;
      case 2:
        content = _buildTelemetryStyle(
          s: s,
          fs: fs,
          accentColor: accentColor,
          shadows: shadows,
          textAlign: textAlign,
          crossAlign: crossAlign,
          timeStr: timeStr,
          telemetryItems: telemetryItems,
          cleanAddress: cleanAddress,
          cleanProject: cleanProject,
          cleanInspector: cleanInspector,
          cleanNote: cleanNote,
          cleanHash: cleanHash,
          showProjectBadge: showProjectBadge,
          showInspectorRow: showInspectorRow,
          showAddressRow: showAddressRow,
          showNoteRow: showNoteRow,
          showHashRow: showHashRow,
        );
        break;
      case 3:
        content = _buildFieldCardStyle(
          s: s,
          fs: fs,
          accentColor: accentColor,
          shadows: shadows,
          textAlign: textAlign,
          crossAlign: crossAlign,
          timeStr: timeStr,
          telemetryItems: telemetryItems,
          cleanAddress: cleanAddress,
          cleanProject: cleanProject,
          cleanInspector: cleanInspector,
          cleanNote: cleanNote,
          cleanHash: cleanHash,
          showProjectBadge: showProjectBadge,
          showInspectorRow: showInspectorRow,
          showAddressRow: showAddressRow,
          showNoteRow: showNoteRow,
          showHashRow: showHashRow,
        );
        break;
      case 4:
        content = _buildMiniMapStyle(
          s: s,
          fs: fs,
          accentColor: accentColor,
          shadows: shadows,
          textAlign: textAlign,
          crossAlign: crossAlign,
          timeStr: timeStr,
          telemetryItems: telemetryItems,
          cleanAddress: cleanAddress,
          cleanProject: cleanProject,
          cleanInspector: cleanInspector,
          cleanNote: cleanNote,
          cleanHash: cleanHash,
          showProjectBadge: showProjectBadge,
          showInspectorRow: showInspectorRow,
          showAddressRow: showAddressRow,
          showNoteRow: showNoteRow,
          showHashRow: showHashRow,
        );
        break;
      case 0:
      default:
        content = _buildEditorialStyle(
          s: s,
          fs: fs,
          accentColor: accentColor,
          shadows: shadows,
          textAlign: textAlign,
          crossAlign: crossAlign,
          timeStr: timeStr,
          telemetryItems: telemetryItems,
          cleanAddress: cleanAddress,
          cleanProject: cleanProject,
          cleanInspector: cleanInspector,
          cleanNote: cleanNote,
          cleanHash: cleanHash,
          showProjectBadge: showProjectBadge,
          showInspectorRow: showInspectorRow,
          showAddressRow: showAddressRow,
          showNoteRow: showNoteRow,
          showHashRow: showHashRow,
        );
        break;
    }

    final bgOpacity = settings.stampBgOpacity.clamp(0.0, 0.65);
    if (bgOpacity <= 0.005) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: content,
      );
    }

    final radius = BorderRadius.circular(14.0 * s);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: 12.0 * s,
              vertical: 10.0 * s,
            ),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: bgOpacity),
              borderRadius: radius,
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.18),
                width: 0.85,
              ),
            ),
            child: content,
          ),
        ),
      ),
    );
  }

  Widget _buildBrandBadge(double s, double fs, List<Shadow> shadows) {
    final name = settings.appName.trim().toUpperCase();
    if (!settings.showAppName || name.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4 * s),
          child: Image.asset(
            'assets/images/fulook_icon.png',
            width: 15 * s,
            height: 15 * s,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) => Icon(
              Icons.verified_outlined,
              size: 14 * s,
              color: const Color(0xFF7DD3FC),
            ),
          ),
        ),
        SizedBox(width: 5 * s),
        Flexible(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: const Color(0xFF7DD3FC),
              fontSize: 11 * fs,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
              shadows: shadows,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildProjectPill(String project, double s, double fs) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8 * s, vertical: 3 * s),
      decoration: BoxDecoration(
        color: const Color(0xD90EA5E9),
        borderRadius: BorderRadius.circular(6 * s),
      ),
      child: Text(
        project,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: Colors.white,
          fontSize: 10.5 * fs,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
    );
  }

  Widget _buildHashBadge(String hash, double s, double fs, List<Shadow> shadows) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.check_circle_rounded,
          size: 11.5 * fs,
          color: const Color(0xFF34D399),
          shadows: shadows,
        ),
        SizedBox(width: 4 * s),
        Flexible(
          child: Text(
            hash,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: const Color(0xFF6EE7B7),
              fontSize: 10.2 * fs,
              fontWeight: FontWeight.w600,
              fontFamily: 'monospace',
              letterSpacing: 0.2,
              shadows: shadows,
            ),
          ),
        ),
      ],
    );
  }

  /// Style 0: Hiện đại (Editorial)
  Widget _buildEditorialStyle({
    required double s,
    required double fs,
    required Color accentColor,
    required List<Shadow> shadows,
    required TextAlign textAlign,
    required CrossAxisAlignment crossAlign,
    required String timeStr,
    required List<String> telemetryItems,
    required String cleanAddress,
    required String cleanProject,
    required String cleanInspector,
    required String cleanNote,
    required String cleanHash,
    required bool showProjectBadge,
    required bool showInspectorRow,
    required bool showAddressRow,
    required bool showNoteRow,
    required bool showHashRow,
  }) {
    final dateStr = FulookWatermarkFormatter.formatEditorialDate(timestamp);
    final weekdayStr = FulookWatermarkFormatter.weekdayVi(timestamp);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: crossAlign,
      children: [
        if (showProjectBadge || (settings.showAppName && settings.appName.trim().isNotEmpty))
          Padding(
            padding: EdgeInsets.only(bottom: 5 * s),
            child: Wrap(
              spacing: 6 * s,
              runSpacing: 4 * s,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: rightAligned ? WrapAlignment.end : WrapAlignment.start,
              children: [
                if (settings.showAppName && settings.appName.trim().isNotEmpty)
                  _buildBrandBadge(s, fs, shadows),
                if (showProjectBadge) _buildProjectPill(cleanProject, s, fs),
              ],
            ),
          ),
        if (settings.showDateTime)
          Padding(
            padding: EdgeInsets.only(bottom: 5 * s),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment:
                  rightAligned ? Alignment.centerRight : Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (!rightAligned) ...[
                    Text(
                      timeStr,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 38 * fs,
                        fontWeight: FontWeight.w300,
                        height: 1.0,
                        letterSpacing: -0.8,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                        shadows: shadows,
                      ),
                    ),
                    SizedBox(width: 10 * s),
                    Container(
                      width: 2.5 * s,
                      height: 30 * fs,
                      decoration: BoxDecoration(
                        color: accentColor,
                        borderRadius: BorderRadius.circular(2 * s),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 3 * s,
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: 10 * s),
                  ],
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: crossAlign,
                    children: [
                      Text(
                        dateStr,
                        textAlign: textAlign,
                        style: TextStyle(
                          color: const Color(0xFFF8FAFC),
                          fontSize: 12.5 * fs,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          shadows: shadows,
                        ),
                      ),
                      if (settings.showWeekday)
                        Text(
                          weekdayStr,
                          textAlign: textAlign,
                          style: TextStyle(
                            color: const Color(0xFFE2E8F0),
                            fontSize: 11.5 * fs,
                            fontWeight: FontWeight.w400,
                            height: 1.2,
                            shadows: shadows,
                          ),
                        ),
                    ],
                  ),
                  if (rightAligned) ...[
                    SizedBox(width: 10 * s),
                    Container(
                      width: 2.5 * s,
                      height: 30 * fs,
                      decoration: BoxDecoration(
                        color: accentColor,
                        borderRadius: BorderRadius.circular(2 * s),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 3 * s,
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: 10 * s),
                    Text(
                      timeStr,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 38 * fs,
                        fontWeight: FontWeight.w300,
                        height: 1.0,
                        letterSpacing: -0.8,
                        fontFeatures: const [ui.FontFeature.tabularFigures()],
                        shadows: shadows,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        if (showAddressRow)
          Padding(
            padding: EdgeInsets.only(bottom: 3 * s),
            child: Text(
              cleanAddress,
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: 12.5 * fs,
                fontWeight: FontWeight.w600,
                height: 1.32,
                shadows: shadows,
              ),
            ),
          ),
        if (telemetryItems.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: 3 * s),
            child: Text(
              telemetryItems.join(' • '),
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFFE2E8F0),
                fontSize: 11.2 * fs,
                fontWeight: FontWeight.w500,
                height: 1.32,
                shadows: shadows,
              ),
            ),
          ),
        if (showInspectorRow)
          Padding(
            padding: EdgeInsets.only(bottom: 2.5 * s),
            child: Text(
              'Người chụp: $cleanInspector',
              textAlign: textAlign,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFFBAE6FD),
                fontSize: 11.0 * fs,
                fontWeight: FontWeight.w500,
                height: 1.25,
                shadows: shadows,
              ),
            ),
          ),
        if (showNoteRow)
          Padding(
            padding: EdgeInsets.only(bottom: 3 * s),
            child: Text(
              '“$cleanNote”',
              textAlign: textAlign,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFF7DD3FC),
                fontSize: 11.5 * fs,
                fontStyle: FontStyle.italic,
                fontWeight: FontWeight.w500,
                height: 1.3,
                shadows: shadows,
              ),
            ),
          ),
        if (showHashRow) _buildHashBadge(cleanHash, s, fs, shadows),
      ],
    );
  }

  /// Style 1: Tối giản (Minimal)
  Widget _buildMinimalStyle({
    required double s,
    required double fs,
    required List<Shadow> shadows,
    required TextAlign textAlign,
    required CrossAxisAlignment crossAlign,
    required String timeStr,
    required List<String> telemetryItems,
    required String cleanAddress,
    required String cleanProject,
    required String cleanInspector,
    required String cleanNote,
    required String cleanHash,
    required bool showProjectBadge,
    required bool showInspectorRow,
    required bool showAddressRow,
    required bool showNoteRow,
    required bool showHashRow,
  }) {
    final shortDate = FulookWatermarkFormatter.formatShortDate(timestamp);
    final shortDay =
        FulookWatermarkFormatter.weekdayVi(timestamp, short: true);
    final dateMeta =
        settings.showWeekday ? '$shortDate · $shortDay' : shortDate;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: crossAlign,
      children: [
        if (settings.showAppName && settings.appName.trim().isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: 2 * s),
            child: _buildBrandBadge(s, fs, shadows),
          ),
        if (settings.showDateTime)
          Padding(
            padding: EdgeInsets.only(bottom: 3 * s),
            child: Wrap(
              spacing: 8 * s,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: rightAligned ? WrapAlignment.end : WrapAlignment.start,
              children: [
                Text(
                  timeStr,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 30 * fs,
                    fontWeight: FontWeight.w300,
                    height: 1.05,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                    shadows: shadows,
                  ),
                ),
                Text(
                  dateMeta,
                  style: TextStyle(
                    color: const Color(0xFFE2E8F0),
                    fontSize: 12 * fs,
                    fontWeight: FontWeight.w500,
                    shadows: shadows,
                  ),
                ),
              ],
            ),
          ),
        if (showAddressRow)
          Padding(
            padding: EdgeInsets.only(bottom: 2 * s),
            child: Text(
              cleanAddress,
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: 12 * fs,
                fontWeight: FontWeight.w600,
                height: 1.3,
                shadows: shadows,
              ),
            ),
          ),
        if (telemetryItems.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: 2 * s),
            child: Text(
              telemetryItems.join(' • '),
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFFE2E8F0),
                fontSize: 10.8 * fs,
                fontWeight: FontWeight.w400,
                height: 1.28,
                shadows: shadows,
              ),
            ),
          ),
        if (showProjectBadge || showInspectorRow)
          Padding(
            padding: EdgeInsets.only(bottom: 2 * s),
            child: Text(
              [
                if (showProjectBadge) cleanProject,
                if (showInspectorRow) cleanInspector,
              ].join(' · '),
              textAlign: textAlign,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFFBAE6FD),
                fontSize: 10.5 * fs,
                fontWeight: FontWeight.w500,
                shadows: shadows,
              ),
            ),
          ),
        if (showNoteRow)
          Padding(
            padding: EdgeInsets.only(bottom: 2 * s),
            child: Text(
              '“$cleanNote”',
              textAlign: textAlign,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFF7DD3FC),
                fontSize: 11 * fs,
                fontStyle: FontStyle.italic,
                shadows: shadows,
              ),
            ),
          ),
        if (showHashRow) _buildHashBadge(cleanHash, s, fs, shadows),
      ],
    );
  }

  /// Style 2: Kỹ thuật (Telemetry)
  Widget _buildTelemetryStyle({
    required double s,
    required double fs,
    required Color accentColor,
    required List<Shadow> shadows,
    required TextAlign textAlign,
    required CrossAxisAlignment crossAlign,
    required String timeStr,
    required List<String> telemetryItems,
    required String cleanAddress,
    required String cleanProject,
    required String cleanInspector,
    required String cleanNote,
    required String cleanHash,
    required bool showProjectBadge,
    required bool showInspectorRow,
    required bool showAddressRow,
    required bool showNoteRow,
    required bool showHashRow,
  }) {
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

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: crossAlign,
      children: [
        if ((settings.showAppName && settings.appName.trim().isNotEmpty) ||
            showProjectBadge)
          Padding(
            padding: EdgeInsets.only(bottom: 4 * s),
            child: Wrap(
              spacing: 6 * s,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: rightAligned ? WrapAlignment.end : WrapAlignment.start,
              children: [
                if (settings.showAppName && settings.appName.trim().isNotEmpty)
                  _buildBrandBadge(s, fs, shadows),
                if (showProjectBadge) _buildProjectPill(cleanProject, s, fs),
              ],
            ),
          ),
        if (settings.showDateTime)
          Padding(
            padding: EdgeInsets.only(bottom: 4 * s),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment:
                  rightAligned ? Alignment.centerRight : Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    timeStr,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 26 * fs,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                      height: 1.05,
                      fontFeatures: const [ui.FontFeature.tabularFigures()],
                      shadows: shadows,
                    ),
                  ),
                  SizedBox(width: 8 * s),
                  Container(
                    width: 2.5 * s,
                    height: 24 * fs,
                    decoration: BoxDecoration(
                      color: accentColor,
                      borderRadius: BorderRadius.circular(1.5 * s),
                    ),
                  ),
                  SizedBox(width: 8 * s),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: crossAlign,
                    children: [
                      Text(
                        settings.showWeekday
                            ? '$dashDate ($dayShort)'
                            : dashDate,
                        textAlign: textAlign,
                        style: TextStyle(
                          color: const Color(0xFFF8FAFC),
                          fontSize: 11.2 * fs,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'monospace',
                          shadows: shadows,
                        ),
                      ),
                      Text(
                        gnssLine,
                        textAlign: textAlign,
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
                ],
              ),
            ),
          ),
        if (telemetryItems.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: 3 * s),
            child: Text(
              telemetryItems.join(' | '),
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFFF1F5F9),
                fontSize: 10.8 * fs,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w500,
                height: 1.32,
                shadows: shadows,
              ),
            ),
          ),
        if (showAddressRow)
          Padding(
            padding: EdgeInsets.only(bottom: 2.5 * s),
            child: Text(
              cleanAddress,
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: 11.8 * fs,
                fontWeight: FontWeight.w600,
                height: 1.3,
                shadows: shadows,
              ),
            ),
          ),
        if (showInspectorRow)
          Padding(
            padding: EdgeInsets.only(bottom: 2.5 * s),
            child: Text(
              'NV: $cleanInspector',
              textAlign: textAlign,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFFBAE6FD),
                fontSize: 10.6 * fs,
                fontFamily: 'monospace',
                shadows: shadows,
              ),
            ),
          ),
        if (showNoteRow)
          Padding(
            padding: EdgeInsets.only(bottom: 2.5 * s),
            child: Text(
              'NOTE: $cleanNote',
              textAlign: textAlign,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFF7DD3FC),
                fontSize: 10.8 * fs,
                fontStyle: FontStyle.italic,
                shadows: shadows,
              ),
            ),
          ),
        if (showHashRow) _buildHashBadge(cleanHash, s, fs, shadows),
      ],
    );
  }

  /// Style 3: Nghiệm thu (Field Card)
  Widget _buildFieldCardStyle({
    required double s,
    required double fs,
    required Color accentColor,
    required List<Shadow> shadows,
    required TextAlign textAlign,
    required CrossAxisAlignment crossAlign,
    required String timeStr,
    required List<String> telemetryItems,
    required String cleanAddress,
    required String cleanProject,
    required String cleanInspector,
    required String cleanNote,
    required String cleanHash,
    required bool showProjectBadge,
    required bool showInspectorRow,
    required bool showAddressRow,
    required bool showNoteRow,
    required bool showHashRow,
  }) {
    final dateStr = FulookWatermarkFormatter.formatEditorialDate(timestamp);
    final weekdayStr = FulookWatermarkFormatter.weekdayVi(timestamp);
    final subParts = <String>[
      if (settings.showWeekday) weekdayStr,
      if (showInspectorRow) cleanInspector,
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: crossAlign,
      children: [
        if (showProjectBadge || (settings.showAppName && settings.appName.trim().isNotEmpty))
          Padding(
            padding: EdgeInsets.only(bottom: 5 * s),
            child: Wrap(
              spacing: 6 * s,
              runSpacing: 4 * s,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: rightAligned ? WrapAlignment.end : WrapAlignment.start,
              children: [
                if (showProjectBadge) _buildProjectPill(cleanProject, s, fs),
                if (settings.showAppName && settings.appName.trim().isNotEmpty)
                  _buildBrandBadge(s, fs, shadows),
              ],
            ),
          ),
        if (settings.showDateTime)
          Padding(
            padding: EdgeInsets.only(bottom: 4 * s),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment:
                  rightAligned ? Alignment.centerRight : Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    timeStr,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 32 * fs,
                      fontWeight: FontWeight.w300,
                      height: 1.0,
                      fontFeatures: const [ui.FontFeature.tabularFigures()],
                      shadows: shadows,
                    ),
                  ),
                  SizedBox(width: 9 * s),
                  Container(
                    width: 2.5 * s,
                    height: 26 * fs,
                    decoration: BoxDecoration(
                      color: accentColor,
                      borderRadius: BorderRadius.circular(2 * s),
                    ),
                  ),
                  SizedBox(width: 9 * s),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: crossAlign,
                    children: [
                      Text(
                        dateStr,
                        textAlign: textAlign,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12 * fs,
                          fontWeight: FontWeight.w600,
                          shadows: shadows,
                        ),
                      ),
                      if (subParts.isNotEmpty)
                        Text(
                          subParts.join(' · '),
                          textAlign: textAlign,
                          style: TextStyle(
                            color: const Color(0xFFE2E8F0),
                            fontSize: 11 * fs,
                            fontWeight: FontWeight.w400,
                            shadows: shadows,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (!settings.showDateTime && showInspectorRow)
          Padding(
            padding: EdgeInsets.only(bottom: 3 * s),
            child: Text(
              'Kiểm định: $cleanInspector',
              textAlign: textAlign,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFFBAE6FD),
                fontSize: 11 * fs,
                fontWeight: FontWeight.w600,
                shadows: shadows,
              ),
            ),
          ),
        if (showAddressRow)
          Padding(
            padding: EdgeInsets.only(bottom: 3 * s),
            child: Text(
              cleanAddress,
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: 12 * fs,
                fontWeight: FontWeight.w600,
                height: 1.3,
                shadows: shadows,
              ),
            ),
          ),
        if (telemetryItems.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: 3 * s),
            child: Text(
              telemetryItems.join(' • '),
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFFE2E8F0),
                fontSize: 11 * fs,
                fontWeight: FontWeight.w500,
                height: 1.3,
                shadows: shadows,
              ),
            ),
          ),
        if (showNoteRow)
          Padding(
            padding: EdgeInsets.only(bottom: 3 * s),
            child: Text(
              '“$cleanNote”',
              textAlign: textAlign,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFF7DD3FC),
                fontSize: 11.2 * fs,
                fontStyle: FontStyle.italic,
                shadows: shadows,
              ),
            ),
          ),
        if (showHashRow) _buildHashBadge(cleanHash, s, fs, shadows),
      ],
    );
  }

  /// Style 4: Bản đồ mini (Offline Vector)
  Widget _buildMiniMapStyle({
    required double s,
    required double fs,
    required Color accentColor,
    required List<Shadow> shadows,
    required TextAlign textAlign,
    required CrossAxisAlignment crossAlign,
    required String timeStr,
    required List<String> telemetryItems,
    required String cleanAddress,
    required String cleanProject,
    required String cleanInspector,
    required String cleanNote,
    required String cleanHash,
    required bool showProjectBadge,
    required bool showInspectorRow,
    required bool showAddressRow,
    required bool showNoteRow,
    required bool showHashRow,
  }) {
    final shortDate = FulookWatermarkFormatter.formatShortDate(timestamp);
    final dayShort = FulookWatermarkFormatter.weekdayVi(timestamp, short: true);
    final mapSize = 64.0 * s;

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

    final infoColumn = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: crossAlign,
      children: [
        if ((settings.showAppName && settings.appName.trim().isNotEmpty) ||
            showProjectBadge)
          Padding(
            padding: EdgeInsets.only(bottom: 3 * s),
            child: Wrap(
              spacing: 5 * s,
              runSpacing: 3 * s,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: rightAligned ? WrapAlignment.end : WrapAlignment.start,
              children: [
                if (settings.showAppName && settings.appName.trim().isNotEmpty)
                  _buildBrandBadge(s, fs, shadows),
                if (showProjectBadge) _buildProjectPill(cleanProject, s, fs),
              ],
            ),
          ),
        if (settings.showDateTime)
          Padding(
            padding: EdgeInsets.only(bottom: 3 * s),
            child: Wrap(
              spacing: 7 * s,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: rightAligned ? WrapAlignment.end : WrapAlignment.start,
              children: [
                Text(
                  timeStr,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 26 * fs,
                    fontWeight: FontWeight.w400,
                    height: 1.0,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                    shadows: shadows,
                  ),
                ),
                Text(
                  settings.showWeekday ? '$shortDate · $dayShort' : shortDate,
                  style: TextStyle(
                    color: const Color(0xFFE2E8F0),
                    fontSize: 11.2 * fs,
                    fontWeight: FontWeight.w500,
                    shadows: shadows,
                  ),
                ),
              ],
            ),
          ),
        if (showAddressRow)
          Padding(
            padding: EdgeInsets.only(bottom: 2 * s),
            child: Text(
              cleanAddress,
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: 11.6 * fs,
                fontWeight: FontWeight.w600,
                height: 1.28,
                shadows: shadows,
              ),
            ),
          ),
        if (telemetryItems.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: 2 * s),
            child: Text(
              telemetryItems.join(' • '),
              textAlign: textAlign,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFFE2E8F0),
                fontSize: 10.6 * fs,
                height: 1.26,
                shadows: shadows,
              ),
            ),
          ),
        if (showInspectorRow)
          Padding(
            padding: EdgeInsets.only(bottom: 2 * s),
            child: Text(
              'Người chụp: $cleanInspector',
              textAlign: textAlign,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFFBAE6FD),
                fontSize: 10.4 * fs,
                shadows: shadows,
              ),
            ),
          ),
        if (showNoteRow)
          Padding(
            padding: EdgeInsets.only(bottom: 2 * s),
            child: Text(
              '“$cleanNote”',
              textAlign: textAlign,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: const Color(0xFF7DD3FC),
                fontSize: 10.8 * fs,
                fontStyle: FontStyle.italic,
                shadows: shadows,
              ),
            ),
          ),
        if (showHashRow) _buildHashBadge(cleanHash, s, fs, shadows),
      ],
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
}

/// Offline vector mini-map painter shared in spirit with WatermarkService Canvas.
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
  bool shouldRepaint(covariant _MiniVectorMapPainter oldDelegate) {
    return oldDelegate.latitude != latitude ||
        oldDelegate.longitude != longitude ||
        oldDelegate.accentColor != accentColor;
  }
}

/// Shared pure-Canvas offline vector mini-map renderer used by both
/// [FulookWatermarkWidget] (Style 4) and [WatermarkService] (Skia burn-in).
void paintOfflineMiniVectorMap({
  required Canvas canvas,
  required Rect rect,
  required double latitude,
  required double longitude,
  required Color accentColor,
}) {
  final w = rect.width;
  final h = rect.height;
  final cx = rect.left + w / 2.0;

  canvas.save();
  canvas.translate(rect.left, rect.top);

  // Soft daylight map ground
  canvas.drawRect(
    Rect.fromLTWH(0, 0, w, h),
    Paint()..color = const Color(0xFFE3F2FD),
  );

  // Deterministic subtle street/river shift derived from GPS decimals
  final safeLat = latitude.isFinite ? latitude : 21.0361;
  final safeLng = longitude.isFinite ? longitude : 105.7908;
  final phaseX = ((safeLng * 1000.0) % 1.0) - 0.5;
  final phaseY = ((safeLat * 1000.0) % 1.0) - 0.5;

  // Soft green park block
  final parkRect = RRect.fromRectAndRadius(
    Rect.fromLTWH(w * 0.58, h * 0.10, w * 0.32, h * 0.28),
    Radius.circular(w * 0.06),
  );
  canvas.drawRRect(parkRect, Paint()..color = const Color(0xFFC8E6C9));

  // Soft river curve
  final riverPath = Path()
    ..moveTo(-w * 0.05, h * (0.76 + phaseY * 0.08))
    ..quadraticBezierTo(w * 0.45, h * 0.56, w * 1.05, h * (0.82 - phaseY * 0.08));
  canvas.drawPath(
    riverPath,
    Paint()
      ..color = const Color(0xFFBAE6FD)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(3.0, w * 0.09)
      ..strokeCap = StrokeCap.round,
  );

  // Subtle vector grid
  final gridPaint = Paint()
    ..color = const Color(0x220284C7)
    ..strokeWidth = math.max(0.6, w * 0.012);
  for (final frac in [0.25, 0.5, 0.75]) {
    canvas.drawLine(Offset(w * frac, 0), Offset(w * frac, h), gridPaint);
    canvas.drawLine(Offset(0, h * frac), Offset(w, h * frac), gridPaint);
  }

  // Primary & secondary road vectors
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

  // GNSS accuracy halo + crisp center pin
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
    Paint()..color = const Color(0xFF0EA5E9),
  );

  // Subtle corner compass tick
  final northDot = Offset(cx - rect.left, h * 0.12);
  canvas.drawCircle(
    northDot,
    math.max(1.2, w * 0.025),
    Paint()..color = const Color(0xFF0284C7),
  );

  canvas.restore();
}
