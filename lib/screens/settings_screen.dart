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
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Screen 6: Cài đặt (calm, utility-first settings).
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

  final ValueNotifier<GpsStatus> _gpsStatusNotifier = ValueNotifier<GpsStatus>(
    GpsStatus.searching,
  );
  final ValueNotifier<Position?> _positionNotifier = ValueNotifier<Position?>(
    null,
  );
  final ValueNotifier<GnssSnapshot> _gnssNotifier =
      ValueNotifier<GnssSnapshot>(const GnssSnapshot());

  GpsStatus get _gpsStatus => _gpsStatusNotifier.value;
  Position? get _currentPosition => _positionNotifier.value;
  GnssSnapshot get _currentGnss => _gnssNotifier.value;

  StorageStats? _storageStats;
  bool _isRequestingPermission = false;
  bool _isRefreshingGps = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onSettingsChanged);

    _gpsStatusNotifier.value = _locationService.gpsStatus;
    _positionNotifier.value = _locationService.currentPosition;
    _gnssNotifier.value = _locationService.currentGnss;
    _storageStats = StorageService.instance.peekCachedStats;

    _gpsStatusSub = _locationService.statusStream.listen((status) {
      if (mounted) _gpsStatusNotifier.value = status;
    });
    _positionSub = _locationService.positionStream.listen((pos) {
      if (mounted) _positionNotifier.value = pos;
    });
    _gnssSub = _locationService.gnssStream.listen((gnss) {
      if (mounted) _gnssNotifier.value = gnss;
    });

    _loadStorageStats();
    unawaited(_controller.probeHardwareVideoCapabilitiesIfNeeded());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gpsStatusSub?.cancel();
    _positionSub?.cancel();
    _gnssSub?.cancel();
    _gpsStatusNotifier.dispose();
    _positionNotifier.dispose();
    _gnssNotifier.dispose();
    _controller.removeListener(_onSettingsChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshGpsAfterSettingsReturn();
    }
  }

  Future<void> _loadStorageStats() async {
    try {
      final stats = await StorageService.instance.getLocalStorageStats();
      if (mounted) setState(() => _storageStats = stats);
    } catch (_) {}
  }

  Future<void> _refreshGpsAfterSettingsReturn() async {
    await _locationService.checkAndRequestPermission();
    if (mounted) {
      _gpsStatusNotifier.value = _locationService.gpsStatus;
      _positionNotifier.value = _locationService.currentPosition;
      _gnssNotifier.value = _locationService.currentGnss;
    }
  }

  Future<void> _handleRefreshGps() async {
    if (_isRefreshingGps) return;
    HapticFeedback.selectionClick();
    setState(() => _isRefreshingGps = true);
    try {
      await _locationService.refreshLocationNow();
    } catch (_) {
    } finally {
      if (mounted) {
        _gpsStatusNotifier.value = _locationService.gpsStatus;
        _positionNotifier.value = _locationService.currentPosition;
        _gnssNotifier.value = _locationService.currentGnss;
        setState(() {
          _isRefreshingGps = false;
        });
      }
    }
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  void _openOfflineHub() {
    HapticFeedback.lightImpact();
    Navigator.of(context)
        .push(
          PageRouteBuilder<void>(
            transitionDuration: const Duration(milliseconds: 180),
            reverseTransitionDuration: const Duration(milliseconds: 160),
            pageBuilder: (_, _, _) => const OfflineHubScreen(),
            transitionsBuilder: (_, animation, _, child) {
              final curved = CurvedAnimation(
                parent: animation,
                curve: Curves.easeOutCubic,
              );
              return SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.08),
                  end: Offset.zero,
                ).animate(curved),
                child: FadeTransition(opacity: curved, child: child),
              );
            },
          ),
        )
        .then((_) => _loadStorageStats());
  }

  void _openStampStudio() {
    HapticFeedback.lightImpact();
    Navigator.of(context).push(
      PageRouteBuilder<bool>(
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 160),
        pageBuilder: (_, _, _) => const StampStudioScreen(),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.15),
              end: Offset.zero,
            ).animate(curved),
            child: FadeTransition(opacity: curved, child: child),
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
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(
              content: Text('Vui lòng bật vị trí trong cài đặt trình duyệt.'),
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
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(
              const SnackBar(
                content: Text('Vui lòng cấp quyền vị trí trên trình duyệt.'),
                duration: Duration(seconds: 2),
              ),
            );
        }
      }
    } finally {
      if (mounted) {
        _gpsStatusNotifier.value = _locationService.gpsStatus;
        _positionNotifier.value = _locationService.currentPosition;
        setState(() {
          _isRequestingPermission = false;
        });
      }
    }
  }

  String _gpsSubtitle() {
    final satStr = _currentGnss.totalCount > 0
        ? '${_currentGnss.usedCount}/${_currentGnss.totalCount} vệ tinh'
        : null;
    switch (_gpsStatus) {
      case GpsStatus.locked:
        final acc = (_currentPosition != null &&
                _currentPosition!.accuracy.isFinite &&
                _currentPosition!.accuracy > 0)
            ? '±${_currentPosition!.accuracy.round()}m'
            : null;
        return ['Đã khóa vị trí', ?acc, ?satStr].join(' • ');
      case GpsStatus.searching:
        return satStr != null ? 'Đang tìm • $satStr' : 'Đang tìm tín hiệu GPS';
      case GpsStatus.disabled:
        return 'GPS đang tắt';
      case GpsStatus.denied:
        return 'Chưa cấp quyền vị trí';
    }
  }

  String _formatStorageSummary() {
    final s = _storageStats;
    if (s == null) return 'Đang đồng bộ bộ nhớ...';
    final mb = s.totalMegabytes;
    final sizeStr = mb >= 1024
        ? '${(mb / 1024).toStringAsFixed(2)} GB'
        : '${mb.toStringAsFixed(1)} MB';
    return '${s.photoCount} ảnh • ${s.videoCount} video • $sizeStr';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final settings = _controller.settings;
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
                      RepaintBoundary(
                        child: ListenableBuilder(
                          listenable: Listenable.merge([
                            _gpsStatusNotifier,
                            _positionNotifier,
                            _gnssNotifier,
                          ]),
                          builder: (context, _) => _buildGpsStatusSection(c),
                        ),
                      ),
                      const SizedBox(height: 10),
                      _insetDivider(c),
                      const SizedBox(height: 14),
                      _buildSectionLabel(c, 'TEM GPS'),
                      const SizedBox(height: 4),
                      _buildWatermarkSection(c, settings),
                      const SizedBox(height: 10),
                      _insetDivider(c),
                      const SizedBox(height: 14),
                      _buildSectionLabel(c, 'GIAO DIỆN'),
                      const SizedBox(height: 10),
                      _buildThemeSelector(c, settings),
                      const SizedBox(height: 14),
                      _insetDivider(c),
                      const SizedBox(height: 14),
                      _buildSectionLabel(c, 'MÁY ẢNH & ĐỊNH VỊ'),
                      const SizedBox(height: 4),
                      ValueListenableBuilder<Position?>(
                        valueListenable: _positionNotifier,
                        builder: (context, _, _) =>
                            _buildCameraSection(c, settings),
                      ),
                      const SizedBox(height: 10),
                      _insetDivider(c),
                      const SizedBox(height: 14),
                      _buildSectionLabel(c, 'LƯU TRỮ'),
                      const SizedBox(height: 4),
                      _buildStorageSection(c),
                      const SizedBox(height: 16),
                      Center(
                        child: Text(
                          '100% ngoại tuyến • Dữ liệu lưu cục bộ trên thiết bị',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: c.muted, fontSize: 11),
                        ),
                      ),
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
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(
          bottom: BorderSide(color: c.hairline, width: 0.8),
        ),
      ),
      height: compact ? 44 : 48,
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
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
          ),
          const SizedBox(width: 40),
        ],
      ),
    );
  }

  Widget _insetDivider(FulookColors c) {
    return Divider(
      height: 1,
      thickness: 0.8,
      color: c.hairline,
      indent: 14,
      endIndent: 14,
    );
  }

  Widget _buildSectionLabel(FulookColors c, String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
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

  Widget _buildGpsStatusSection(FulookColors c) {
    final needsGpsAction =
        _gpsStatus == GpsStatus.disabled || _gpsStatus == GpsStatus.denied;
    final isLocked = _gpsStatus == GpsStatus.locked;

    return Column(
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: _openOfflineHub,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
              child: Row(
                children: [
                  Icon(
                    Icons.satellite_alt_rounded,
                    color: isLocked ? c.emerald : c.skyText,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'GPS & Vệ tinh',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _gpsSubtitle(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.ink2, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: _isRefreshingGps ? null : _handleRefreshGps,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: c.bgControl,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: _isRefreshingGps
                          ? SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: c.skyDeep,
                              ),
                            )
                          : Text(
                              'Làm mới',
                              style: TextStyle(
                                color: c.skyText,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, color: c.muted, size: 22),
                ],
              ),
            ),
          ),
        ),
        if (needsGpsAction) ...[
          _insetDivider(c),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Row(
              children: [
                Icon(
                  _gpsStatus == GpsStatus.disabled
                      ? Icons.location_disabled_rounded
                      : Icons.location_off_rounded,
                  size: 16,
                  color: c.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _gpsStatus == GpsStatus.disabled
                        ? 'Bật GPS để ghi tọa độ vệ tinh'
                        : 'Cấp quyền vị trí để dùng định vị',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.ink2, fontSize: 12),
                  ),
                ),
                const SizedBox(width: 10),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _gpsStatus == GpsStatus.disabled
                      ? _handleEnableGps
                      : (_isRequestingPermission
                            ? null
                            : _handleGrantPermission),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: c.bgControl,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _gpsStatus == GpsStatus.disabled
                          ? 'Bật GPS'
                          : (_isRequestingPermission
                                ? 'Đang mở...'
                                : 'Cấp quyền'),
                      style: TextStyle(
                        color: c.skyText,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildWatermarkSection(FulookColors c, SettingsModel settings) {
    final styleName = StampStudioScreen.styleShortName(settings.watermarkStyle);
    final cornerName = settings.watermarkPosition.displayName;

    return Column(
      children: [
        _buildSwitchRow(
          c,
          title: 'Hiển thị tem GPS',
          value: settings.showWatermark,
          onChanged: (v) => _controller.updateSettings(showWatermark: v),
        ),
        _insetDivider(c),
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: _openStampStudio,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Tùy chỉnh tem',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$styleName • $cornerName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: c.ink2, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.chevron_right_rounded, color: c.muted, size: 22),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildThemeSelector(FulookColors c, SettingsModel settings) {
    const items = [
      (
        mode: FulookThemeMode.soft,
        label: 'Sáng dịu',
        swatch: Color(0xFFFAFAFA),
      ),
      (
        mode: FulookThemeMode.white,
        label: 'Sáng trắng',
        swatch: Color(0xFFFFFFFF),
      ),
      (mode: FulookThemeMode.dark, label: 'Tối dịu', swatch: Color(0xFF0E141B)),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: c.bgControl,
          borderRadius: BorderRadius.circular(10),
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
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: selected ? c.bgCard : Colors.transparent,
                    borderRadius: BorderRadius.circular(7.5),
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
                              color: selected ? c.skyDeep : c.hairline,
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
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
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

  Widget _buildCameraSection(FulookColors c, SettingsModel settings) {
    final coordSample = _currentPosition != null
        ? LocationService.formatCoordinatesWithFormat(
            _currentPosition!,
            settings.coordinateFormat,
          )
        : 'Mẫu: ${LocationService.formatCoordinatesFromLatLngWithFormat(10.776889, 106.700806, settings.coordinateFormat)}';

    return Column(
      children: [
        _buildGridTypeRow(c, settings),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Chạm màn hình chụp',
          value: settings.touchToCapture,
          onChanged: (v) => _controller.updateSettings(touchToCapture: v),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Chụp nhanh 3 ảnh',
          value: settings.burstMode,
          onChanged: (v) => _controller.updateSettings(burstMode: v),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'La bàn nổi trên màn hình',
          value: settings.showCompassHud,
          onChanged: (v) => _controller.updateSettings(showCompassHud: v),
        ),
        if (settings.showCompassHud) ...[
          _insetDivider(c),
          _buildSwitchRow(
            c,
            title: 'Nền tối cho la bàn',
            value: settings.compassHudBackground,
            onChanged: (v) =>
                _controller.updateSettings(compassHudBackground: v),
          ),
        ],
        _insetDivider(c),
        _buildColorFilterRow(c, settings),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Đếm số thứ tự (#001)',
          value: settings.showCounter,
          onChanged: (v) => _controller.updateSettings(showCounter: v),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Đo khoảng cách mốc 0m',
          value: settings.showAnchorDistance,
          onChanged: (v) => _controller.updateSettings(showAnchorDistance: v),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Thước cân bằng',
          value: settings.showLevel,
          onChanged: (v) => _controller.updateSettings(showLevel: v),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Lưu ảnh gốc',
          value: settings.saveOriginal,
          onChanged: (v) => _controller.updateSettings(saveOriginal: v),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Âm thanh màn trập',
          value: settings.shutterSound,
          onChanged: (v) => _controller.updateSettings(shutterSound: v),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Chụp bằng nút Âm lượng',
          value: settings.volumeKeyShutter,
          onChanged: (v) => _controller.updateSettings(volumeKeyShutter: v),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Lật gương camera trước',
          value: settings.mirrorFrontCamera,
          onChanged: (v) => _controller.updateSettings(mirrorFrontCamera: v),
        ),
        _insetDivider(c),
        _buildVideoQualityRow(c, settings),
        _insetDivider(c),
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: _cycleCoordinateFormat,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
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
                        const SizedBox(height: 2),
                        Text(
                          coordSample,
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
                      color: c.bgControl,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      settings.coordinateFormat.tag,
                      style: TextStyle(
                        color: c.skyText,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildColorFilterRow(FulookColors c, SettingsModel settings) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Bộ lọc màu',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                settings.colorFilter.displayName,
                style: TextStyle(
                  color: c.skyText,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: CameraFilterPreset.values.map((preset) {
              final selected = settings.colorFilter == preset;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (selected) return;
                  HapticFeedback.selectionClick();
                  _controller.updateSettings(colorFilter: preset);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: selected ? c.skyTint : c.bgControl,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    preset.displayName,
                    style: TextStyle(
                      color: selected ? c.skyText : c.ink2,
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildGridTypeRow(FulookColors c, SettingsModel settings) {
    const types = [
      GridOverlayType.none,
      GridOverlayType.thirds,
      GridOverlayType.crosshair,
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Kiểu lưới',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            fit: FlexFit.loose,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Container(
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  color: c.bgControl,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: types.map((type) {
                    final selected = settings.gridType == type;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (selected) return;
                        HapticFeedback.selectionClick();
                        _controller.updateSettings(gridType: type);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOutCubic,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: selected ? c.bgCard : Colors.transparent,
                          borderRadius: BorderRadius.circular(7.5),
                        ),
                        child: Text(
                          type.displayName,
                          style: TextStyle(
                            color: selected ? c.ink : c.ink2,
                            fontSize: 11.5,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVideoQualityRow(FulookColors c, SettingsModel settings) {
    const presets = [
      VideoQualityPreset.hd720,
      VideoQualityPreset.fhd1080,
      VideoQualityPreset.uhd4k,
    ];
    final hasProbe = _controller.hasVideoCapabilityProbe;
    final maxCap = _controller.maxSupportedVideoQuality;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Chất lượng Video',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (hasProbe)
                  Text(
                    'Phần cứng hỗ trợ tối đa ${maxCap.displayName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 11.5,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            fit: FlexFit.loose,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Container(
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  color: c.bgControl,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: presets.map((preset) {
                    final supported =
                        _controller.isVideoQualitySupported(preset);
                    final selected =
                        settings.videoQuality == preset && supported;
                    final chip = GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (!supported) {
                          HapticFeedback.selectionClick();
                          ScaffoldMessenger.of(context)
                            ..clearSnackBars()
                            ..showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Camera hiện tại không hỗ trợ ${preset.displayName} (tối đa ${maxCap.displayName})',
                                ),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                          return;
                        }
                        if (selected) return;
                        HapticFeedback.selectionClick();
                        _controller.updateSettings(videoQuality: preset);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOutCubic,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: selected ? c.bgCard : Colors.transparent,
                          borderRadius: BorderRadius.circular(7.5),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!supported) ...[
                              Icon(
                                Icons.lock_outline_rounded,
                                size: 11,
                                color: c.ink2.withValues(alpha: 0.4),
                              ),
                              const SizedBox(width: 3),
                            ],
                            Text(
                              preset.displayName,
                              style: TextStyle(
                                color: !supported
                                    ? c.ink2.withValues(alpha: 0.34)
                                    : (selected ? c.ink : c.ink2),
                                fontSize: 11.5,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                    if (!supported) {
                      return Tooltip(
                        message:
                            'Camera hiện tại không hỗ trợ ${preset.displayName} (tối đa ${maxCap.displayName})',
                        child: chip,
                      );
                    }
                    return chip;
                  }).toList(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStorageSection(FulookColors c) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _openOfflineHub,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
          child: Row(
            children: [
              Icon(Icons.folder_outlined, color: c.skyText, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Dung lượng lưu trữ',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatStorageSummary(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.ink2, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: c.muted, size: 22),
            ],
          ),
        ),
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
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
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
}
