import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Screen 5: Trung tâm Offline & Vệ tinh GNSS.
/// Displays 100% Offline mode toggle, live animated GNSS radar skyplot wired
/// to real hardware satellite callbacks, built-in Vietnam 63-province & EGM96
/// offline database statuses, and local storage usage telemetry.
class OfflineHubScreen extends StatefulWidget {
  const OfflineHubScreen({super.key});

  @override
  State<OfflineHubScreen> createState() => _OfflineHubScreenState();
}

class _OfflineHubScreenState extends State<OfflineHubScreen>
    with SingleTickerProviderStateMixin {
  final SettingsController _settingsController = SettingsController.instance;
  final LocationService _locationService = LocationService.instance;

  late final AnimationController _radarController;

  StreamSubscription<GnssSnapshot>? _gnssSub;
  StreamSubscription<Position>? _positionSub;
  StreamSubscription<GpsStatus>? _statusSub;

  GnssSnapshot _gnss = const GnssSnapshot();
  Position? _position;
  GpsStatus _gpsStatus = GpsStatus.searching;

  StorageStats? _storageStats;
  bool _loadingStorage = true;

  @override
  void initState() {
    super.initState();
    _radarController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4500),
    )..repeat();

    _settingsController.addListener(_onSettingsChanged);

    _gnss = _locationService.currentGnss;
    _position = _locationService.currentPosition;
    _gpsStatus = _locationService.gpsStatus;

    _locationService.startGnssMonitoring();

    _gnssSub = _locationService.gnssStream.listen((snapshot) {
      if (mounted) {
        setState(() => _gnss = snapshot);
      }
    });

    _positionSub = _locationService.positionStream.listen((pos) {
      if (mounted) {
        setState(() => _position = pos);
      }
    });

    _statusSub = _locationService.statusStream.listen((status) {
      if (mounted) {
        setState(() => _gpsStatus = status);
      }
    });

    _loadStorageStats();
  }

  @override
  void dispose() {
    _gnssSub?.cancel();
    _positionSub?.cancel();
    _statusSub?.cancel();
    _settingsController.removeListener(_onSettingsChanged);
    _radarController.dispose();
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) {
      setState(() {});
    }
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

  String _formatStorageSize(int bytes) {
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) {
      return '${(mb / 1024).toStringAsFixed(2)} GB';
    }
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final settings = _settingsController.settings;
    final safePadding = MediaQuery.paddingOf(context);
    final bottomPad = math.max(safePadding.bottom, 16.0) + 16.0;

    return Scaffold(
      backgroundColor: c.bgElevated,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildHeader(c),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(16, 14, 16, bottomPad),
                    children: [
                      _buildOfflineBannerCard(c, settings),
                      const SizedBox(height: 14),
                      _buildGnssRadarCard(c),
                      const SizedBox(height: 18),
                      _buildSectionLabel(c, 'CƠ SỞ DỮ LIỆU TÍCH HỢP OFFLINE'),
                      const SizedBox(height: 8),
                      _buildOfflineDatabaseCard(c),
                      const SizedBox(height: 18),
                      _buildSectionLabel(c, 'BỘ NHỚ LƯU TRỮ CỤC BỘ'),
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

  Widget _buildHeader(FulookColors c) {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(
          bottom: BorderSide(color: c.hairline, width: 1),
        ),
      ),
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

  // =========================================================================
  // CARD 1: 100% OFFLINE BANNER
  // =========================================================================

  Widget _buildOfflineBannerCard(FulookColors c, SettingsModel settings) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 1),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: c.emeraldTint,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              Icons.airplanemode_active_rounded,
              color: c.emerald,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Chế độ Máy bay / 100% Offline',
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Hoạt động độc lập • Không cần 4G/Wi-Fi',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.emerald,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          FulookIosSwitch(
            value: settings.offlineMode,
            onChanged: (v) {
              _settingsController.updateSettings(offlineMode: v);
            },
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // CARD 2: ANIMATED LIVE GNSS RADAR SKYPLOT (196x196)
  // =========================================================================

  Widget _buildGnssRadarCard(FulookColors c) {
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

    final bool hasRawSatellites = _gnss.totalCount > 0;
    final String accPart =
        (_position != null && _position!.accuracy > 0)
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
      statusPillText = '0/0 • Đang tìm';
      isActiveLock = false;
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 16),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 1),
      ),
      child: Column(
        children: [
          // Top Readout Header (overflow-safe down to 320px)
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Text(
                  'Bầu trời vệ tinh trực tiếp',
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
          const SizedBox(height: 16),

          // 196x196 Animated Radar Skyplot
          Center(
            child: SizedBox(
              width: 196,
              height: 196,
              child: AnimatedBuilder(
                animation: _radarController,
                builder: (context, _) {
                  return CustomPaint(
                    size: const Size(196, 196),
                    painter: _GnssSkyplotPainter(
                      sweepAngleRadians: _radarController.value * 2 * math.pi,
                      satellites: _gnss.satellites,
                      colors: c,
                    ),
                  );
                },
              ),
            ),
          ),

          // Honest fallback caption when indoors / Web with 0 raw GNSS callbacks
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
                    ? 'Hãy bật Dịch vụ vị trí (GPS) để thu tín hiệu vệ tinh GNSS.'
                    : _gpsStatus == GpsStatus.denied
                        ? 'Cấp quyền Vị trí chính xác để hiển thị chòm sao vệ tinh thực.'
                        : 'Chưa nhận tín hiệu GNSS thô (trong nhà hoặc trình duyệt Web). Ra nơi thoáng đãng trên thiết bị Android để quan sát vị trí vệ tinh thực.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: c.ink2,
                  fontSize: 11.5,
                  height: 1.35,
                ),
              ),
            ),
          ],

          const SizedBox(height: 14),

          // Bottom Constellation Legend Row (real live counts)
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 14,
            runSpacing: 8,
            children: [
              _buildLegendChip(
                c,
                color: const Color(0xFF0EA5E9),
                label: 'GPS ($gpsCount)',
              ),
              _buildLegendChip(
                c,
                color: const Color(0xFF10B981),
                label: 'GLONASS ($glonassCount)',
              ),
              _buildLegendChip(
                c,
                color: const Color(0xFFF59E0B),
                label: 'Galileo ($galileoCount)',
              ),
              if (beidouCount > 0)
                _buildLegendChip(
                  c,
                  color: const Color(0xFF8B5CF6),
                  label: 'BeiDou ($beidouCount)',
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLegendChip(
    FulookColors c, {
    required Color color,
    required String label,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
          ),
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

  // =========================================================================
  // CARD 3: OFFLINE VIETNAM DATABASE STATUS
  // =========================================================================

  Widget _buildOfflineDatabaseCard(FulookColors c) {
    return Container(
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _buildDatabaseRow(
            c,
            icon: Icons.map_outlined,
            title: 'CSDL 63 Tỉnh thành Việt Nam',
            subtitle: 'Giải mã địa chỉ không cần mạng • Tích hợp sẵn',
            badgeLabel: 'Đã cài sẵn',
          ),
          Divider(height: 1, thickness: 1, color: c.hairline),
          _buildDatabaseRow(
            c,
            icon: Icons.terrain_rounded,
            title: 'Bảng chuẩn hóa cao độ EGM96',
            subtitle: 'Chuyển đổi WGS84 → Mực nước biển MSL',
            badgeLabel: 'Đã cài sẵn',
          ),
          Divider(height: 1, thickness: 1, color: c.hairline),
          _buildDatabaseRow(
            c,
            icon: Icons.verified_user_outlined,
            title: 'Trình ký số SHA-256 & Xuất PDF Offline',
            subtitle: 'Chống sửa ảnh & xuất báo cáo cục bộ',
            badgeLabel: 'Sẵn sàng',
          ),
        ],
      ),
    );
  }

  Widget _buildDatabaseRow(
    FulookColors c, {
    required IconData icon,
    required String title,
    required String subtitle,
    required String badgeLabel,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: c.skyTint,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, color: c.skyText, size: 18),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.ink2,
                    fontSize: 11.5,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: c.emeraldTint,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              badgeLabel,
              style: TextStyle(
                color: c.emerald,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // CARD 4: REAL LOCAL STORAGE USAGE GAUGE
  // =========================================================================

  Widget _buildLocalStorageCard(FulookColors c) {
    final stats = _storageStats;
    final int totalBytes = stats?.totalBytes ?? 0;
    final int photos = stats?.photoCount ?? 0;
    final int videos = stats?.videoCount ?? 0;

    final String sizeText =
        _loadingStorage ? 'Đang tính...' : _formatStorageSize(totalBytes);
    final String countText = _loadingStorage
        ? 'Đang kiểm tra tệp cục bộ...'
        : '$photos ảnh • $videos video đã lưu trên thiết bị';

    // Gentle visual progress gauge against a 512 MB soft benchmark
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
                      'Dung lượng lưu trữ FULOOK',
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
                      style: TextStyle(
                        color: c.ink2,
                        fontSize: 12,
                      ),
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
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              height: 8,
              width: double.infinity,
              color: c.bgControl,
              alignment: Alignment.centerLeft,
              child: AnimatedFractionallySizedBox(
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
                widthFactor: ratio,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    gradient: LinearGradient(
                      colors: [c.sky, c.skyDeep],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            decoration: BoxDecoration(
              color: c.bgElevated,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.hairline, width: 1),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.shield_outlined,
                    color: c.skyText,
                    size: 16,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Mọi ảnh, mã SHA-256 và báo cáo được lưu trực tiếp trên thiết bị, không tải lên máy chủ ngoài.',
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 11.5,
                      height: 1.38,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// CustomPainter rendering the 196×196 animated GNSS skyplot radar with
/// 0°/30°/60° elevation rings, N/E/S/W crosshairs & cardinal labels,
/// rotating sky-blue radar sweep wedge, and live real satellite polar plot.
class _GnssSkyplotPainter extends CustomPainter {
  final double sweepAngleRadians;
  final List<GnssSatellite> satellites;
  final FulookColors colors;

  const _GnssSkyplotPainter({
    required this.sweepAngleRadians,
    required this.satellites,
    required this.colors,
  });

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
    final radarRect = Rect.fromCircle(center: center, radius: outerRadius);

    // 1. Subtle radar disc fill
    final discPaint = Paint()
      ..color = colors.isDark
          ? const Color(0xFF0E1621)
          : const Color(0xFFF1F7FC);
    canvas.drawCircle(center, outerRadius, discPaint);

    // 2. Rotating sky-blue radar sweep wedge (trailing 65° sector)
    final double leadAngle = sweepAngleRadians - (math.pi / 2);
    const double wedgeSpan = 1.15; // ~66 degrees
    final sweepShader = SweepGradient(
      startAngle: 0.0,
      endAngle: wedgeSpan,
      colors: [
        colors.sky.withValues(alpha: 0.0),
        colors.sky.withValues(alpha: colors.isDark ? 0.24 : 0.20),
      ],
      transform: GradientRotation(leadAngle - wedgeSpan),
    ).createShader(radarRect);

    final sweepPaint = Paint()..shader = sweepShader;
    canvas.drawArc(
      radarRect,
      leadAngle - wedgeSpan,
      wedgeSpan,
      true,
      sweepPaint,
    );

    // Crisp leading radar beam line
    final beamEnd = Offset(
      center.dx + outerRadius * math.cos(leadAngle),
      center.dy + outerRadius * math.sin(leadAngle),
    );
    final beamPaint = Paint()
      ..color = colors.skyDeep.withValues(alpha: 0.72)
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(center, beamEnd, beamPaint);

    // 3. Concentric elevation rings: 0° (outer), 30° (2/3), 60° (1/3)
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..color = colors.isDark
          ? const Color(0x24FFFFFF)
          : const Color(0x220F172A)
      ..strokeWidth = 1.0;

    canvas.drawCircle(center, outerRadius, ringPaint);
    canvas.drawCircle(center, outerRadius * (2 / 3), ringPaint);
    canvas.drawCircle(center, outerRadius * (1 / 3), ringPaint);

    // 4. N/E/S/W crosshairs
    final crossPaint = Paint()
      ..color = colors.isDark
          ? const Color(0x1CFFFFFF)
          : const Color(0x180F172A)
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

    // Subtle elevation degree tags (30°, 60°) along top-right vertical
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

    // 5. Cardinal labels N / E / S / W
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

    // Center zenith dot
    canvas.drawCircle(
      center,
      2.2,
      Paint()..color = colors.skyDeep.withValues(alpha: 0.75),
    );

    // 6. Plot REAL satellites at exact (azimuth, elevation) polar coordinates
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
        // Glowing halo for locked satellites used in position fix
        canvas.drawCircle(
          pt,
          7.0,
          Paint()..color = dotColor.withValues(alpha: 0.24),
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
        // Tracked but not currently in fix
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
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: weight,
        ),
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
    return oldDelegate.sweepAngleRadians != sweepAngleRadians ||
        oldDelegate.satellites != satellites ||
        oldDelegate.colors != colors;
  }
}
