import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';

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
  StreamSubscription<String?>? _addressSub;
  StreamSubscription<double?>? _headingSub;
  StreamSubscription<EnvironmentData>? _envSub;
  StreamSubscription<bool>? _anchorSub;

  final ValueNotifier<GpsStatus> _gpsStatusNotifier = ValueNotifier<GpsStatus>(
    GpsStatus.searching,
  );
  final ValueNotifier<Position?> _positionNotifier = ValueNotifier<Position?>(
    null,
  );
  final ValueNotifier<GnssSnapshot> _gnssNotifier =
      ValueNotifier<GnssSnapshot>(const GnssSnapshot());
  final ValueNotifier<DateTime> _nowNotifier = ValueNotifier<DateTime>(
    DateTime.now(),
  );

  GpsStatus get _gpsStatus => _gpsStatusNotifier.value;
  Position? get _currentPosition => _positionNotifier.value;
  GnssSnapshot get _currentGnss => _gnssNotifier.value;

  StorageStats? _storageStats;
  bool _isRequestingPermission = false;
  bool _isRefreshingGps = false;

  Timer? _clockTimer;
  Timer? _changeHighlightTimer;
  late SettingsModel _lastSeenSettings;
  String? _recentChangeLabel;
  bool _previewExpanded = true;
  File? _previewPhotoFile;
  String? _currentAddress;
  double? _liveHeading;
  EnvironmentData _currentEnv = const EnvironmentData();

  static final Position _samplePreviewPosition = Position(
    latitude: 10.776889,
    longitude: 106.700806,
    timestamp: DateTime(2026, 12, 8, 9, 30),
    accuracy: 6.0,
    altitude: 18.0,
    altitudeAccuracy: 4.0,
    heading: 135.0,
    headingAccuracy: 5.0,
    speed: 0.0,
    speedAccuracy: 0.0,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastSeenSettings = _controller.settings;
    _controller.addListener(_onSettingsChanged);

    _gpsStatusNotifier.value = _locationService.gpsStatus;
    _positionNotifier.value = _locationService.currentPosition;
    _gnssNotifier.value = _locationService.currentGnss;
    _currentAddress = _locationService.currentAddress;
    _liveHeading = _locationService.effectiveHeading(_currentPosition);
    _currentEnv = _locationService.currentEnvironment;
    _storageStats = StorageService.instance.peekCachedStats;

    _gpsStatusSub = _locationService.statusStream.listen((status) {
      if (mounted) _gpsStatusNotifier.value = status;
    });
    _positionSub = _locationService.positionStream.listen((pos) {
      if (mounted) {
        _positionNotifier.value = pos;
        _liveHeading = _locationService.effectiveHeading(pos);
      }
    });
    _gnssSub = _locationService.gnssStream.listen((gnss) {
      if (mounted) _gnssNotifier.value = gnss;
    });
    _addressSub = _locationService.addressStream.listen((addr) {
      if (mounted) setState(() => _currentAddress = addr);
    });
    _headingSub = _locationService.headingStream.listen((_) {
      if (mounted) {
        setState(() {
          _liveHeading = _locationService.effectiveHeading(_currentPosition);
        });
      }
    });
    _envSub = _locationService.environmentStream.listen((env) {
      if (mounted) setState(() => _currentEnv = env);
    });
    _anchorSub = _locationService.anchorStream.listen((_) {
      if (mounted) setState(() {});
    });
    if (_controller.settings.showSensorData) {
      _locationService.startEnvironmentMonitoring(force: true);
      unawaited(_locationService.refreshEnvironmentNow());
    }

    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) _nowNotifier.value = DateTime.now();
    });

    final cached = StorageService.instance.peekCachedPhotos;
    if (cached != null) {
      for (final f in cached) {
        if (!StorageService.isVideoFile(f)) {
          _previewPhotoFile = f;
          break;
        }
      }
    }
    _loadLatestSavedPhoto();
    _loadStorageStats();
    unawaited(_controller.probeHardwareVideoCapabilitiesIfNeeded());
  }

  Future<void> _loadLatestSavedPhoto() async {
    try {
      final files = await StorageService.instance.getSavedPhotos();
      for (final f in files) {
        if (StorageService.isVideoFile(f)) continue;
        final exists = (kIsWeb || f.path.startsWith('web://'))
            ? StorageService.instance.peekWebPhotoBytes(f.path) != null
            : await f.exists();
        if (exists) {
          if (mounted) setState(() => _previewPhotoFile = f);
          return;
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _changeHighlightTimer?.cancel();
    _gpsStatusSub?.cancel();
    _positionSub?.cancel();
    _gnssSub?.cancel();
    _addressSub?.cancel();
    _headingSub?.cancel();
    _envSub?.cancel();
    _anchorSub?.cancel();
    _gpsStatusNotifier.dispose();
    _positionNotifier.dispose();
    _gnssNotifier.dispose();
    _nowNotifier.dispose();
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
    final next = _controller.settings;
    final changeDesc = _describeSettingChange(_lastSeenSettings, next);
    _lastSeenSettings = next;
    if (changeDesc != null) {
      _changeHighlightTimer?.cancel();
      _recentChangeLabel = changeDesc;
      _changeHighlightTimer = Timer(const Duration(milliseconds: 2200), () {
        if (mounted) setState(() => _recentChangeLabel = null);
      });
    }
    if (mounted) setState(() {});
  }

  String? _describeSettingChange(SettingsModel prev, SettingsModel next) {
    if (prev == next) return null;
    if (prev.showWatermark != next.showWatermark) {
      return next.showWatermark ? 'Tem GPS: Đang bật' : 'Tem GPS: Đã tắt';
    }
    if (prev.themeMode != next.themeMode) {
      return 'Giao diện: ${next.themeMode.displayName}';
    }
    if (prev.gridType != next.gridType) {
      return 'Lưới bố cục: ${next.gridType.displayName}';
    }
    if (prev.touchToCapture != next.touchToCapture) {
      return 'Chạm màn hình chụp: ${next.touchToCapture ? 'Bật' : 'Tắt'}';
    }
    if (prev.burstMode != next.burstMode) {
      return 'Chụp nhanh 3 ảnh: ${next.burstMode ? 'Bật' : 'Tắt'}';
    }
    if (prev.showCompassHud != next.showCompassHud) {
      return 'La bàn nổi: ${next.showCompassHud ? 'Bật' : 'Tắt'}';
    }
    if (prev.compassHudBackground != next.compassHudBackground) {
      return 'Nền tối la bàn: ${next.compassHudBackground ? 'Bật' : 'Tắt'}';
    }
    if (prev.colorFilter != next.colorFilter) {
      return 'Bộ lọc màu: ${next.colorFilter.displayName}';
    }
    if (prev.showCounter != next.showCounter) {
      return 'Đếm số thứ tự: ${next.showCounter ? 'Bật' : 'Tắt'}';
    }
    if (prev.photoCounter != next.photoCounter) {
      return 'Số thứ tự: #${next.photoCounter.toString().padLeft(3, '0')}';
    }
    if (prev.showAnchorDistance != next.showAnchorDistance) {
      return 'Mốc khoảng cách 0m: ${next.showAnchorDistance ? 'Bật' : 'Tắt'}';
    }
    if (prev.showSensorData != next.showSensorData) {
      return 'Áp suất & Nhiệt độ: ${next.showSensorData ? 'Bật' : 'Tắt'}';
    }
    if (prev.showHash != next.showHash) {
      return 'Niêm phong SHA-256: ${next.showHash ? 'Bật' : 'Tắt'}';
    }
    if (prev.showLevel != next.showLevel) {
      return 'Thước cân bằng: ${next.showLevel ? 'Bật' : 'Tắt'}';
    }
    if (prev.saveOriginal != next.saveOriginal) {
      return 'Lưu ảnh gốc: ${next.saveOriginal ? 'Bật' : 'Tắt'}';
    }
    if (prev.shutterSound != next.shutterSound) {
      return 'Âm thanh màn trập: ${next.shutterSound ? 'Bật' : 'Tắt'}';
    }
    if (prev.volumeKeyShutter != next.volumeKeyShutter) {
      return 'Chụp nút Âm lượng: ${next.volumeKeyShutter ? 'Bật' : 'Tắt'}';
    }
    if (prev.mirrorFrontCamera != next.mirrorFrontCamera) {
      return 'Lật gương trước: ${next.mirrorFrontCamera ? 'Bật' : 'Tắt'}';
    }
    if (prev.videoQuality != next.videoQuality) {
      return 'Chất lượng Video: ${next.videoQuality.displayName}';
    }
    if (prev.coordinateFormat != next.coordinateFormat) {
      return 'Định dạng tọa độ: ${next.coordinateFormat.tag}';
    }
    return 'Đã cập nhật cài đặt';
  }

  void _openOfflineHub() {
    HapticFeedback.lightImpact();
    Navigator.of(context)
        .push<void>(
          FulookTransitions.slideFadeRoute<void>(
            page: const OfflineHubScreen(),
          ),
        )
        .then((_) => _loadStorageStats());
  }

  void _openStampStudio() {
    HapticFeedback.lightImpact();
    Navigator.of(context)
        .push<bool>(
          FulookTransitions.verticalSheetRoute<bool>(
            page: const StampStudioScreen(
              heroTag: FulookHeroTags.settingsToStudioPreview,
            ),
          ),
        )
        .then((_) {
          if (!mounted) return;
          setState(() => _currentEnv = _locationService.currentEnvironment);
          if (_controller.settings.showSensorData) {
            _locationService.startEnvironmentMonitoring(force: true);
            unawaited(_locationService.refreshEnvironmentNow());
          }
        });
  }

  Future<void> _setAnchorFromSettings() async {
    HapticFeedback.selectionClick();
    final pos = _currentPosition ?? _locationService.currentPosition;
    if (pos == null ||
        !pos.latitude.isFinite ||
        !pos.longitude.isFinite ||
        (pos.latitude == 0.0 && pos.longitude == 0.0)) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Chưa có tọa độ GPS để đặt mốc 0m — hãy bật/làm mới GPS trước',
            ),
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }
    if (pos.isMocked ||
        _locationService.currentDeviceSecurity.isMockLocationDetected) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text('Không thể đặt mốc 0m từ vị trí giả lập (Fake GPS)'),
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }
    final ok = await _locationService.setDistanceAnchor(
      latitude: pos.latitude,
      longitude: pos.longitude,
    );
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Đã đặt mốc 0m tại vị trí hiện tại (±${pos.accuracy.round()}m)'
                : 'Chưa thể đặt mốc 0m tại đây',
          ),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _clearAnchorFromSettings() async {
    HapticFeedback.selectionClick();
    await _locationService.clearDistanceAnchor();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        const SnackBar(
          content: Text('Đã xóa mốc khoảng cách 0m'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  void _cycleCoordinateFormat() {
    HapticFeedback.selectionClick();
    _controller.updateSettings(
      coordinateFormat: _controller.settings.coordinateFormat.next,
    );
  }

  bool _hasCustomCameraSettings(SettingsModel s) {
    final defaultVideo = _controller.clampVideoQuality(
      VideoQualityPreset.fhd1080,
    );
    return s.gridType != GridOverlayType.none ||
        s.timerSeconds != 0 ||
        s.touchToCapture ||
        s.burstMode ||
        s.intervalSeconds != 0 ||
        s.showCompassHud ||
        s.compassHudBackground ||
        s.colorFilter != CameraFilterPreset.none ||
        s.showCounter ||
        s.photoCounter != 1 ||
        s.showAnchorDistance ||
        s.showLevel ||
        !s.saveOriginal ||
        !s.shutterSound ||
        !s.volumeKeyShutter ||
        !s.mirrorFrontCamera ||
        s.videoQuality != defaultVideo ||
        s.coordinateFormat != CoordinateFormat.dec;
  }

  bool _hasAnyCustomSettings(SettingsModel s) {
    return StampStudioScreen.hasCustomStampSettings(s) ||
        s.themeMode != FulookThemeMode.soft ||
        _hasCustomCameraSettings(s) ||
        s.aspectRatio != CameraAspectRatio.ratio4_3;
  }

  Future<void> _confirmAndResetStampSettings() async {
    HapticFeedback.selectionClick();
    final c = context.fulook;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: c.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Đặt lại tem GPS mặc định?',
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          'Kiểu tem, logo, tên thương hiệu, màu sắc và dữ liệu hiển thị sẽ trở về mặc định.',
          style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text('Hủy', style: TextStyle(color: c.ink2)),
          ),
          TextButton(
            key: const ValueKey('settings_confirm_reset_watermark_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: c.danger),
            child: const Text(
              'Đặt lại',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await StampStudioScreen.resetAllStampSettings(_controller);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        const SnackBar(
          content: Text('Đã đặt lại tem GPS về mặc định'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _resetCameraSettings() async {
    HapticFeedback.selectionClick();
    final defaultVideo = _controller.clampVideoQuality(
      VideoQualityPreset.fhd1080,
    );
    await _controller.updateSettings(
      gridType: GridOverlayType.none,
      timerSeconds: 0,
      touchToCapture: false,
      burstMode: false,
      intervalSeconds: 0,
      showCompassHud: false,
      compassHudBackground: false,
      colorFilter: CameraFilterPreset.none,
      showCounter: false,
      photoCounter: 1,
      showAnchorDistance: false,
      showLevel: false,
      saveOriginal: true,
      shutterSound: true,
      volumeKeyShutter: true,
      mirrorFrontCamera: true,
      videoQuality: defaultVideo,
      coordinateFormat: CoordinateFormat.dec,
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        const SnackBar(
          content: Text('Đã đặt lại cài đặt máy ảnh & định vị'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _confirmAndResetAllSettings() async {
    HapticFeedback.selectionClick();
    if (!_hasAnyCustomSettings(_controller.settings)) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text('Tất cả cài đặt đang ở mặc định'),
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }
    final c = context.fulook;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: c.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Khôi phục cài đặt mặc định?',
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          'Toàn bộ tùy chỉnh tem GPS, logo, giao diện và máy ảnh sẽ được đưa về mặc định. Ảnh và video đã lưu sẽ không bị xóa.',
          style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text('Hủy', style: TextStyle(color: c.ink2)),
          ),
          TextButton(
            key: const ValueKey('settings_confirm_reset_all_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: c.danger),
            child: const Text(
              'Khôi phục',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _controller.resetToDefaults();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        const SnackBar(
          content: Text('Đã khôi phục tất cả cài đặt mặc định'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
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
    final isLandscapeSplit = size.width > size.height && size.width >= 560;
    final bottomPad = math.max(safePadding.bottom, 16.0) + 16.0;

    return Scaffold(
      backgroundColor: c.bgChrome,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildHeader(c, settings, compact: isCompactBar),
            Expanded(
              child: isLandscapeSplit
                  ? _buildLandscapeContent(c, settings, bottomPad)
                  : _buildPortraitContent(c, settings, bottomPad),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLivePreviewDock(
    FulookColors c,
    SettingsModel settings, {
    required double canvasHeight,
    bool allowCollapse = true,
  }) {
    final isExpanded = !allowCollapse || _previewExpanded;
    final hasChangeHighlight = _recentChangeLabel != null;

    return AnimatedContainer(
      key: const ValueKey('settings_live_preview_dock'),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: c.bgElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: hasChangeHighlight ? c.skyDeep : c.hairline,
          width: hasChangeHighlight ? 1.4 : 0.9,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: hasChangeHighlight ? c.skyDeep : c.emerald,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _recentChangeLabel ?? 'Xem trước trực tiếp',
                  key: ValueKey(
                    hasChangeHighlight
                        ? 'settings_preview_change_badge'
                        : 'settings_preview_title',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: hasChangeHighlight ? c.skyText : c.ink,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              GestureDetector(
                key: const ValueKey('settings_preview_open_studio_btn'),
                behavior: HitTestBehavior.opaque,
                onTap: _openStampStudio,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3.5,
                  ),
                  decoration: BoxDecoration(
                    color: c.skyTint,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Chỉnh tem →',
                    style: TextStyle(
                      color: c.skyText,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (allowCollapse) ...[
                const SizedBox(width: 4),
                GestureDetector(
                  key: const ValueKey('settings_preview_toggle_btn'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _previewExpanded = !_previewExpanded);
                  },
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: c.bgControl,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      isExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: c.ink2,
                    ),
                  ),
                ),
              ],
            ],
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !isExpanded
                ? const SizedBox.shrink()
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 7),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _openStampStudio,
                        child: SizedBox(
                          height: canvasHeight,
                          child: Hero(
                            tag: FulookHeroTags.settingsToStudioPreview,
                            child: Material(
                              type: MaterialType.transparency,
                              child: _buildLivePreviewCanvas(c, settings),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 7),
                      _buildPreviewStatusStrip(c, settings),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildLivePreviewCanvas(FulookColors c, SettingsModel settings) {
    final pos = settings.watermarkPosition;
    final isTop =
        pos == WatermarkPosition.topLeft || pos == WatermarkPosition.topRight;
    final isRight =
        pos == WatermarkPosition.topRight ||
        pos == WatermarkPosition.bottomRight;

    final Alignment cornerAlignment;
    switch (pos) {
      case WatermarkPosition.topLeft:
        cornerAlignment = Alignment.topLeft;
        break;
      case WatermarkPosition.topRight:
        cornerAlignment = Alignment.topRight;
        break;
      case WatermarkPosition.bottomLeft:
        cornerAlignment = Alignment.bottomLeft;
        break;
      case WatermarkPosition.bottomRight:
        cornerAlignment = Alignment.bottomRight;
        break;
    }

    final Position effectivePos = _currentPosition ?? _samplePreviewPosition;
    final String resolvedAddr = (_currentAddress ?? '').trim();
    final String effectiveAddr = resolvedAddr.isNotEmpty
        ? resolvedAddr
        : '124 Nguyễn Trãi, Thanh Xuân, Hà Nội';
    final double effectiveHeading = _liveHeading ?? 135.0;
    final GnssSnapshot effectiveGnss = _currentGnss.totalCount > 0
        ? _currentGnss
        : const GnssSnapshot(usedCount: 14, totalCount: 22);
    final List<double>? filterMatrix = settings.colorFilter.colorMatrix;

    Widget scene = _buildPreviewSceneBackdrop();
    if (filterMatrix != null) {
      scene = ColorFiltered(
        key: ValueKey('settings_preview_filter_${settings.colorFilter.name}'),
        colorFilter: ColorFilter.matrix(filterMatrix),
        child: scene,
      );
    }

    return RepaintBoundary(
      key: const ValueKey('settings_preview_canvas'),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxStampWidth = math.max(1.0, constraints.maxWidth - 18.0);
            final maxStampHeight = math.max(1.0, constraints.maxHeight - 16.0);
            final cardPreviewScale =
                (math.min(
                          constraints.maxWidth,
                          FulookWatermarkFormatter.referenceShortEdge,
                        ) /
                        FulookWatermarkFormatter.referenceShortEdge) *
                    0.64;

            return Stack(
              fit: StackFit.expand,
              children: [
                scene,
                if (settings.gridType != GridOverlayType.none)
                  IgnorePointer(
                    child: CustomPaint(
                      key: ValueKey(
                        settings.gridType == GridOverlayType.thirds
                            ? 'settings_preview_grid_thirds'
                            : 'settings_preview_grid_crosshair',
                      ),
                      painter: _PreviewGridPainter(settings.gridType),
                    ),
                  ),
                if (settings.showLevel)
                  IgnorePointer(
                    key: const ValueKey('settings_preview_level_hud'),
                    child: Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 24,
                            height: 1.5,
                            color: Colors.white.withValues(alpha: 0.72),
                          ),
                          Container(
                            margin: const EdgeInsets.symmetric(horizontal: 5),
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: c.emerald,
                                width: 1.6,
                              ),
                            ),
                          ),
                          Container(
                            width: 24,
                            height: 1.5,
                            color: Colors.white.withValues(alpha: 0.72),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (settings.showWatermark)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: isTop
                            ? Alignment.topCenter
                            : Alignment.bottomCenter,
                        end: isTop
                            ? Alignment.bottomCenter
                            : Alignment.topCenter,
                        colors: const [
                          Color(0x990B1320),
                          Color(0x380B1320),
                          Color(0x000B1320),
                        ],
                        stops: const [0.0, 0.55, 1.0],
                      ),
                    ),
                  ),
                if (settings.showCompassHud)
                  Positioned(
                    top: 6,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        key: const ValueKey('settings_preview_compass_hud'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2.5,
                        ),
                        decoration: settings.compassHudBackground
                            ? BoxDecoration(
                                color: const Color(0x990F172A),
                                borderRadius: BorderRadius.circular(999),
                              )
                            : null,
                        child: Text(
                          '🧭 ${LocationService.formatHeading(effectiveHeading)}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            shadows: [
                              Shadow(color: Color(0xAA000000), blurRadius: 4),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  top: 6,
                  left: 6,
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      _previewHudBadge(
                        'Khung ${settings.aspectRatio.displayName}',
                      ),
                      if (settings.colorFilter != CameraFilterPreset.none)
                        _previewHudBadge(
                          'Lọc: ${settings.colorFilter.displayName}',
                        ),
                      if (settings.burstMode) _previewHudBadge('3 ảnh'),
                      if (settings.touchToCapture) _previewHudBadge('Chạm chụp'),
                      if (settings.showAnchorDistance) _previewHudBadge('Mốc 0m'),
                    ],
                  ),
                ),
                if (!settings.showWatermark)
                  Center(
                    child: Container(
                      key: const ValueKey('settings_preview_wm_off_badge'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x990F172A),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'Đã tắt tem GPS',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 8,
                    ),
                    child: Align(
                      alignment: cornerAlignment,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: maxStampWidth,
                          maxHeight: maxStampHeight,
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: cornerAlignment,
                          child: ValueListenableBuilder<DateTime>(
                            valueListenable: _nowNotifier,
                            builder: (context, now, _) {
                              return FulookWatermarkWidget(
                                settings: settings,
                                timestamp: now,
                                position: effectivePos,
                                address: effectiveAddr,
                                compassHeading: effectiveHeading,
                                gnss: effectiveGnss,
                                env: _currentEnv.hasData
                                    ? _currentEnv
                                    : _locationService.currentEnvironment,
                                shortHash: settings.showHash
                                    ? 'SHA256:9F4A1C2E...8B2E'
                                    : null,
                                photoNumber: settings.photoCounter,
                                previewScale: cardPreviewScale,
                                rightAligned: isRight,
                                maxWidth: math.max(180.0, maxStampWidth),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _previewHudBadge(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0x8A0F172A),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildPreviewSceneBackdrop() {
    final fallback = const CustomPaint(painter: _PreviewSurveyScenePainter());
    final photoFile = _previewPhotoFile;
    if (photoFile == null) return fallback;

    final webBytes = StorageService.instance.peekWebPhotoBytes(photoFile.path);
    if (webBytes != null) {
      return Image.memory(
        webBytes,
        fit: BoxFit.cover,
        cacheWidth: 640,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    if (kIsWeb || photoFile.path.startsWith('web://')) {
      return fallback;
    }
    return Image.file(
      photoFile,
      fit: BoxFit.cover,
      cacheWidth: 640,
      errorBuilder: (_, _, _) => fallback,
    );
  }

  Widget _buildPreviewStatusStrip(FulookColors c, SettingsModel settings) {
    final effectiveEnv = _currentEnv.hasData
        ? _currentEnv
        : _locationService.currentEnvironment;
    final chips = <String>[
      'Giao diện: ${settings.themeMode.displayName}',
      'Video: ${settings.videoQuality.displayName}',
      'Tọa độ: ${settings.coordinateFormat.tag}',
      if (settings.gridType != GridOverlayType.none)
        'Lưới: ${settings.gridType.displayName}',
      if (settings.showCounter)
        'Số #${settings.photoCounter.toString().padLeft(3, '0')}',
      if (settings.showSensorData)
        effectiveEnv.hasData
            ? effectiveEnv.formatted
            : (effectiveEnv.unavailableSummary ??
                'Cảm biến: Thiếu cảm biến/mạng'),
      if (settings.showAltitude &&
          _currentPosition != null &&
          !_locationService.currentAltitudeReading.isValid)
        'Cao độ: Chưa đạt chuẩn',
      if (settings.showHash) 'SHA-256',
      settings.saveOriginal ? 'Lưu gốc' : 'Chỉ lưu tem',
      settings.shutterSound ? 'Âm chụp' : 'Im lặng',
      if (settings.mirrorFrontCamera) 'Gương trước',
      if (settings.volumeKeyShutter) 'Nút âm lượng',
    ];

    return Wrap(
      key: const ValueKey('settings_preview_status_strip'),
      spacing: 4,
      runSpacing: 4,
      children: chips
          .map(
            (label) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2.5),
              decoration: BoxDecoration(
                color: c.bgControl,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.ink2,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildPortraitContent(
    FulookColors c,
    SettingsModel settings,
    double bottomPad,
  ) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final double maxPreviewH = math.max(
              92.0,
              math.min(152.0, constraints.maxHeight * 0.27),
            );
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: _buildLivePreviewDock(
                    c,
                    settings,
                    canvasHeight: maxPreviewH,
                  ),
                ),
                Expanded(
                  child: _buildSettingsListView(
                    c,
                    settings,
                    EdgeInsets.fromLTRB(16, 6, 16, bottomPad),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildLandscapeContent(
    FulookColors c,
    SettingsModel settings,
    double bottomPad,
  ) {
    return LayoutBuilder(
      builder: (context, outerConstraints) {
        final availW = math.min(outerConstraints.maxWidth, 980.0);
        final leftWidth = (availW * 0.42).clamp(240.0, 360.0);

        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: leftWidth,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(14, 10, 8, bottomPad),
                    child: LayoutBuilder(
                      builder: (context, leftConstraints) {
                        final double canvasH = math.max(
                          76.0,
                          math.min(176.0, leftConstraints.maxHeight - 118.0),
                        );
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildLivePreviewDock(
                              c,
                              settings,
                              canvasHeight: canvasH,
                              allowCollapse: false,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _buildSettingsListView(
                    c,
                    settings,
                    EdgeInsets.fromLTRB(8, 10, 14, bottomPad),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSettingsListView(
    FulookColors c,
    SettingsModel settings,
    EdgeInsets padding,
  ) {
    return ListView(
      padding: padding,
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
        _buildSectionLabel(
          c,
          'TEM GPS',
          trailing: StampStudioScreen.hasCustomStampSettings(settings)
              ? _buildResetPill(
                  c,
                  key: const ValueKey('settings_reset_watermark_btn'),
                  label: 'Đặt lại tem',
                  onTap: _confirmAndResetStampSettings,
                )
              : null,
        ),
        const SizedBox(height: 4),
        _buildWatermarkSection(c, settings),
        const SizedBox(height: 10),
        _insetDivider(c),
        const SizedBox(height: 14),
        _buildSectionLabel(
          c,
          'GIAO DIỆN',
          trailing: settings.themeMode != FulookThemeMode.soft
              ? _buildResetPill(
                  c,
                  key: const ValueKey('settings_reset_theme_btn'),
                  label: 'Đặt lại',
                  onTap: () => _controller.updateSettings(
                    themeMode: FulookThemeMode.soft,
                  ),
                )
              : null,
        ),
        const SizedBox(height: 10),
        _buildThemeSelector(c, settings),
        const SizedBox(height: 14),
        _insetDivider(c),
        const SizedBox(height: 14),
        _buildSectionLabel(
          c,
          'MÁY ẢNH & ĐỊNH VỊ',
          trailing: _hasCustomCameraSettings(settings)
              ? _buildResetPill(
                  c,
                  key: const ValueKey('settings_reset_camera_btn'),
                  label: 'Đặt lại',
                  onTap: _resetCameraSettings,
                )
              : null,
        ),
        const SizedBox(height: 4),
        ValueListenableBuilder<Position?>(
          valueListenable: _positionNotifier,
          builder: (context, _, _) => _buildCameraSection(c, settings),
        ),
        const SizedBox(height: 10),
        _insetDivider(c),
        const SizedBox(height: 14),
        _buildSectionLabel(c, 'LƯU TRỮ'),
        const SizedBox(height: 4),
        _buildStorageSection(c),
        const SizedBox(height: 10),
        _insetDivider(c),
        const SizedBox(height: 10),
        _buildResetAllSection(c, settings),
        const SizedBox(height: 16),
        Center(
          child: Text(
            '100% ngoại tuyến • Dữ liệu lưu cục bộ trên thiết bị',
            textAlign: TextAlign.center,
            style: TextStyle(color: c.muted, fontSize: 11),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(
    FulookColors c,
    SettingsModel settings, {
    bool compact = false,
  }) {
    final hasCustom = _hasAnyCustomSettings(settings);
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
          SizedBox(
            width: 40,
            height: 40,
            child: IconButton(
              key: const ValueKey('settings_header_reset_btn'),
              onPressed: _confirmAndResetAllSettings,
              tooltip: 'Khôi phục cài đặt mặc định',
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.restart_alt_rounded,
                color: hasCustom ? c.skyText : c.muted,
                size: 20,
              ),
            ),
          ),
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

  Widget _buildResetPill(
    FulookColors c, {
    Key? key,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: c.bgControl,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.restart_alt_rounded, size: 12.5, color: c.skyText),
            const SizedBox(width: 4),
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                color: c.skyText,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionLabel(
    FulookColors c,
    String title, {
    Widget? trailing,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.muted,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.7,
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing,
          ],
        ],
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
                        Hero(
                          tag: FulookHeroTags.settingsToHubCard,
                          child: Material(
                            type: MaterialType.transparency,
                            child: Text(
                              'GPS & Vệ tinh',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.ink,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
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
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !needsGpsAction
              ? const SizedBox.shrink()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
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
                ),
        ),
      ],
    );
  }

  Widget _buildWatermarkSection(FulookColors c, SettingsModel settings) {
    final styleName = StampStudioScreen.styleShortName(settings.watermarkStyle);
    final cornerName = settings.watermarkPosition.displayName;
    final effectiveEnv = _currentEnv.hasData
        ? _currentEnv
        : _locationService.currentEnvironment;
    final envSummary = FulookWatermarkFormatter.formatEnvironmentSummary(
      effectiveEnv,
    );
    final sensorSubtitle = envSummary.isNotEmpty
        ? envSummary
        : (settings.showSensorData
            ? (effectiveEnv.unavailableSummary ??
                'Đang kiểm tra cảm biến / thời tiết...')
            : 'Nhiệt độ & áp suất (cảm biến thực hoặc thời tiết)');

    return Column(
      children: [
        _buildSwitchRow(
          c,
          title: 'Hiển thị tem GPS',
          value: settings.showWatermark,
          onChanged: (v) => _controller.updateSettings(showWatermark: v),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Áp suất / Nhiệt độ',
          subtitle: sensorSubtitle,
          value: settings.showSensorData,
          onChanged: (v) {
            _controller.updateSettings(showSensorData: v);
            if (v) {
              _locationService.startEnvironmentMonitoring(force: true);
              unawaited(
                _locationService
                    .refreshEnvironmentNow(forceWeather: true)
                    .then((res) {
                  if (!mounted || !_controller.settings.showSensorData) return;
                  if (!res.hasData) {
                    ScaffoldMessenger.maybeOf(context)
                      ?..clearSnackBars()
                      ..showSnackBar(
                        SnackBar(
                          content: Text(
                            res.unavailableSummary ??
                                'Máy không có cảm biến áp kế/nhiệt độ — cần mạng để lấy thời tiết',
                          ),
                          duration: const Duration(seconds: 3),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                  }
                }),
              );
            }
          },
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Niêm phong SHA-256 trên tem',
          subtitle: 'Dấu vân tay SHA-256 chống chỉnh sửa ảnh & dữ liệu',
          value: settings.showHash,
          onChanged: (v) => _controller.updateSettings(showHash: v),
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

    final shutterSupported = SettingsController.isShutterSoundSupportedPlatform;
    final volumeSupported = SettingsController.isVolumeShutterSupportedPlatform;
    final levelAvailable = !kIsWeb && _locationService.hasLevelHardware;
    final hasAnchor = _locationService.hasDistanceAnchor;
    final anchorLabel = _locationService.anchorLabel?.trim() ?? '';
    final anchorSubtitle = hasAnchor
        ? (anchorLabel.isNotEmpty
            ? 'Đang neo: $anchorLabel'
            : 'Đã đặt mốc 0m trên máy')
        : 'Chưa đặt mốc 0m — đặt mốc ngay tại vị trí GPS';

    return Column(
      children: [
        _buildGridTypeRow(c, settings),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Chạm màn hình chụp',
          subtitle: 'Chạm trực tiếp vào khung ngắm camera để chụp nhanh',
          value: settings.touchToCapture,
          onChanged: (v) => _controller.updateSettings(touchToCapture: v),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Chụp nhanh 3 ảnh',
          subtitle: 'Chụp liên tiếp 3 ảnh trong một lần bấm nút chụp',
          value: settings.burstMode,
          onChanged: (v) => _controller.updateSettings(burstMode: v),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'La bàn nổi trên màn hình',
          subtitle: (!_locationService.hasCompassHardware ||
                  _locationService.isCompassUncalibrated)
              ? _locationService.compassUnavailableReason
              : 'Hiển thị hướng la bàn ở cạnh trên màn hình camera',
          value: settings.showCompassHud,
          onChanged: (v) {
            _controller.updateSettings(showCompassHud: v);
            if (v &&
                (!_locationService.hasCompassHardware ||
                    _locationService.isCompassUncalibrated)) {
              ScaffoldMessenger.maybeOf(context)
                ?..clearSnackBars()
                ..showSnackBar(
                  SnackBar(
                    content: Text(
                      _locationService.compassUnavailableReason ??
                          'Thiết bị không có cảm biến la bàn',
                    ),
                    duration: const Duration(seconds: 3),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
            }
          },
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 190),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !settings.showCompassHud
              ? const SizedBox.shrink()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _insetDivider(c),
                    _buildSwitchRow(
                      c,
                      title: 'Nền tối cho la bàn',
                      subtitle: 'Thêm nền mờ giúp chữ la bàn dễ đọc hơn ngoài nắng',
                      value: settings.compassHudBackground,
                      onChanged: (v) =>
                          _controller.updateSettings(compassHudBackground: v),
                    ),
                  ],
                ),
        ),
        _insetDivider(c),
        _buildColorFilterRow(c, settings),
        _insetDivider(c),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Đếm số thứ tự (#001)',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      settings.photoCounter != 1
                          ? 'Hiện tại: #${settings.photoCounter.toString().padLeft(3, '0')} • Tự tăng sau mỗi ảnh'
                          : 'Tự tăng #001, #002... trên tem sau mỗi ảnh chụp',
                      style: TextStyle(
                        color: c.ink2,
                        fontSize: 11.5,
                        height: 1.3,
                      ),
                    ),
                    if (settings.photoCounter != 1) ...[
                      const SizedBox(height: 4),
                      _buildResetPill(
                        c,
                        key: const ValueKey('settings_reset_counter_btn'),
                        label: 'Đặt lại #001',
                        onTap: () =>
                            _controller.updateSettings(photoCounter: 1),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FulookIosSwitch(
                value: settings.showCounter,
                onChanged: (v) => _controller.updateSettings(showCounter: v),
              ),
            ],
          ),
        ),
        _insetDivider(c),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Đo khoảng cách mốc 0m',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      anchorSubtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.ink2,
                        fontSize: 11.5,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        GestureDetector(
                          key: const ValueKey('settings_set_anchor_btn'),
                          behavior: HitTestBehavior.opaque,
                          onTap: _setAnchorFromSettings,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: c.skyTint,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              hasAnchor ? 'Cập nhật mốc 0m' : 'Đặt mốc 0m tại đây',
                              style: TextStyle(
                                color: c.skyText,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        if (hasAnchor)
                          _buildResetPill(
                            c,
                            key: const ValueKey('settings_clear_anchor_btn'),
                            label: 'Xóa mốc',
                            onTap: _clearAnchorFromSettings,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FulookIosSwitch(
                value: settings.showAnchorDistance,
                onChanged: (v) {
                  _controller.updateSettings(showAnchorDistance: v);
                  if (v && !_locationService.hasDistanceAnchor) {
                    ScaffoldMessenger.maybeOf(context)
                      ?..clearSnackBars()
                      ..showSnackBar(
                        SnackBar(
                          content: const Text(
                            'Chưa có mốc 0m — hãy bấm "Đặt mốc 0m tại đây" để hiển thị khoảng cách trên tem',
                          ),
                          action: SnackBarAction(
                            label: 'Đặt mốc',
                            onPressed: () => unawaited(_setAnchorFromSettings()),
                          ),
                          duration: const Duration(seconds: 3),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                  }
                },
              ),
            ],
          ),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Thước cân bằng',
          subtitle: !levelAvailable
              ? 'Thiết bị không có cảm biến cân bằng (hoặc đang chạy trên Web)'
              : 'Hiển thị thước cân bằng đường chân trời khi chụp',
          value: settings.showLevel,
          onChanged: (v) {
            _controller.updateSettings(showLevel: v);
            if (v && !levelAvailable) {
              ScaffoldMessenger.maybeOf(context)
                ?..clearSnackBars()
                ..showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Thước cân bằng cần cảm biến gia tốc trên thiết bị di động',
                    ),
                    duration: Duration(seconds: 3),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
            }
          },
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Lưu ảnh gốc',
          subtitle: settings.showWatermark
              ? 'Lưu thêm 1 bản ảnh gốc chưa gắn tem GPS vào thư viện'
              : 'Đang tắt tem GPS nên ảnh lưu mặc định đã là bản gốc',
          value: settings.saveOriginal,
          onChanged: (v) => _controller.updateSettings(saveOriginal: v),
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Âm thanh màn trập',
          subtitle: shutterSupported
              ? 'Phát tiếng màn trập khi chụp (theo âm lượng hệ thống)'
              : 'Chỉ hỗ trợ phát âm thanh màn trập trên thiết bị Android',
          value: settings.shutterSound,
          onChanged: (v) {
            _controller.updateSettings(shutterSound: v);
            if (v && !shutterSupported) {
              ScaffoldMessenger.maybeOf(context)
                ?..clearSnackBars()
                ..showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Âm thanh màn trập chỉ hoạt động trên thiết bị Android',
                    ),
                    duration: Duration(seconds: 3),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
            }
          },
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Chụp bằng nút Âm lượng',
          subtitle: volumeSupported
              ? 'Nhấn phím Tăng/Giảm âm lượng trên máy để chụp hoặc quay'
              : 'Chỉ hỗ trợ phím cứng trên thiết bị Android',
          value: settings.volumeKeyShutter,
          onChanged: (v) {
            _controller.updateSettings(volumeKeyShutter: v);
            if (v && !volumeSupported) {
              ScaffoldMessenger.maybeOf(context)
                ?..clearSnackBars()
                ..showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Chụp bằng phím Âm lượng chỉ khả dụng trên Android',
                    ),
                    duration: Duration(seconds: 3),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
            }
          },
        ),
        _insetDivider(c),
        _buildSwitchRow(
          c,
          title: 'Lật gương camera trước',
          subtitle: 'Lật xuôi ảnh selfie (dòng chữ trên tem vẫn giữ nguyên)',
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
                  if (settings.coordinateFormat != CoordinateFormat.dec) ...[
                    _buildResetPill(
                      c,
                      key: const ValueKey('settings_reset_coord_format_btn'),
                      label: 'Đặt lại DEC',
                      onTap: () => _controller.updateSettings(
                        coordinateFormat: CoordinateFormat.dec,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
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
              if (settings.colorFilter != CameraFilterPreset.none) ...[
                _buildResetPill(
                  c,
                  key: const ValueKey('settings_reset_filter_btn'),
                  label: 'Đặt lại',
                  onTap: () => _controller.updateSettings(
                    colorFilter: CameraFilterPreset.none,
                  ),
                ),
                const SizedBox(width: 8),
              ],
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
    final defaultQuality = _controller.clampVideoQuality(
      VideoQualityPreset.fhd1080,
    );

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
                if (settings.videoQuality != defaultQuality) ...[
                  const SizedBox(height: 4),
                  _buildResetPill(
                    c,
                    key: const ValueKey('settings_reset_video_quality_btn'),
                    label: 'Mặc định (${defaultQuality.displayName})',
                    onTap: () => _controller.updateSettings(
                      videoQuality: defaultQuality,
                    ),
                  ),
                ],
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

  Widget _buildResetAllSection(FulookColors c, SettingsModel settings) {
    final hasCustom = _hasAnyCustomSettings(settings);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const ValueKey('settings_reset_all_btn'),
        onTap: _confirmAndResetAllSettings,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: hasCustom ? c.dangerTint : c.bgControl,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.restart_alt_rounded,
                  color: hasCustom ? c.danger : c.muted,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Khôi phục cài đặt mặc định',
                      style: TextStyle(
                        color: hasCustom ? c.danger : c.ink2,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hasCustom
                          ? 'Đặt lại tem GPS, logo, giao diện và máy ảnh về ban đầu'
                          : 'Tất cả cài đặt đang ở mặc định',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.ink2, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSwitchRow(
    FulookColors c, {
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (subtitle != null) ...[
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
              ],
            ),
          ),
          const SizedBox(width: 12),
          FulookIosSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _PreviewSurveyScenePainter extends CustomPainter {
  const _PreviewSurveyScenePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final skyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF1D4ED8), Color(0xFF38BDF8), Color(0xFF93C5FD)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height * 0.62));
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height * 0.62),
      skyPaint,
    );

    // Warm sunlit horizon & ground
    final groundPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF334155), Color(0xFF1E293B)],
      ).createShader(
        Rect.fromLTWH(0, size.height * 0.58, size.width, size.height * 0.42),
      );
    canvas.drawRect(
      Rect.fromLTWH(0, size.height * 0.58, size.width, size.height * 0.42),
      groundPaint,
    );

    // Architectural block + warm sunlight accent so color filters show clearly
    final buildingPaint = Paint()..color = const Color(0xFFE2E8F0);
    canvas.drawRect(
      Rect.fromLTWH(
        size.width * 0.58,
        size.height * 0.24,
        size.width * 0.28,
        size.height * 0.38,
      ),
      buildingPaint,
    );

    final accentStripe = Paint()..color = const Color(0xFFF59E0B);
    canvas.drawRect(
      Rect.fromLTWH(
        size.width * 0.58,
        size.height * 0.24,
        size.width * 0.28,
        size.height * 0.05,
      ),
      accentStripe,
    );

    final treePaint = Paint()..color = const Color(0xFF10B981);
    canvas.drawCircle(
      Offset(size.width * 0.46, size.height * 0.52),
      size.height * 0.12,
      treePaint,
    );
    canvas.drawCircle(
      Offset(size.width * 0.36, size.height * 0.55),
      size.height * 0.09,
      Paint()..color = const Color(0xFF059669),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _PreviewGridPainter extends CustomPainter {
  final GridOverlayType type;

  const _PreviewGridPainter(this.type);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.48)
      ..strokeWidth = 0.9;

    if (type == GridOverlayType.thirds) {
      for (int i = 1; i <= 2; i++) {
        final x = size.width * (i / 3.0);
        final y = size.height * (i / 3.0);
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
        canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      }
    } else if (type == GridOverlayType.crosshair) {
      final cx = size.width / 2;
      final cy = size.height / 2;
      canvas.drawLine(Offset(cx - 14, cy), Offset(cx + 14, cy), paint);
      canvas.drawLine(Offset(cx, cy - 14), Offset(cx, cy + 14), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _PreviewGridPainter oldDelegate) =>
      oldDelegate.type != type;
}
