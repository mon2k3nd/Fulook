import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Screen 5: Trung tâm Offline & Vệ tinh GNSS.
/// Displays live static GNSS skyplot (updating only when satellite snapshots
/// arrive), real GPS accuracy/coordinates, offline DB summary, and local storage stats.
class OfflineHubScreen extends StatefulWidget {
  const OfflineHubScreen({super.key});

  @override
  State<OfflineHubScreen> createState() => _OfflineHubScreenState();
}

class _OfflineHubScreenState extends State<OfflineHubScreen> {
  final LocationService _locationService = LocationService.instance;
  final SettingsController _settingsController = SettingsController.instance;

  StreamSubscription<GnssSnapshot>? _gnssSub;
  StreamSubscription<Position>? _positionSub;
  StreamSubscription<GpsStatus>? _statusSub;

  GnssSnapshot _gnss = const GnssSnapshot();
  Position? _position;
  GpsStatus _gpsStatus = GpsStatus.searching;
  StorageStats? _storageStats;
  bool _loadingStorage = true;
  bool _isRefreshingLocation = false;

  @override
  void initState() {
    super.initState();
    _gnss = _locationService.currentGnss;
    _position = _locationService.currentPosition;
    _gpsStatus = _locationService.gpsStatus;

    _locationService.startGnssMonitoring();

    _gnssSub = _locationService.gnssStream.listen((snapshot) {
      if (mounted) setState(() => _gnss = snapshot);
    });
    _positionSub = _locationService.positionStream.listen((pos) {
      if (mounted) setState(() => _position = pos);
    });
    _statusSub = _locationService.statusStream.listen((status) {
      if (mounted) setState(() => _gpsStatus = status);
    });

    _loadStorageStats();
  }

  @override
  void dispose() {
    _gnssSub?.cancel();
    _positionSub?.cancel();
    _statusSub?.cancel();
    super.dispose();
  }

  Future<void> _loadStorageStats() async {
    try {
      final stats = await StorageService.instance.getLocalStorageStats();
      if (mounted) {
        setState(() {
          _storageStats = stats;
          _loadingStorage = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _storageStats = const StorageStats(
            totalBytes: 0,
            photoCount: 0,
            videoCount: 0,
          );
          _loadingStorage = false;
        });
      }
    }
  }

  Future<void> _refreshLocation() async {
    if (_isRefreshingLocation) return;
    HapticFeedback.selectionClick();
    setState(() => _isRefreshingLocation = true);
    try {
      await _locationService.refreshLocationNow();
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() {
          _gnss = _locationService.currentGnss;
          _position = _locationService.currentPosition;
          _gpsStatus = _locationService.gpsStatus;
          _isRefreshingLocation = false;
        });
      }
    }
  }

  String _formatStorageSize(int bytes) {
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final safePadding = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final isCompactBar = size.height < 460;
    final bottomPad = math.max(safePadding.bottom, 16.0) + 16.0;

    return Scaffold(
      backgroundColor: c.bgChrome,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildHeader(c, compact: isCompactBar),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad),
                    children: [
                      _buildGnssSkyplotCard(c),
                      const SizedBox(height: 14),
                      _buildOfflineSupportNote(c),
                      const SizedBox(height: 18),
                      _buildSectionLabel(c, 'LƯU TRỮ CỤC BỘ'),
                      const SizedBox(height: 8),
                      _buildLocalStorageCard(c),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(FulookColors c, {bool compact = false}) {
    return Container(
      height: compact ? 44 : 48,
      color: c.bgChrome,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          SizedBox(
            width: 40,
            height: 40,
            child: IconButton(
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pop();
              },
              tooltip: 'Quay lại',
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.arrow_back_ios_new_rounded,
                color: c.ink,
                size: 19,
              ),
            ),
          ),
          Expanded(
            child: Text(
              'Trung tâm Offline & Vệ tinh GNSS',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink,
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.1,
              ),
            ),
          ),
          const SizedBox(width: 40),
        ],
      ),
    );
  }

  Widget _buildSectionLabel(FulookColors c, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title,
        style: TextStyle(
          color: c.muted,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
        ),
      ),
    );
  }

  Widget _buildGnssSkyplotCard(FulookColors c) {
    int gpsCount = 0;
    int glonassCount = 0;
    int galileoCount = 0;
    int beidouCount = 0;

    for (final sat in _gnss.satellites) {
      switch (sat.constellation.toLowerCase()) {
        case 'gps':
          gpsCount++;
          break;
        case 'glonass':
          glonassCount++;
          break;
        case 'galileo':
          galileoCount++;
          break;
        case 'beidou':
          beidouCount++;
          break;
      }
    }

    final hasRawSatellites = _gnss.totalCount > 0;
    final accPart = (_position != null && _position!.accuracy > 0)
        ? ' • ±${_position!.accuracy.round()}m'
        : '';

    final String statusPillText;
    final bool isActiveLock;
    if (hasRawSatellites) {
      statusPillText = '${_gnss.usedCount}/${_gnss.totalCount} Khóa$accPart';
      isActiveLock = _gnss.usedCount > 0;
    } else if (_gpsStatus == GpsStatus.locked && _position != null) {
      statusPillText = 'Đã khóa GPS$accPart';
      isActiveLock = true;
    } else if (_gpsStatus == GpsStatus.disabled) {
      statusPillText = 'GPS đang tắt';
      isActiveLock = false;
    } else if (_gpsStatus == GpsStatus.denied) {
      statusPillText = 'Chưa cấp quyền';
      isActiveLock = false;
    } else {
      statusPillText = 'Đang tìm vệ tinh';
      isActiveLock = false;
    }

    final coordPreview = _position != null
        ? LocationService.formatCoordinatesWithFormat(
            _position!,
            _settingsController.settings.coordinateFormat,
          )
        : null;
    final accText = (_position != null && _position!.accuracy > 0)
        ? '±${_position!.accuracy.round()}m'
        : '--';
    final altText = LocationService.formatAltitude(_position);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 16),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 1),
      ),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Text(
                  'Bầu trời vệ tinh GNSS',
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isActiveLock ? c.emeraldTint : c.skyTint,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    statusPillText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isActiveLock ? c.emerald : c.skyText,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (coordPreview != null) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                coordPreview,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.ink2,
                  fontSize: 12,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _telemetryPill(c, label: 'Sai số', value: accText),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _telemetryPill(c, label: 'Cao độ MSL', value: altText),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Center(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final skySize = math.min(
                  188.0,
                  math.max(120.0, constraints.maxWidth),
                );
                return SizedBox(
                  width: skySize,
                  height: skySize,
                  child: CustomPaint(
                    size: Size(skySize, skySize),
                    painter: _GnssSkyplotPainter(
                      satellites: _gnss.satellites,
                      colors: c,
                    ),
                  ),
                );
              },
            ),
          ),
          if (!hasRawSatellites) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: c.bgElevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.hairline, width: 1),
              ),
              child: Text(
                _gpsStatus == GpsStatus.disabled
                    ? 'Bật Dịch vụ vị trí (GPS) để thu tín hiệu vệ tinh.'
                    : _gpsStatus == GpsStatus.denied
                    ? 'Cấp quyền Vị trí để hiển thị vệ tinh thực.'
                    : 'Chưa nhận tín hiệu GNSS thô (trong nhà hoặc Web). Ra nơi thoáng trên Android để xem vị trí vệ tinh.',
                textAlign: TextAlign.center,
                style: TextStyle(color: c.ink2, fontSize: 11.5, height: 1.35),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 14,
            runSpacing: 6,
            children: [
              _legendChip(c, const Color(0xFF0EA5E9), 'GPS ($gpsCount)'),
              _legendChip(
                c,
                const Color(0xFF10B981),
                'GLONASS ($glonassCount)',
              ),
              _legendChip(
                c,
                const Color(0xFFF59E0B),
                'Galileo ($galileoCount)',
              ),
              if (beidouCount > 0)
                _legendChip(
                  c,
                  const Color(0xFF8B5CF6),
                  'BeiDou ($beidouCount)',
                ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _isRefreshingLocation ? null : _refreshLocation,
              style: OutlinedButton.styleFrom(
                foregroundColor: c.skyText,
                side: BorderSide(color: c.hairline, width: 1),
                backgroundColor: c.bgElevated,
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
              ),
              icon: _isRefreshingLocation
                  ? SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.skyDeep,
                      ),
                    )
                  : Icon(Icons.my_location_rounded, size: 17, color: c.skyText),
              label: Text(
                _isRefreshingLocation
                    ? 'Đang làm mới định vị...'
                    : 'Làm mới định vị',
                style: TextStyle(
                  color: c.skyText,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _telemetryPill(
    FulookColors c, {
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: c.bgElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.hairline, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c.muted,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c.ink,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }

  Widget _legendChip(FulookColors c, Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            color: c.ink2,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _buildOfflineSupportNote(FulookColors c) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.hairline, width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.offline_pin_outlined, color: c.skyText, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Hỗ trợ tra cứu 63 tỉnh thành Việt Nam, chuẩn hóa cao độ EGM96, ký số SHA-256 và xuất PDF hoàn toàn ngoại tuyến.',
              style: TextStyle(color: c.ink2, fontSize: 12, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalStorageCard(FulookColors c) {
    final stats = _storageStats;
    final totalBytes = stats?.totalBytes ?? 0;
    final photos = stats?.photoCount ?? 0;
    final videos = stats?.videoCount ?? 0;

    final sizeText = _loadingStorage
        ? 'Đang tính...'
        : _formatStorageSize(totalBytes);
    final countText = _loadingStorage
        ? 'Đang kiểm tra tệp cục bộ...'
        : '$photos ảnh • $videos video đã lưu trên máy';

    const double softCapBytes = 512 * 1024 * 1024;
    final double ratio = totalBytes <= 0
        ? 0.0
        : (totalBytes / softCapBytes).clamp(0.04, 1.0);

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Dung lượng tệp FULOOK',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      countText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.ink2, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                sizeText,
                style: TextStyle(
                  color: c.skyText,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              height: 7,
              width: double.infinity,
              color: c.bgControl,
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: ratio,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    color: c.skyDeep,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Static crisp GNSS skyplot painter — repaints only when satellites or theme change.
class _GnssSkyplotPainter extends CustomPainter {
  final List<GnssSatellite> satellites;
  final FulookColors colors;

  const _GnssSkyplotPainter({required this.satellites, required this.colors});

  static Color _constellationColor(String constellation) {
    switch (constellation.toLowerCase()) {
      case 'gps':
        return const Color(0xFF0EA5E9);
      case 'glonass':
        return const Color(0xFF10B981);
      case 'galileo':
        return const Color(0xFFF59E0B);
      case 'beidou':
        return const Color(0xFF8B5CF6);
      default:
        return const Color(0xFF64748B);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = (math.min(size.width, size.height) / 2) - 16.0;

    final discPaint = Paint()
      ..color = colors.isDark
          ? const Color(0xFF0E1621)
          : const Color(0xFFF1F7FC);
    canvas.drawCircle(center, outerRadius, discPaint);

    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..color = colors.isDark
          ? const Color(0x28FFFFFF)
          : const Color(0x240F172A)
      ..strokeWidth = 1.0;

    canvas.drawCircle(center, outerRadius, ringPaint);
    canvas.drawCircle(center, outerRadius * (2 / 3), ringPaint);
    canvas.drawCircle(center, outerRadius * (1 / 3), ringPaint);

    final crossPaint = Paint()
      ..color = colors.isDark
          ? const Color(0x1EFFFFFF)
          : const Color(0x1A0F172A)
      ..strokeWidth = 0.9;
    canvas.drawLine(
      Offset(center.dx - outerRadius, center.dy),
      Offset(center.dx + outerRadius, center.dy),
      crossPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - outerRadius),
      Offset(center.dx, center.dy + outerRadius),
      crossPaint,
    );

    _drawLabel(
      canvas,
      '60°',
      Offset(center.dx + 12, center.dy - outerRadius * (1 / 3)),
      colors.muted.withValues(alpha: 0.75),
      8.5,
      FontWeight.w500,
    );
    _drawLabel(
      canvas,
      '30°',
      Offset(center.dx + 12, center.dy - outerRadius * (2 / 3)),
      colors.muted.withValues(alpha: 0.75),
      8.5,
      FontWeight.w500,
    );

    final labelOffset = outerRadius + 9.5;
    _drawLabel(
      canvas,
      'N',
      Offset(center.dx, center.dy - labelOffset),
      colors.skyText,
      10.5,
      FontWeight.w700,
    );
    _drawLabel(
      canvas,
      'E',
      Offset(center.dx + labelOffset, center.dy),
      colors.muted,
      10,
      FontWeight.w600,
    );
    _drawLabel(
      canvas,
      'S',
      Offset(center.dx, center.dy + labelOffset),
      colors.muted,
      10,
      FontWeight.w600,
    );
    _drawLabel(
      canvas,
      'W',
      Offset(center.dx - labelOffset, center.dy),
      colors.muted,
      10,
      FontWeight.w600,
    );

    canvas.drawCircle(
      center,
      2.2,
      Paint()..color = colors.skyDeep.withValues(alpha: 0.75),
    );

    for (final sat in satellites) {
      if (!sat.azimuth.isFinite || !sat.elevation.isFinite) continue;
      final el = sat.elevation.clamp(0.0, 90.0);
      final r = outerRadius * (1.0 - (el / 90.0));
      final rad = (sat.azimuth - 90.0) * math.pi / 180.0;
      final pt = Offset(
        center.dx + r * math.cos(rad),
        center.dy + r * math.sin(rad),
      );
      final dotColor = _constellationColor(sat.constellation);

      if (sat.usedInFix) {
        canvas.drawCircle(
          pt,
          6.5,
          Paint()..color = dotColor.withValues(alpha: 0.22),
        );
        canvas.drawCircle(pt, 4.0, Paint()..color = dotColor);
        canvas.drawCircle(
          pt,
          4.0,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = colors.bgCard
            ..strokeWidth = 1.2,
        );
      } else {
        canvas.drawCircle(
          pt,
          3.2,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = dotColor.withValues(alpha: 0.7)
            ..strokeWidth = 1.5,
        );
      }
    }
  }

  void _drawLabel(
    Canvas canvas,
    String text,
    Offset center,
    Color color,
    double fontSize,
    FontWeight weight,
  ) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: color, fontSize: fontSize, fontWeight: weight),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(center.dx - tp.width / 2, center.dy - tp.height / 2),
    );
  }

  @override
  bool shouldRepaint(covariant _GnssSkyplotPainter oldDelegate) {
    return oldDelegate.colors != colors ||
        !listEquals(oldDelegate.satellites, satellites);
  }
}
