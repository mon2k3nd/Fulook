import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Screen 6: Cài đặt (FULOOK Offline Pro calm Soft Daylight / White / Dark UI).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  final SettingsController _controller = SettingsController.instance;
  final LocationService _locationService = LocationService.instance;

  StreamSubscription<GpsStatus>? _gpsStatusSub;
  StreamSubscription<Position>? _positionSub;
  StreamSubscription<GnssSnapshot>? _gnssSub;

  GpsStatus _gpsStatus = GpsStatus.searching;
  Position? _currentPosition;
  GnssSnapshot _currentGnss = const GnssSnapshot();
  bool _isRequestingPermission = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onSettingsChanged);

    _gpsStatus = _locationService.gpsStatus;
    _currentPosition = _locationService.currentPosition;
    _currentGnss = _locationService.currentGnss;

    _gpsStatusSub = _locationService.statusStream.listen((status) {
      if (mounted) {
        setState(() => _gpsStatus = status);
      }
    });

    _positionSub = _locationService.positionStream.listen((pos) {
      if (mounted) {
        setState(() => _currentPosition = pos);
      }
    });

    _gnssSub = _locationService.gnssStream.listen((gnss) {
      if (mounted) {
        setState(() => _currentGnss = gnss);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gpsStatusSub?.cancel();
    _positionSub?.cancel();
    _gnssSub?.cancel();
    _controller.removeListener(_onSettingsChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshGpsAfterSettingsReturn();
    }
  }

  Future<void> _refreshGpsAfterSettingsReturn() async {
    await _locationService.checkAndRequestPermission();
    if (mounted) {
      setState(() {
        _gpsStatus = _locationService.gpsStatus;
        _currentPosition = _locationService.currentPosition;
      });
    }
  }

  void _onSettingsChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _openOfflineHub() {
    HapticFeedback.lightImpact();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const OfflineHubScreen(),
      ),
    );
  }

  void _openStampStudio() {
    HapticFeedback.lightImpact();
    Navigator.of(context).push(
      PageRouteBuilder<bool>(
        transitionDuration: const Duration(milliseconds: 340),
        reverseTransitionDuration: const Duration(milliseconds: 280),
        pageBuilder: (_, _, _) => const StampStudioScreen(),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 1),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          );
        },
      ),
    );
  }

  void _cycleCoordinateFormat() {
    HapticFeedback.selectionClick();
    _controller.updateSettings(
      coordinateFormat: _controller.settings.coordinateFormat.next,
    );
  }

  Future<void> _handleEnableGps() async {
    HapticFeedback.lightImpact();
    if (kIsWeb) {
      final granted = await _locationService.checkAndRequestPermission();
      if (!granted && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Vui lòng bật dịch vụ vị trí trong cài đặt trình duyệt.',
            ),
            duration: Duration(seconds: 2),
          ),
        );
      }
      return;
    }
    await _locationService.openLocationSettings();
  }

  Future<void> _handleGrantPermission() async {
    if (_isRequestingPermission) return;
    HapticFeedback.lightImpact();
    setState(() => _isRequestingPermission = true);
    try {
      final granted = await _locationService.checkAndRequestPermission();
      if (!granted) {
        if (!kIsWeb) {
          await _locationService.openAppSettings();
        } else if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Vui lòng cho phép quyền truy cập vị trí trên trình duyệt.',
              ),
              duration: Duration(seconds: 2),
            ),
          );
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _gpsStatus = _locationService.gpsStatus;
          _currentPosition = _locationService.currentPosition;
          _isRequestingPermission = false;
        });
      }
    }
  }

  String _buildGnssHeroSubtitle() {
    if (_currentGnss.totalCount > 0) {
      return '${_currentGnss.usedCount}/${_currentGnss.totalCount} vệ tinh • 63 tỉnh thành Offline';
    }
    switch (_gpsStatus) {
      case GpsStatus.locked:
        final acc = (_currentPosition != null && _currentPosition!.accuracy > 0)
            ? ' (±${_currentPosition!.accuracy.round()}m)'
            : '';
        return 'GPS đã khóa$acc • 63 tỉnh thành Offline';
      case GpsStatus.searching:
        return 'Đang định vị vệ tinh • 63 tỉnh thành Offline';
      case GpsStatus.disabled:
        return 'GPS đang tắt • 63 tỉnh thành Offline';
      case GpsStatus.denied:
        return 'Chưa cấp quyền vị trí • 63 tỉnh thành Offline';
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final settings = _controller.settings;
    final safePadding = MediaQuery.paddingOf(context);
    final bottomPad = math.max(safePadding.bottom, 16.0) + 18.0;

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
                      // 1. Top Hero Entry Card -> Offline & GNSS Hub
                      _buildOfflineHubHeroCard(c),
                      const SizedBox(height: 12),

                      // 2. Quick Stamp Studio Entry Card
                      _buildStampStudioEntryCard(c, settings),
                      const SizedBox(height: 22),

                      // 3. GIAO DIỆN & ĐỘ SÁNG
                      _buildSectionLabel(c, 'GIAO DIỆN & ĐỘ SÁNG'),
                      const SizedBox(height: 8),
                      _buildThemeSelectorCard(c, settings),
                      const SizedBox(height: 22),

                      // 4. MÁY ẢNH & ĐỊNH VỊ
                      _buildSectionLabel(c, 'MÁY ẢNH & ĐỊNH VỊ'),
                      const SizedBox(height: 8),
                      _buildCameraAndLocationCard(c, settings),
                      const SizedBox(height: 26),

                      // 5. Calm Footer Version / Offline Badge
                      _buildFooterBadge(c),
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
              'Cài đặt',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink,
                fontSize: 16,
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
  // TOP HERO ENTRY CARD: OFFLINE & GNSS HUB
  // =========================================================================

  Widget _buildOfflineHubHeroCard(FulookColors c) {
    final bool needsGpsAction =
        _gpsStatus == GpsStatus.disabled || _gpsStatus == GpsStatus.denied;

    return Container(
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: _openOfflineHub,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: c.skyTint,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.radar_rounded,
                        color: c.skyDeep,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Trung tâm Offline & Vệ tinh GNSS',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _buildGnssHeroSubtitle(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 12,
                              height: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: c.muted,
                      size: 22,
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Conditional quick GPS recovery action bar ONLY when disabled/denied
          if (needsGpsAction) ...[
            Divider(height: 1, thickness: 1, color: c.hairline),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Row(
                children: [
                  Icon(
                    _gpsStatus == GpsStatus.disabled
                        ? Icons.location_disabled_rounded
                        : Icons.location_off_rounded,
                    size: 16,
                    color: const Color(0xFFF59E0B),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _gpsStatus == GpsStatus.disabled
                          ? 'Bật định vị GPS để ghi tọa độ vệ tinh'
                          : 'Cấp quyền vị trí để đóng dấu tọa độ',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.ink2,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (_gpsStatus == GpsStatus.disabled)
                    _buildQuickActionPill(
                      c,
                      label: 'Bật GPS',
                      onTap: _handleEnableGps,
                    )
                  else
                    _buildQuickActionPill(
                      c,
                      label: _isRequestingPermission ? 'Đang mở...' : 'Cấp quyền',
                      onTap: _handleGrantPermission,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQuickActionPill(
    FulookColors c, {
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: c.skyTint,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: c.skyText,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // QUICK STAMP STUDIO ENTRY CARD
  // =========================================================================

  Widget _buildStampStudioEntryCard(FulookColors c, SettingsModel settings) {
    final styleName = StampStudioScreen.styleShortName(settings.watermarkStyle);
    final cornerName = settings.watermarkPosition.displayName;

    return Container(
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _openStampStudio,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: c.skyTint,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    Icons.branding_watermark_rounded,
                    color: c.skyDeep,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Studio Chỉnh sửa Ghim',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2.5),
                      Text(
                        '$styleName • $cornerName',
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
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_right_rounded,
                  color: c.muted,
                  size: 22,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // SECTION: GIAO DIỆN & ĐỘ SÁNG (3-Button Theme Segmented Card)
  // =========================================================================

  Widget _buildThemeSelectorCard(FulookColors c, SettingsModel settings) {
    const items = [
      (
        mode: FulookThemeMode.soft,
        label: 'Sáng dịu',
        swatch: Color(0xFFEEF4F9),
      ),
      (
        mode: FulookThemeMode.white,
        label: 'Sáng trắng',
        swatch: Color(0xFFFFFFFF),
      ),
      (
        mode: FulookThemeMode.dark,
        label: 'Tối dịu',
        swatch: Color(0xFF0E141B),
      ),
    ];

    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 1),
      ),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: c.bgControl,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: items.map((item) {
            final selected = settings.themeMode == item.mode;
            return Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (selected) return;
                  HapticFeedback.selectionClick();
                  _controller.updateSettings(themeMode: item.mode);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: selected ? c.bgCard : Colors.transparent,
                    borderRadius: BorderRadius.circular(9.5),
                    border: selected
                        ? Border.all(
                            color: c.skyDeep.withValues(alpha: 0.55),
                            width: 1.2,
                          )
                        : null,
                    boxShadow: selected
                        ? [
                            BoxShadow(
                              color: c.isDark
                                  ? const Color(0x38000000)
                                  : const Color(0x140F172A),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: item.swatch,
                            border: Border.all(
                              color: selected
                                  ? c.skyDeep
                                  : c.muted.withValues(alpha: 0.45),
                              width: selected ? 1.5 : 1.0,
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          item.label,
                          maxLines: 1,
                          style: TextStyle(
                            color: selected ? c.ink : c.ink2,
                            fontSize: 12,
                            fontWeight:
                                selected ? FontWeight.w600 : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  // =========================================================================
  // SECTION: MÁY ẢNH & ĐỊNH VỊ
  // =========================================================================

  Widget _buildCameraAndLocationCard(FulookColors c, SettingsModel settings) {
    final double previewLat = _currentPosition?.latitude ?? 21.0361;
    final double previewLng = _currentPosition?.longitude ?? 105.7908;
    final String formattedCoord =
        LocationService.formatCoordinatesFromLatLngWithFormat(
      previewLat,
      previewLng,
      settings.coordinateFormat,
    );

    return Container(
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _buildSwitchRow(
            c,
            title: 'Lưới bố cục 3×3',
            value: settings.showGrid,
            onChanged: (v) => _controller.updateSettings(showGrid: v),
          ),
          Divider(height: 1, thickness: 1, color: c.hairline),
          _buildSwitchRow(
            c,
            title: 'Thước cân bằng chân trời',
            value: settings.showLevel,
            onChanged: (v) => _controller.updateSettings(showLevel: v),
          ),
          Divider(height: 1, thickness: 1, color: c.hairline),
          _buildSwitchRow(
            c,
            title: 'Lưu kèm bản ảnh gốc (không tem)',
            value: settings.saveOriginal,
            onChanged: (v) => _controller.updateSettings(saveOriginal: v),
          ),
          Divider(height: 1, thickness: 1, color: c.hairline),
          _buildSwitchRow(
            c,
            title: 'Âm thanh màn trập & tích zoom',
            value: settings.shutterSound,
            onChanged: (v) => _controller.updateSettings(shutterSound: v),
          ),
          Divider(height: 1, thickness: 1, color: c.hairline),
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: _cycleCoordinateFormat,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Định dạng tọa độ',
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            formattedCoord,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 11.5,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: c.skyTint,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        settings.coordinateFormat.tag,
                        style: TextStyle(
                          color: c.skyText,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSwitchRow(
    FulookColors c, {
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: c.ink,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 12),
          FulookIosSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  // =========================================================================
  // FOOTER VERSION / OFFLINE BADGE
  // =========================================================================

  Widget _buildFooterBadge(FulookColors c) {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: c.bgCard,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: c.hairline, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.emerald,
              ),
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                'FULOOK Offline Pro • 100% Cục bộ',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.ink2,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
