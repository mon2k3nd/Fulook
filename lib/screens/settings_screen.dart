import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/integrity_verify_screen.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/ad_service.dart';
import 'package:fulook/services/app_update_service.dart';
import 'package:fulook/services/daily_reminder_service.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/map_tile_cache_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/seasonal_icon_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_coach_marks.dart';
import 'package:fulook/widgets/fulook_feedback.dart';
import 'package:fulook/widgets/fulook_onboarding_sheet.dart';

import 'package:fulook/widgets/settings/app_update_screen.dart';
import 'package:fulook/widgets/settings/fulook_pro_comparison_screen.dart';
import 'package:fulook/widgets/settings/settings_section_widgets.dart';
import 'package:fulook/widgets/stamp_studio/custom_map_pin_picker_sheet.dart';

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
  final ScrollController _listScrollController = ScrollController();

  final GlobalKey _gpsSectionKey = GlobalKey();
  final GlobalKey _watermarkSectionKey = GlobalKey();
  final GlobalKey _cameraSectionKey = GlobalKey();
  final GlobalKey _storageSectionKey = GlobalKey();
  Timer? _coachTimer;
  OverlayEntry? _coachOverlayEntry;

  StreamSubscription<GpsStatus>? _gpsStatusSub;
  StreamSubscription<Position>? _positionSub;
  StreamSubscription<GnssSnapshot>? _gnssSub;
  StreamSubscription<double?>? _headingSub;

  StreamSubscription<bool>? _anchorSub;

  final ValueNotifier<GpsStatus> _gpsStatusNotifier = ValueNotifier<GpsStatus>(
    GpsStatus.searching,
  );
  final ValueNotifier<Position?> _positionNotifier = ValueNotifier<Position?>(
    null,
  );
  final ValueNotifier<GnssSnapshot> _gnssNotifier =
      ValueNotifier<GnssSnapshot>(const GnssSnapshot());
  final ValueNotifier<double?> _headingNotifier = ValueNotifier<double?>(null);
  final ValueNotifier<DateTime> _nowNotifier = ValueNotifier<DateTime>(
    DateTime.now(),
  );
  final ValueNotifier<int> _subScreenSyncNotifier = ValueNotifier<int>(0);

  GpsStatus get _gpsStatus => _gpsStatusNotifier.value;
  Position? get _currentPosition => _positionNotifier.value;
  GnssSnapshot get _currentGnss => _gnssNotifier.value;

  StorageStats? _storageStats;
  int _originalsCount = 0;
  int _originalsBytes = 0;
  int _pdfCount = 0;
  int _pdfBytes = 0;
  int _tempCacheBytes = 0;
  bool _loadingStorage = false;
  bool _purgingOriginals = false;
  bool _isAdBannerVisible = false;

  Timer? _clockTimer;
  String _appVersion = '1.0.5';
  int _cacheBytes = 0;


  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onSettingsChanged);

    _gpsStatusNotifier.value = _locationService.gpsStatus;
    _positionNotifier.value = _locationService.currentPosition;
    _gnssNotifier.value = _locationService.currentGnss;
    _headingNotifier.value =
        _locationService.effectiveHeading(_currentPosition);

    _storageStats = StorageService.instance.peekCachedStats;

    _gpsStatusSub = _locationService.statusStream.listen((status) {
      if (mounted) _gpsStatusNotifier.value = status;
    });
    _positionSub = _locationService.positionStream.listen((pos) {
      if (mounted) {
        _positionNotifier.value = pos;
        _headingNotifier.value = _locationService.effectiveHeading(pos);
      }
    });
    _gnssSub = _locationService.gnssStream.listen((gnss) {
      if (mounted) _gnssNotifier.value = gnss;
    });
    _headingSub = _locationService.headingStream.listen((_) {
      if (mounted) {
        _headingNotifier.value =
            _locationService.effectiveHeading(_currentPosition);
      }
    });
    _anchorSub = _locationService.anchorStream.listen((_) {
      if (mounted) setState(() {});
    });


    if (_controller.settings.showSensorData) {
      _locationService.startEnvironmentMonitoring(force: true);
    }

    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) _nowNotifier.value = DateTime.now();
    });

    _loadStorageStats();
    unawaited(_loadDailyReminderStatus());
    unawaited(_loadAppVersion());
    unawaited(_loadCacheSize());
    unawaited(_controller.probeHardwareVideoCapabilitiesIfNeeded());
    _coachTimer = Timer(
      const Duration(milliseconds: 450),
      _maybeShowSettingsCoachMarks,
    );
  }

  void _removeCoachOverlay() {
    _coachOverlayEntry?.remove();
    _coachOverlayEntry = null;
  }

  Future<void> _maybeShowSettingsCoachMarks() async {
    if (!mounted ||
        _coachOverlayEntry != null ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    if (!await FulookCoachMarksOverlay.shouldShowForScreen('settings')) return;
    if (!mounted ||
        _coachOverlayEntry != null ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    final steps = <CoachMarkStep>[
      if (_gpsSectionKey.currentContext != null)
        CoachMarkStep(
          targetKey: _gpsSectionKey,
          title: AppStrings.t('Vị trí & Ngoại tuyến', 'Location & Offline'),
          description: AppStrings.t(
            'Kiểm tra tín hiệu GPS và mở Trung tâm Ngoại tuyến',
            'Check GPS signal and open Offline Hub',
          ),
        ),
      if (_watermarkSectionKey.currentContext != null)
        CoachMarkStep(
          targetKey: _watermarkSectionKey,
          title: AppStrings.t('Tem GPS / Studio Tem', 'GPS Stamp / Stamp Studio'),
          description: AppStrings.t(
            'Tùy chỉnh bố cục, thông tin và logo đóng lên ảnh',
            'Customize layout, fields, and logo stamped on photos',
          ),
        ),
      if (_cameraSectionKey.currentContext != null)
        CoachMarkStep(
          targetKey: _cameraSectionKey,
          title: AppStrings.t('Máy ảnh', 'Camera'),
          description: AppStrings.t(
            'Thiết lập chất lượng video, chống rung và âm thanh',
            'Configure video quality, stabilization, and sound',
          ),
        ),
      if (_storageSectionKey.currentContext != null)
        CoachMarkStep(
          targetKey: _storageSectionKey,
          title: AppStrings.t('Lưu trữ', 'Storage'),
          description: AppStrings.t(
            'Theo dõi dung lượng ảnh, PDF, bản đồ và dọn bộ nhớ',
            'Monitor photo, PDF, and map storage and free up space',
          ),
        ),
    ];
    if (steps.isEmpty) return;
    await FulookCoachMarksOverlay.markScreenSeen('settings');
    if (!mounted ||
        _coachOverlayEntry != null ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;

    _coachOverlayEntry = OverlayEntry(
      builder: (_) => FulookCoachMarksOverlay(
        steps: steps,
        onFinish: _removeCoachOverlay,
      ),
    );
    overlay.insert(_coachOverlayEntry!);
  }



  @override
  void dispose() {
    _coachTimer?.cancel();
    _removeCoachOverlay();
    WidgetsBinding.instance.removeObserver(this);
    _controller.cancelHardwareVideoCapabilityProbe();
    _clockTimer?.cancel();
    _gpsStatusSub?.cancel();
    _positionSub?.cancel();
    _gnssSub?.cancel();
    _headingSub?.cancel();
    _anchorSub?.cancel();
    _gpsStatusNotifier.dispose();
    _positionNotifier.dispose();
    _gnssNotifier.dispose();
    _headingNotifier.dispose();
    _nowNotifier.dispose();
    _subScreenSyncNotifier.dispose();
    _listScrollController.dispose();
    _controller.removeListener(_onSettingsChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshGpsAfterSettingsReturn();
      unawaited(_loadDailyReminderStatus());
    }
  }

  Future<void> _loadAppVersion() async {
    try {
      await AppUpdateService.instance.init();
      final ver = AppUpdateService.instance.versionName.trim();
      if (ver.isNotEmpty && mounted) {
        setState(() => _appVersion = ver);
      }
    } catch (_) {}
  }

  Future<void> _loadCacheSize() async {
    final bytes = await MapTileCacheService.instance.getDiskCacheBytes();
    if (mounted) {
      setState(() => _cacheBytes = bytes);
    }
  }

  Future<void> _openCacheScreen() async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => const _CacheManagementScreen(),
      ),
    );
    await _loadStorageStats();
  }

  Future<void> _openVersionUpdateScreen() async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => const AppVersionUpdateScreen(),
      ),
    );
  }

  Future<void> _loadStorageStats({bool userInitiated = false}) async {
    if (userInitiated && mounted) {
      HapticFeedback.selectionClick();
      setState(() => _loadingStorage = true);
      _subScreenSyncNotifier.value++;
    }
    try {
      final results = await Future.wait<dynamic>([
        StorageService.instance.getLocalStorageStats(),
        StorageService.instance.getOriginalsStats(),
        StorageService.instance.getSavedPdfs(),
        MapTileCacheService.instance.getDiskCacheBytes(),
        _measureAppTempDirBytes(),
      ]);
      final stats = results[0] as StorageStats;
      final orig = results[1] as ({int count, int bytes});
      final pdfs = results[2] as List<File>;
      final mapBytes = results[3] as int;
      final tempBytes = results[4] as int;
      int pdfBytes = 0;
      for (final f in pdfs) {
        try {
          pdfBytes += await f.length();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _storageStats = stats;
        _originalsCount = orig.count;
        _originalsBytes = orig.bytes;
        _pdfCount = pdfs.length;
        _pdfBytes = pdfBytes;
        _cacheBytes = mapBytes;
        _tempCacheBytes = tempBytes;
        _loadingStorage = false;
      });
      _subScreenSyncNotifier.value++;
    } catch (_) {
      if (mounted) {
        setState(() => _loadingStorage = false);
        _subScreenSyncNotifier.value++;
      }
    }
  }

  Future<void> _refreshGpsAfterSettingsReturn() async {
    await _locationService.checkAndRequestPermission();
    if (mounted) {
      _gpsStatusNotifier.value = _locationService.gpsStatus;
      _positionNotifier.value = _locationService.currentPosition;
      _gnssNotifier.value = _locationService.currentGnss;
      _headingNotifier.value =
          _locationService.effectiveHeading(_currentPosition);
    }
  }

  void _onSettingsChanged() {

    if (mounted) setState(() {});
  }

  void _openOfflineHub({
    OfflineHubSection section = OfflineHubSection.gnss,
  }) {
    HapticFeedback.lightImpact();
    Navigator.of(context)
        .push<void>(
          FulookTransitions.slideFadeRoute<void>(
            page: OfflineHubScreen(initialSection: section),
          ),
        )
        .then((_) => _loadStorageStats());
  }

  void _openIntegrityVerifyScreen() {
    HapticFeedback.lightImpact();
    Navigator.of(context).push<void>(
      FulookTransitions.slideFadeRoute<void>(
        page: const IntegrityVerifyScreen(),
      ),
    );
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
      
          setState(() {});
          if (_controller.settings.showSensorData) {
            _locationService.startEnvironmentMonitoring(force: true);
          }
        });
  }

  void _showSnack(
    String message, {
    Duration duration = const Duration(seconds: 2),
    bool floating = true,
    SnackBarAction? action,
    FulookFeedbackTone tone = FulookFeedbackTone.info,
  }) {
    if (!mounted) return;
    if (action == null) {
      FulookFeedback.show(
        context,
        message,
        tone: tone,
        duration: duration,
      );
      return;
    }
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: duration,
          behavior: floating ? SnackBarBehavior.floating : null,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          action: action,
        ),
      );
  }

  bool _hasCustomCameraSettings(SettingsModel s) {
    final defaultVideo = _controller.clampVideoQuality(
      VideoQualityPreset.fhd1080,
    );
    return s.gridType != GridOverlayType.none ||
        s.burstMode ||
        s.saveOriginal ||
        s.shutterSound ||
        !s.volumeKeyShutter ||
        s.mirrorFrontCamera ||
        s.videoQuality != defaultVideo ||
        s.aspectRatio != CameraAspectRatio.ratio4_3 ||
        s.colorFilter != CameraFilterPreset.none;
  }

  bool _hasAnyCustomSettings(SettingsModel s) {
    const def = SettingsModel();
    return StampStudioScreen.hasCustomStampSettings(s) ||
        s.themeMode != def.themeMode ||
        s.language != def.language ||
        s.dailyReminderEnabled != def.dailyReminderEnabled ||
        s.photoQuality != def.photoQuality ||
        s.videoFps != def.videoFps ||
        s.videoStabilization != def.videoStabilization ||
        s.fieldGloveMode != def.fieldGloveMode ||
        s.offlineMode != def.offlineMode ||
        _hasCustomCameraSettings(s);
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
          AppStrings.t('Đặt lại tem GPS mặc định?', 'Reset GPS stamp to defaults?'),
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          AppStrings.t(
            'Kiểu tem, logo, màu sắc và dữ liệu hiển thị sẽ trở về mặc định.',
            'Stamp style, logo, colors, and visible fields will reset to defaults.',
          ),
          style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(AppStrings.current.cancel, style: TextStyle(color: c.ink2)),
          ),
          TextButton(
            key: const ValueKey('settings_confirm_reset_watermark_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: c.danger),
            child: Text(
              AppStrings.current.reset,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await StampStudioScreen.resetAllStampSettings(_controller);
    _showSnack(
      AppStrings.t(
        'Đã đặt lại tem GPS về mặc định',
        'GPS stamp reset to defaults',
      ),
    );
  }

  Future<void> _confirmAndResetCameraSettings() async {
    HapticFeedback.selectionClick();
    final c = context.fulook;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: c.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          AppStrings.t('Đặt lại máy ảnh & định vị?', 'Reset camera & location?'),
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          AppStrings.t(
            'Lưới, chụp nhanh, lưu ảnh gốc, chất lượng video và bộ lọc màu sẽ trở về mặc định.',
            'Grid, burst, save original, video quality, and color filter will reset to defaults.',
          ),
          style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(AppStrings.current.cancel, style: TextStyle(color: c.ink2)),
          ),
          TextButton(
            key: const ValueKey('settings_confirm_reset_camera_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: c.danger),
            child: Text(
              AppStrings.current.reset,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _resetCameraSettings();
  }

  Future<void> _resetCameraSettings() async {
    final defaultVideo = _controller.clampVideoQuality(
      VideoQualityPreset.fhd1080,
    );
    await _controller.updateSettings(
      gridType: GridOverlayType.none,
      burstMode: false,
      saveOriginal: false,
      shutterSound: false,
      volumeKeyShutter: true,
      mirrorFrontCamera: false,
      videoQuality: defaultVideo,
      aspectRatio: CameraAspectRatio.ratio4_3,
      colorFilter: CameraFilterPreset.none,
    );
    _showSnack(
      AppStrings.t('Đã đặt lại cài đặt máy ảnh', 'Camera settings reset'),
    );
  }

  Future<void> _confirmAndResetAllSettings() async {
    HapticFeedback.selectionClick();
    if (!_hasAnyCustomSettings(_controller.settings)) {
      _showSnack(
        AppStrings.t(
          'Tất cả cài đặt đang ở mặc định',
          'All settings are already at defaults',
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
          AppStrings.t(
            'Khôi phục cài đặt mặc định?',
            'Restore default settings?',
          ),
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          AppStrings.t(
            'Toàn bộ tùy chỉnh tem GPS, logo, giao diện và máy ảnh sẽ được đưa về mặc định. Ảnh và video đã lưu sẽ không bị xóa.',
            'All GPS stamp, logo, appearance, and camera customizations will reset to defaults. Saved photos and videos will not be deleted.',
          ),
          style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(AppStrings.current.cancel, style: TextStyle(color: c.ink2)),
          ),
          TextButton(
            key: const ValueKey('settings_confirm_reset_all_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: c.danger),
            child: Text(
              AppStrings.t('Khôi phục', 'Restore'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _controller.resetToDefaults();
    _showSnack(
      AppStrings.t(
        'Đã khôi phục tất cả cài đặt mặc định',
        'All settings restored to defaults',
      ),
    );
  }

  String _gpsSubtitle() {
    final satStr = _currentGnss.totalCount > 0
        ? AppStrings.t(
            '${_currentGnss.usedCount}/${_currentGnss.totalCount} vệ tinh',
            '${_currentGnss.usedCount}/${_currentGnss.totalCount} satellites',
          )
        : null;
    switch (_gpsStatus) {
      case GpsStatus.locked:
        final acc = (_currentPosition != null &&
                _currentPosition!.accuracy.isFinite &&
                _currentPosition!.accuracy > 0)
            ? '±${_currentPosition!.accuracy.round()}m'
            : null;
        return [
          AppStrings.t('Đã khóa vị trí', 'Location locked'),
          ?acc,
          ?satStr,
        ].join(' • ');
      case GpsStatus.searching:
        return satStr != null
            ? AppStrings.t('Đang tìm • $satStr', 'Searching • $satStr')
            : AppStrings.t('Đang tìm tín hiệu GPS', 'Searching for GPS signal');
      case GpsStatus.disabled:
        return AppStrings.t('GPS đang tắt', 'GPS is off');
      case GpsStatus.denied:
        return AppStrings.t('Chưa cấp quyền vị trí', 'Location permission denied');
    }
  }

  String _formatStorageBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    if (bytes < 1024 * 1024) {
      final kb = bytes / 1024.0;
      return kb < 10 ? '${kb.toStringAsFixed(1)} KB' : '${kb.round()} KB';
    }
    final mb = bytes / (1024.0 * 1024.0);
    if (mb >= 1024) return '${(mb / 1024.0).toStringAsFixed(2)} GB';
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final settings = _controller.settings;
    final safePadding = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final isCompactBar = size.height < 460;
    final isLandscapeSplit = size.width > size.height && size.width >= 560;
    final bottomPad = _isAdBannerVisible
        ? 16.0
        : math.max(safePadding.bottom, 16.0) + 12.0;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: fulookSystemUiOverlay(settings.themeMode),
      child: Scaffold(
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
            FulookAdBanner(
              showOfflineHouseCard: true,
              backgroundColor: c.bgChrome,
              padding: EdgeInsets.only(bottom: safePadding.bottom),
              onAdVisibilityChanged: (visible) {
                if (mounted && _isAdBannerVisible != visible) {
                  setState(() => _isAdBannerVisible = visible);
                }
              },
            ),
          ],
        ),
      ),
      ),
    );
  }

  Future<void> _openFullProComparisonScreen() async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push<void>(
      FulookTransitions.slideFadeRoute<void>(
        page: const FulookProComparisonScreen(),
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _buildProBanner(FulookColors c) {
    return ListenableBuilder(
      listenable: ProService.instance,
      builder: (context, _) {
        final isPaidPro = ProService.instance.hasPaidPro;
        final isPro = ProService.instance.isPro;
        return Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('settings_pro_card'),
            onTap: _openFullProComparisonScreen,
            child: Ink(
              decoration: BoxDecoration(
                gradient: isPro
                    ? null
                    : LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [c.skyDeep, c.sky],
                      ),
                color: isPro ? c.skyTint : null,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: isPro
                      ? c.skyDeep.withValues(alpha: 0.30)
                      : Colors.white.withValues(alpha: 0.14),
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: isPro
                          ? c.skyDeep.withValues(alpha: 0.14)
                          : Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      isPro
                          ? Icons.verified_rounded
                          : Icons.workspace_premium_rounded,
                      color: isPro ? c.skyDeep : c.onAccent,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isPaidPro
                              ? AppStrings.t(
                                  'Fulook Pro đã kích hoạt',
                                  'Fulook Pro Active',
                                )
                              : 'Fulook Pro',
                          style: TextStyle(
                            color: isPro ? c.ink : c.onAccent,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isPro
                              ? AppStrings.t(
                                  'Không quảng cáo · Xem toàn bộ tính năng đã mở khóa',
                                  'Ad-free · View all unlocked features',
                                )
                              : AppStrings.t(
                                  'Xem toàn bộ tính năng Free & Pro · Mở khóa ngay',
                                  'Compare all Free & Pro features · Upgrade',
                                ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isPro
                                ? c.ink2
                                : c.onAccent.withValues(alpha: 0.90),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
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
                      color: isPro
                          ? c.skyDeep.withValues(alpha: 0.14)
                          : Colors.white.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      isPro
                          ? 'PRO'
                          : AppStrings.t('Chi tiết', 'Details'),
                      style: TextStyle(
                        color: isPro ? c.skyDeep : c.onAccent,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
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
        child: _buildSettingsListView(
          c,
          settings,
          EdgeInsets.fromLTRB(16, 12, 16, bottomPad),
        ),
      ),
    );
  }

  Widget _buildLandscapeContent(
    FulookColors c,
    SettingsModel settings,
    double bottomPad,
  ) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: _buildSettingsListView(
          c,
          settings,
          EdgeInsets.fromLTRB(16, 10, 16, bottomPad),
        ),
      ),
    );
  }

  Widget _buildCardFromRows(
    FulookColors c,
    List<({String keywords, Widget row})> items,
  ) {
    return _buildSectionCard(
      c,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < items.length; i++) ...[
            if (i > 0) _insetDivider(c),
            items[i].row,
          ],
        ],
      ),
    );
  }

  Future<void> _openSubSettingsScreen({
    required String title,
    String Function()? titleBuilder,
    required Widget Function(
      BuildContext ctx,
      FulookColors c,
      SettingsModel settings,
    ) builder,
    Widget? Function(BuildContext ctx, FulookColors c, SettingsModel settings)?
        trailingBuilder,
  }) async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push<void>(
      FulookTransitions.slideFadeRoute<void>(
        page: _SettingsSubPageScaffold(
          title: title,
          titleBuilder: titleBuilder,
          controller: _controller,
          syncListenable: _subScreenSyncNotifier,
          trailingBuilder: trailingBuilder,
          bodyBuilder: builder,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  void _openAppearanceLanguagePage() {
    unawaited(
      _openSubSettingsScreen(
        title: AppStrings.t('Giao diện & Ngôn ngữ', 'Appearance & Language'),
        titleBuilder: () =>
            AppStrings.t('Giao diện & Ngôn ngữ', 'Appearance & Language'),
        trailingBuilder: (_, c, s) => s.themeMode != FulookThemeMode.soft
            ? _buildSectionResetButton(
                c,
                key: const ValueKey('settings_reset_theme_btn'),
                onTap: () =>
                    _controller.updateSettings(themeMode: FulookThemeMode.soft),
              )
            : null,
        builder: (_, c, s) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildSectionHeader(c, AppStrings.t('GIAO DIỆN', 'APPEARANCE')),
            const SizedBox(height: 6),
            _buildThemeLivePreviewCard(c, s),
            const SizedBox(height: 10),
            _buildSectionCard(
              c,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: _buildThemeSelector(c, s),
              ),
            ),
            const SizedBox(height: 16),
            _buildSectionHeader(
              c,
              AppStrings.t('BIỂU TƯỢNG THEO MÙA', 'SEASONAL APP ICON'),
            ),
            const SizedBox(height: 6),
            _buildSectionCard(
              c,
              child: StatefulBuilder(
                builder: (ctx, setLocalState) {
                  return ValueListenableBuilder<SeasonalIconId>(
                    valueListenable:
                        SeasonalIconService.instance.activeIconNotifier,
                    builder: (_, activeIcon, _) {
                      final svc = SeasonalIconService.instance;
                      final enabled = svc.userAutoEnabled;
                      final occasion = svc.activeOccasionName;
                      final subtitle = enabled
                          ? (occasion != null && occasion.isNotEmpty
                              ? AppStrings.t(
                                  'Đang áp dụng: $occasion (${activeIcon.displayName})',
                                  'Active: $occasion (${activeIcon.displayName})',
                                )
                              : AppStrings.t(
                                  'Tự đổi vào Tết, Trung Thu, 2/9, 30/4 & Giáng Sinh',
                                  'Auto-switches for Tet, Mid-Autumn, National Day & Christmas',
                                ))
                          : AppStrings.t(
                              'Đang giữ biểu tượng Nguyên bản',
                              'Keeping classic Fulook icon',
                            );
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: c.bgElevated,
                                borderRadius: BorderRadius.circular(11),
                                border: Border.all(color: c.hairline),
                              ),
                              child: Image.asset(
                                svc.activeInAppAssetPath,
                                fit: BoxFit.contain,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    AppStrings.t(
                                      'Tự động đổi biểu tượng lễ Tết',
                                      'Auto seasonal holiday icon',
                                    ),
                                    style: TextStyle(
                                      color: c.ink,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    subtitle,
                                    style: TextStyle(
                                      color: c.muted,
                                      fontSize: 12,
                                      height: 1.3,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            FulookIosSwitch(
                              key: const ValueKey(
                                'settings_seasonal_icon_switch',
                              ),
                              value: enabled,
                              onChanged: (next) async {
                                HapticFeedback.selectionClick();
                                await svc.setUserAutoEnabled(next);
                                setLocalState(() {});
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            _buildSectionHeader(
              c,
              AppStrings.current.languageSectionTitle.toUpperCase(),
            ),
            const SizedBox(height: 6),
            _buildSectionCard(
              c,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: _buildLanguageSelector(c, s),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openCameraSettingsPage() {
    unawaited(
      _openSubSettingsScreen(
        title: AppStrings.t('Máy ảnh', 'Camera'),
        trailingBuilder: (_, c, s) => _hasCustomCameraSettings(s)
            ? _buildSectionResetButton(
                c,
                key: const ValueKey('settings_reset_camera_btn'),
                onTap: _confirmAndResetCameraSettings,
              )
            : null,
        builder: (_, c, s) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildCardFromRows(c, _buildCameraRows(c, s)),
          ],
        ),
      ),
    );
  }

  void _openStampLocationPage() {
    unawaited(
      _openSubSettingsScreen(
        title: AppStrings.t('Tem GPS', 'GPS Stamp'),
        trailingBuilder: (_, c, s) =>
            StampStudioScreen.hasCustomStampSettings(s)
                ? _buildSectionResetButton(
                    c,
                    key: const ValueKey('settings_reset_watermark_btn'),
                    onTap: _confirmAndResetStampSettings,
                  )
                : null,
        builder: (_, c, s) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListenableBuilder(
              listenable: ProService.instance,
              builder: (_, _) {
                if (ProService.instance.isPro ||
                    !ProService.hasProOnlyStampSettings(s)) {
                  return const SizedBox.shrink();
                }
                return Container(
                  key: const ValueKey('settings_stamp_pro_preview_banner'),
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.workspace_premium_rounded,
                        size: 18,
                        color: Color(0xFFD97706),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          AppStrings.t(
                            'Đang xem thử tính năng Pro — có thể dùng thử tự do, yêu cầu Pro khi bấm chụp.',
                            'Previewing Pro features — try freely, Pro is required when capturing.',
                          ),
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      TextButton(
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          unawaited(ProService.revertProCaptureSettingsToFree());
                        },
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: Text(
                          AppStrings.t('Tắt Pro', 'Free'),
                          style: const TextStyle(
                            color: Color(0xFFD97706),
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            _buildCardFromRows(
              c,
              _buildWatermarkRows(c, s),
            ),
          ],
        ),
      ),
    );
  }

  void _openStorageSettingsPage() {
    unawaited(
      _openSubSettingsScreen(
        title: AppStrings.t('Lưu trữ & Dữ liệu', 'Storage & Data'),
        builder: (_, c, _) => _buildStorageSection(c),
      ),
    );
  }

  Widget _buildDestinationHero(
    FulookColors c, {
    required IconData icon,
    required String title,
    required String description,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.hairline, width: 0.9),
      ),
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: c.skyTint,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(icon, color: c.skyDeep, size: 28),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: c.ink,
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            description,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: c.ink2,
              fontSize: 12.5,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  void _openNotificationSettingsPage() {
    unawaited(
      _openSubSettingsScreen(
        title: AppStrings.t('Thông báo & Âm thanh', 'Notifications & Sound'),
        builder: (_, c, s) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildDestinationHero(
              c,
              icon: Icons.notifications_active_rounded,
              title: AppStrings.t(
                'Thông báo & Âm thanh',
                'Notifications & Sound',
              ),
              description: AppStrings.t(
                'Tùy chỉnh thông báo tổng kết ảnh cuối ngày, dự báo thời tiết ngày mai và âm thanh màn trập khi chụp.',
                'Manage evening photo summary, tomorrow’s weather forecast notifications, and camera shutter sound.',
              ),
            ),
            const SizedBox(height: 14),
            _buildSectionCard(
              c,
              child: _buildDailyReminderSection(c),
            ),
            const SizedBox(height: 14),
            _buildSectionCard(
              c,
              child: _buildShutterSoundRow(c, s),
            ),
          ],
        ),
      ),
    );
  }

  String _appearanceSummary(SettingsModel settings) {
    final langLabel = settings.language == AppLanguage.system
        ? AppStrings.t('Theo hệ thống', 'System')
        : AppStrings.nativeNameFor(settings.language);
    return '${settings.themeMode.displayName} · $langLabel';
  }

  String _cameraSummary(SettingsModel settings) {
    return '${settings.aspectRatio.displayName} · ${settings.photoQuality.displayName}';
  }

  String _stampSummary(SettingsModel settings) {
    return settings.showWatermark
        ? '${StampStudioScreen.styleShortName(settings.watermarkStyle)} · ${settings.watermarkPosition.displayName}'
        : AppStrings.t('Đang tắt', 'Off');
  }

  Widget _buildSettingsListView(
    FulookColors c,
    SettingsModel settings,
    EdgeInsets padding,
  ) {
    final infoCard = _buildCardFromRows(c, _buildInfoAndSupportRows(c));
    return SingleChildScrollView(
      controller: _listScrollController,
      padding: padding,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildProBanner(c),
              const SizedBox(height: 16),
              _buildSectionHeader(
                c,
                AppStrings.t('CÀI ĐẶT', 'SETTINGS'),
              ),
              const SizedBox(height: 6),
              _buildSectionCard(
                c,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SettingsNavRow(
                      key: const ValueKey('settings_cat_appearance'),
                      icon: Icons.palette_outlined,
                      title: AppStrings.t(
                        'Giao diện & Ngôn ngữ',
                        'Appearance & Language',
                      ),
                      subtitle: _appearanceSummary(settings),
                      onTap: _openAppearanceLanguagePage,
                    ),
                    _insetDivider(c),
                    KeyedSubtree(
                      key: _cameraSectionKey,
                      child: SettingsNavRow(
                        key: const ValueKey('settings_cat_camera'),
                        icon: Icons.camera_alt_outlined,
                        title: AppStrings.t('Máy ảnh', 'Camera'),
                        subtitle: _cameraSummary(settings),
                        onTap: _openCameraSettingsPage,
                      ),
                    ),
                    _insetDivider(c),
                    KeyedSubtree(
                      key: _watermarkSectionKey,
                      child: SettingsNavRow(
                        key: const ValueKey('settings_cat_stamp'),
                        icon: Icons.verified_outlined,
                        title: AppStrings.t('Tem GPS', 'GPS Stamp'),
                        subtitle: _stampSummary(settings),
                        onTap: _openStampLocationPage,
                      ),
                    ),
                    _insetDivider(c),
                    KeyedSubtree(
                      key: _storageSectionKey,
                      child: SettingsNavRow(
                        key: const ValueKey('settings_cat_storage'),
                        icon: Icons.storage_rounded,
                        title: AppStrings.t(
                          'Lưu trữ & Dữ liệu',
                          'Storage & Data',
                        ),
                        subtitle: _storageStats != null
                            ? '${_formatStorageBytes(_storageStats!.totalBytes)} · ${_storageStats!.photoCount} ${AppStrings.t('ảnh', 'photos')}'
                            : null,
                        onTap: _openStorageSettingsPage,
                      ),
                    ),
                    _insetDivider(c),
                    SettingsNavRow(
                      key: const ValueKey('settings_cat_notifications'),
                      icon: Icons.notifications_none_rounded,
                      title: AppStrings.t(
                        'Thông báo & Âm thanh',
                        'Notifications & Sound',
                      ),
                      subtitle: _dailyReminderEnabled
                          ? AppStrings.t('Đang bật', 'On')
                          : AppStrings.t('Đang tắt', 'Off'),
                      onTap: _openNotificationSettingsPage,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _buildSectionHeader(
                c,
                AppStrings.t('VỊ TRÍ & BẢO MẬT', 'LOCATION & SECURITY'),
              ),
              const SizedBox(height: 6),
              _buildSectionCard(
                c,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListenableBuilder(
                      listenable: Listenable.merge([
                        _gpsStatusNotifier,
                        _gnssNotifier,
                      ]),
                      builder: (context, _) => KeyedSubtree(
                        key: _gpsSectionKey,
                        child: SettingsNavRow(
                          key: const ValueKey('settings_loc_gnss_row'),
                          icon: Icons.satellite_alt_rounded,
                          title: AppStrings.t('GPS & Vệ tinh', 'GPS & Satellites'),
                          subtitle: _gpsSubtitle(),
                          onTap: () =>
                              _openOfflineHub(section: OfflineHubSection.gnss),
                        ),
                      ),
                    ),
                    _insetDivider(c),
                    SettingsNavRow(
                      key: const ValueKey('settings_loc_places_row'),
                      icon: Icons.place_outlined,
                      title: AppStrings.t(
                        'Mốc 0m & Địa điểm',
                        '0m Anchor & Places',
                      ),
                      onTap: () =>
                          _openOfflineHub(section: OfflineHubSection.field),
                    ),
                    _insetDivider(c),
                    SettingsNavRow(
                      key: const ValueKey('settings_loc_security_row'),
                      icon: Icons.verified_user_outlined,
                      title: AppStrings.t(
                        'Kiểm tra tính toàn vẹn',
                        'Integrity Verification',
                      ),
                      subtitle: AppStrings.t(
                        'Xác thực ảnh/video & kiểm định thư viện',
                        'Verify photos/videos & audit library',
                      ),
                      onTap: _openIntegrityVerifyScreen,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _buildSectionHeader(
                c,
                AppStrings.t('HỖ TRỢ & THÔNG TIN', 'SUPPORT & INFO'),
              ),
              const SizedBox(height: 6),
              infoCard,
              const SizedBox(height: 12),
              _buildResetAllSection(c, settings),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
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
      height: compact ? 48 : 52,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            height: 44,
            child: IconButton(
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pop();
              },
              tooltip: AppStrings.t('Quay lại', 'Back'),
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.arrow_back_ios_new_rounded,
                color: c.ink,
                size: 20,
              ),
            ),
          ),
          Expanded(
            child: Text(
              AppStrings.t('Cài đặt', 'Settings'),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.ink,
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
          ),
          SizedBox(
            width: 44,
            height: 44,
            child: PopupMenuButton<String>(
              key: const ValueKey('settings_header_more_btn'),
              tooltip: AppStrings.t('Tùy chọn khác', 'More options'),
              padding: EdgeInsets.zero,
              color: c.bgCard,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: c.hairline, width: 0.9),
              ),
              icon: Icon(
                Icons.more_horiz_rounded,
                color: c.ink,
                size: 22,
              ),
              onSelected: (value) {
                HapticFeedback.selectionClick();
                if (value == 'studio') {
                  _openStampStudio();
                } else if (value == 'hub') {
                  _openOfflineHub();
                } else if (value == 'reset') {
                  _confirmAndResetAllSettings();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem<String>(
                  value: 'studio',
                  child: Row(
                    children: [
                      Icon(Icons.tune_rounded, size: 18, color: c.skyText),
                      const SizedBox(width: 10),
                      Text(
                        AppStrings.t('Mở Stamp Studio', 'Open Stamp Studio'),
                        style: TextStyle(color: c.ink, fontSize: 13.5),
                      ),
                    ],
                  ),
                ),
                PopupMenuItem<String>(
                  value: 'hub',
                  child: Row(
                    children: [
                      Icon(
                        Icons.satellite_alt_outlined,
                        size: 18,
                        color: c.skyText,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        AppStrings.t('GPS & Vệ tinh Offline', 'Offline GPS & Satellites'),
                        style: TextStyle(color: c.ink, fontSize: 13.5),
                      ),
                    ],
                  ),
                ),
                PopupMenuItem<String>(
                  value: 'reset',
                  child: Row(
                    children: [
                      Icon(
                        Icons.restart_alt_rounded,
                        size: 18,
                        color: hasCustom ? c.danger : c.ink2,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        AppStrings.t('Khôi phục mặc định', 'Reset to defaults'),
                        style: TextStyle(
                          color: hasCustom ? c.danger : c.ink,
                          fontSize: 13.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionCard(FulookColors c, {required Widget child}) =>
      SettingsSectionCard(child: child);

  Widget _buildRowIcon(
    FulookColors c,
    IconData icon, {
    Color? iconColor,
    Color? bgColor,
  }) =>
      SettingsRowIcon(icon: icon, iconColor: iconColor, bgColor: bgColor);

  Widget _insetDivider(FulookColors c) => const SettingsInsetDivider();

  Widget _buildSectionResetButton(
    FulookColors c, {
    Key? key,
    required VoidCallback onTap,
  }) =>
      SettingsSectionResetButton(key: key, onTap: onTap);

  Widget _buildSectionHeader(
    FulookColors c,
    String title, {
    GlobalKey? sectionKey,
    Widget? trailing,
  }) =>
      SettingsSectionHeader(
        title: title,
        sectionKey: sectionKey,
        trailing: trailing,
      );

  List<({String keywords, Widget row})> _buildWatermarkRows(
    FulookColors c,
    SettingsModel settings,
  ) {
    final styleName = StampStudioScreen.styleShortName(settings.watermarkStyle);
    final cornerName = settings.watermarkPosition.displayName;

    return [
      (
        keywords:
            'tuy chinh chi tiet tem stamp studio moc khoang cach 0m dinh dang toa do dec dms utm logo kieu tem mau sac',
        row: Material(
          color: c.skyTint.withValues(alpha: 0.55),
          child: InkWell(
            key: const ValueKey('settings_open_stamp_studio_btn'),
            onTap: _openStampStudio,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 58),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                child: Row(
                  children: [
                    _buildRowIcon(
                      c,
                      Icons.tune_rounded,
                      iconColor: c.onAccent,
                      bgColor: c.skyDeep,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            AppStrings.t(
                              'Tùy chỉnh chi tiết tem (Stamp Studio)',
                              'Customize stamp details (Stamp Studio)',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.skyText,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            settings.showWatermark
                                ? AppStrings.t(
                                    '$styleName • $cornerName — Mốc khoảng cách (0m), Định dạng tọa độ, Logo & Kiểu tem',
                                    '$styleName • $cornerName — Distance anchor (0m), Coordinates, Logo & Style',
                                  )
                                : AppStrings.t(
                                    'Đang tắt tem • Mở Stamp Studio để chỉnh Mốc 0m, Tọa độ, Logo & Kiểu tem',
                                    'Stamp off • Open Stamp Studio to edit 0m Anchor, Coordinates, Logo & Style',
                                  ),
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
                    Icon(
                      Icons.chevron_right_rounded,
                      color: c.skyText,
                      size: 22,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      (
        keywords: 'chinh ngay gio tuy y thoi gian pro custom date time',
        row: InkWell(
          key: const ValueKey('settings_custom_datetime_btn'),
          onTap: () => _pickCustomDateTime(settings),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
              child: Row(
                children: [
                  _buildRowIcon(
                    c,
                    Icons.edit_calendar_outlined,
                    iconColor: settings.hasCustomDateTime ? c.skyDeep : c.ink2,
                    bgColor: settings.hasCustomDateTime
                        ? c.skyTint
                        : c.bgElevated,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                AppStrings.t(
                                  'Chỉnh ngày giờ tùy ý',
                                  'Custom date & time',
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            ListenableBuilder(
                              listenable: ProService.instance,
                              builder: (context, _) {
                                if (ProService.instance.isPro) {
                                  return const SizedBox.shrink();
                                }
                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.skyDeep,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'PRO',
                                        style: TextStyle(
                                          color: c.onAccent,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.4,
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          settings.hasCustomDateTime
                              ? _formatCustomDateTime(
                                  settings.effectiveDateTime(),
                                )
                              : AppStrings.t(
                                  'Tự động theo thời gian thực',
                                  'Automatic real-time',
                                ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: settings.hasCustomDateTime
                                ? c.skyDeep
                                : c.ink2,
                            fontSize: 11.5,
                            fontWeight: settings.hasCustomDateTime
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (settings.hasCustomDateTime)
                    TextButton(
                      key: const ValueKey('settings_reset_custom_datetime_btn'),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        _controller.updateSettings(clearCustomDateTime: true);
                      },
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        backgroundColor: c.bgElevated,
                        foregroundColor: c.ink,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        AppStrings.t('Mặc định', 'Default'),
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  else
                    Icon(
                      Icons.chevron_right_rounded,
                      color: c.ink2,
                      size: 20,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      (
        keywords: 'chinh dia chi tuy y location address pro custom',
        row: InkWell(
          key: const ValueKey('settings_custom_address_btn'),
          onTap: () => _pickCustomAddress(settings),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
              child: Row(
                children: [
                  _buildRowIcon(
                    c,
                    Icons.edit_location_alt_outlined,
                    iconColor: settings.hasCustomAddress ? c.skyDeep : c.ink2,
                    bgColor: settings.hasCustomAddress
                        ? c.skyTint
                        : c.bgElevated,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                AppStrings.t(
                                  'Chỉnh địa chỉ tùy ý',
                                  'Custom address',
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            ListenableBuilder(
                              listenable: ProService.instance,
                              builder: (context, _) {
                                if (ProService.instance.isPro) {
                                  return const SizedBox.shrink();
                                }
                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.skyDeep,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'PRO',
                                        style: TextStyle(
                                          color: c.onAccent,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.4,
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          settings.hasCustomAddress
                              ? settings.customAddress.trim()
                              : AppStrings.t(
                                  'Tự động theo GPS thực tế',
                                  'Automatic from live GPS',
                                ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: settings.hasCustomAddress
                                ? c.skyDeep
                                : c.ink2,
                            fontSize: 11.5,
                            fontWeight: settings.hasCustomAddress
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (settings.hasCustomAddress)
                    TextButton(
                      key: const ValueKey('settings_reset_custom_address_btn'),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        _controller.updateSettings(
                          useCustomAddress: false,
                          customAddress: '',
                        );
                      },
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        backgroundColor: c.bgElevated,
                        foregroundColor: c.ink,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        AppStrings.t('Mặc định', 'Default'),
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  else
                    Icon(
                      Icons.chevron_right_rounded,
                      color: c.ink2,
                      size: 20,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      (
        keywords: 'chinh ghim ban do tuy y map pin location pro custom',
        row: InkWell(
          key: const ValueKey('settings_custom_map_pin_btn'),
          onTap: () => _pickCustomMapPin(settings),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
              child: Row(
                children: [
                  _buildRowIcon(
                    c,
                    Icons.add_location_alt_outlined,
                    iconColor: settings.hasCustomMapPin ? c.skyDeep : c.ink2,
                    bgColor: settings.hasCustomMapPin
                        ? c.skyTint
                        : c.bgElevated,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                AppStrings.t(
                                  'Chỉnh ghim bản đồ tùy ý',
                                  'Custom map pin',
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            ListenableBuilder(
                              listenable: ProService.instance,
                              builder: (context, _) {
                                if (ProService.instance.isPro) {
                                  return const SizedBox.shrink();
                                }
                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.skyDeep,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'PRO',
                                        style: TextStyle(
                                          color: c.onAccent,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.4,
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          settings.hasCustomMapPin
                              ? '${settings.customMapLatitude!.toStringAsFixed(5)}, ${settings.customMapLongitude!.toStringAsFixed(5)}'
                              : AppStrings.t(
                                  'Tự động theo GPS thực tế',
                                  'Automatic from live GPS',
                                ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: settings.hasCustomMapPin
                                ? c.skyDeep
                                : c.ink2,
                            fontSize: 11.5,
                            fontWeight: settings.hasCustomMapPin
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (settings.hasCustomMapPin)
                    TextButton(
                      key: const ValueKey('settings_reset_custom_map_pin_btn'),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        _controller.updateSettings(clearCustomMapPin: true);
                      },
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        backgroundColor: c.bgElevated,
                        foregroundColor: c.ink,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        AppStrings.t('Mặc định', 'Default'),
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  else
                    Icon(
                      Icons.chevron_right_rounded,
                      color: c.ink2,
                      size: 20,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ];
  }

  String _formatCustomDateTime(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final y = dt.year.toString();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$d/$m/$y · $hh:$mm';
  }

  Future<void> _pickCustomDateTime(SettingsModel settings) async {
    HapticFeedback.selectionClick();
    if (!mounted) return;
    final initial = settings.effectiveDateTime(DateTime.now());
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (pickedDate == null || !mounted) return;
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (pickedTime == null || !mounted) return;
    final combined = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime.hour,
      pickedTime.minute,
    );
    await _controller.updateSettings(
      customDateTimeMs: combined.millisecondsSinceEpoch,
    );
  }

  Future<void> _pickCustomAddress(SettingsModel settings) async {
    HapticFeedback.selectionClick();
    if (!mounted) return;
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _CustomAddressDialog(
        initialAddress: settings.customAddress,
      ),
    );
    if (result == null || !mounted) return;
    final trimmed = result.trim();
    if (trimmed.isEmpty) {
      await _controller.updateSettings(
        useCustomAddress: false,
        customAddress: '',
      );
    } else {
      await _controller.updateSettings(
        useCustomAddress: true,
        customAddress: trimmed,
      );
    }
  }

  Future<void> _pickCustomMapPin(SettingsModel settings) async {
    HapticFeedback.selectionClick();
    if (!mounted) return;
    final result = await showCustomMapPinPickerSheet(
      context,
      initialLat: settings.customMapLatitude,
      initialLng: settings.customMapLongitude,
      livePosition: _currentPosition ?? _locationService.currentPosition,
      hasExistingCustomPin: settings.hasCustomMapPin,
    );
    if (result == null || !mounted) return;
    if (result.resetToGps) {
      await _controller.updateSettings(clearCustomMapPin: true);
      if (!mounted) return;
      _showSnack(
        AppStrings.t(
          'Ghim bản đồ đã trở về theo GPS thực tế',
          'Map pin reset to live GPS',
        ),
      );
    } else if (result.latitude != null && result.longitude != null) {
      await _controller.updateSettings(
        useCustomMapPin: true,
        customMapLatitude: result.latitude,
        customMapLongitude: result.longitude,
        showMiniMap: true,
      );
      if (!mounted) return;
      _showSnack(
        AppStrings.t(
          'Đã cập nhật ghim bản đồ tùy chỉnh',
          'Custom map pin updated',
        ),
      );
    }
  }

  Widget _buildThemeSelector(FulookColors c, SettingsModel settings) {
    final items = [
      (
        mode: FulookThemeMode.soft,
        label: FulookThemeMode.soft.displayName,
        swatch: const Color(0xFFF6F1E7),
      ),
      (
        mode: FulookThemeMode.white,
        label: FulookThemeMode.white.displayName,
        swatch: const Color(0xFFFFFFFF),
      ),
      (
        mode: FulookThemeMode.dark,
        label: FulookThemeMode.dark.displayName,
        swatch: const Color(0xFF0E141B),
      ),
    ];

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: items.map((item) {
          final selected = settings.themeMode == item.mode;
          return Expanded(
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(9),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  if (selected) return;
                  HapticFeedback.selectionClick();
                  _controller.updateSettings(themeMode: item.mode);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: selected ? c.bgCard : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 11,
                          height: 11,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: item.swatch,
                            border: Border.all(
                              color: selected ? c.skyDeep : c.hairline,
                              width: selected ? 1.5 : 1.0,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          item.label,
                          maxLines: 1,
                          style: TextStyle(
                            color: selected ? c.ink : c.ink2,
                            fontSize: 12.5,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildThemeLivePreviewCard(FulookColors c, SettingsModel settings) {
    final preview = FulookColors.forMode(settings.themeMode);
    final modeLabel = switch (settings.themeMode) {
      FulookThemeMode.soft => AppStrings.t('Dịu nhẹ', 'Soft'),
      FulookThemeMode.white => AppStrings.t('Trắng sáng', 'Light'),
      FulookThemeMode.dark => AppStrings.t('Tối', 'Dark'),
    };
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: preview.bgElevated,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: preview.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: preview.skyDeep.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    AppStrings.t('XEM TRƯỚC GIAO DIỆN', 'THEME PREVIEW'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: preview.skyText,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                modeLabel,
                style: TextStyle(
                  color: preview.ink2,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: preview.bgCard,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: preview.hairline),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: preview.skyDeep,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    Icons.camera_alt_rounded,
                    color: preview.onAccent,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Fulook GPS Camera',
                        style: TextStyle(
                          color: preview.ink,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '21.0285° N, 105.8542° E · 28°C',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: preview.ink2,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 34,
                  height: 20,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: preview.skyDeep,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.centerRight,
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      color: preview.onAccent,
                      shape: BoxShape.circle,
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

  Widget _buildLanguageSelector(FulookColors c, SettingsModel settings) {
    // Expose only fully localized languages (100% coverage) so users never see
    // half-translated screens; legacy saved codes remain supported via enum.
    const supportedLanguages = <AppLanguage>[
      AppLanguage.vi,
      AppLanguage.en,
    ];
    final items = <({AppLanguage lang, String label, String badge})>[
      (
        lang: AppLanguage.system,
        label: AppStrings.current.languageSystem,
        badge: 'AUTO',
      ),
      for (final lang in supportedLanguages)
        (
          lang: lang,
          label: AppStrings.nativeNameFor(lang),
          badge: AppStrings.shortCodeLabel(lang),
        ),
    ];

    return Container(
      key: const ValueKey('settings_language_selector'),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(4),
      child: Column(
        children: [
          for (int i = 0; i < items.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 0.6,
                indent: 44,
                endIndent: 10,
                color: c.hairline,
              ),
            Builder(
              builder: (_) {
                final item = items[i];
                final selected = settings.language == item.lang;
                return Material(
                  color: selected ? c.bgCard : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey('settings_lang_${item.lang.name}'),
                    onTap: () async {
                      if (selected) return;
                      HapticFeedback.selectionClick();
                      await _controller.setLanguage(item.lang);
                      if (mounted) setState(() {});
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 22,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: selected
                                  ? c.skyDeep.withValues(alpha: 0.14)
                                  : c.bgCard,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: selected ? c.skyDeep : c.hairline,
                              ),
                            ),
                            child: Text(
                              item.badge,
                              style: TextStyle(
                                color: selected ? c.skyText : c.ink2,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item.label,
                              style: TextStyle(
                                color: selected ? c.ink : c.ink2,
                                fontSize: 13.5,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                          if (selected)
                            Icon(
                              Icons.check_circle_rounded,
                              color: c.skyDeep,
                              size: 18,
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  List<({String keywords, Widget row})> _buildCameraRows(
    FulookColors c,
    SettingsModel settings,
  ) {
    final volumeSupported = SettingsController.isVolumeShutterSupportedPlatform;

    return [
      (
        keywords: 'kieu luoi bo cuc grid 3x3 tam diem tat may anh camera',
        row: _buildGridTypeRow(c, settings),
      ),
      (
        keywords: 'chup nhanh 3 anh burst lien tiep may anh camera',
        row: _buildSwitchRow(
          c,
          icon: Icons.burst_mode_outlined,
          title: AppStrings.t('Chụp nhanh 3 ảnh', '3-shot burst'),
          subtitle: AppStrings.t(
            'Chụp liên tiếp 3 ảnh trong một lần bấm nút chụp',
            'Capture 3 consecutive photos with one shutter tap',
          ),
          value: settings.burstMode,
          onChanged: (v) => _controller.updateSettings(burstMode: v),
        ),
      ),
      (
        keywords: 'luu anh goc original ban goc thu vien may anh camera pro',
        row: ListenableBuilder(
          listenable: ProService.instance,
          builder: (context, _) {
            final isPro = ProService.instance.isPro;
            final activeVal = settings.saveOriginal;
            return Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () async {
                  HapticFeedback.selectionClick();
                  await _controller.updateSettings(saveOriginal: !activeVal);
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 52),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
                    child: Row(
                      children: [
                        SettingsRowIcon(icon: Icons.photo_library_outlined),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      AppStrings.t(
                                        'Lưu ảnh gốc',
                                        'Save original',
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: c.ink,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  if (!isPro) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.skyDeep,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'PRO',
                                        style: TextStyle(
                                          color: c.onAccent,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.4,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 1),
                              Text(
                                !isPro
                                    ? AppStrings.t(
                                        'Xem thử Pro · Lưu thêm 1 bản ảnh gốc không tem (yêu cầu Pro khi chụp)',
                                        'Pro preview · Also save an unwatermarked original (requires Pro on capture)',
                                      )
                                    : (settings.showWatermark
                                        ? AppStrings.t(
                                            'Lưu thêm 1 bản ảnh gốc chưa gắn tem vào album Fulook_Originals',
                                            'Also save an unwatermarked original to Fulook_Originals',
                                          )
                                        : AppStrings.t(
                                            'Đang tắt tem GPS nên ảnh lưu mặc định đã là bản gốc',
                                            'GPS stamp is off so saved photos are already originals',
                                          )),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.ink2,
                                  fontSize: 11.5,
                                  height: 1.25,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        FulookIosSwitch(
                          value: activeVal,
                          onChanged: (v) async {
                            await _controller.updateSettings(saveOriginal: v);
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
      (
        keywords: 'chup bang nut am luong volume key phim cung may anh',
        row: _buildSwitchRow(
          c,
          icon: Icons.camera_outlined,
          title: AppStrings.t('Chụp bằng nút Âm lượng', 'Volume button shutter'),
          subtitle: volumeSupported
              ? AppStrings.t(
                  'Nhấn phím Tăng/Giảm âm lượng trên máy để chụp hoặc quay',
                  'Press Volume Up/Down to take photo or record video',
                )
              : AppStrings.t(
                  'Thiết bị hiện tại chưa hỗ trợ chụp bằng phím âm lượng',
                  'Hardware volume shutter is not supported on this device',
                ),
          value: volumeSupported && settings.volumeKeyShutter,
          onChanged: (v) {
            if (!volumeSupported) {
              _showSnack(
                AppStrings.t(
                  'Thiết bị hiện tại chưa hỗ trợ chụp bằng phím Âm lượng',
                  'Volume button shutter is not available on this device',
                ),
                duration: const Duration(seconds: 3),
              );
              return;
            }
            _controller.updateSettings(volumeKeyShutter: v);
          },
        ),
      ),
      (
        keywords: 'lat guong camera truoc selfie mirror may anh',
        row: _buildSwitchRow(
          c,
          icon: Icons.flip_camera_ios_outlined,
          title: AppStrings.t('Lật gương camera trước', 'Mirror front camera'),
          subtitle: AppStrings.t(
            'Lật xuôi ảnh selfie (dòng chữ trên tem vẫn giữ nguyên)',
            'Flip selfie orientation (stamp text stays readable)',
          ),
          value: settings.mirrorFrontCamera,
          onChanged: (v) => _controller.updateSettings(mirrorFrontCamera: v),
        ),
      ),
      (
        keywords: 'tay gang ngoai nang nut lon do sang man hinh field glove',
        row: _buildSwitchRow(
          c,
          icon: Icons.wb_sunny_outlined,
          title: AppStrings.t(
            'Chế độ Tay găng & Ngoài nắng',
            'Glove & Outdoor mode',
          ),
          subtitle: AppStrings.t(
            'Tăng kích thước nút chụp, thanh zoom & tự tăng sáng khi xem ảnh',
            'Larger shutter/zoom controls & auto-boost brightness in viewer',
          ),
          value: settings.fieldGloveMode,
          onChanged: (v) => _controller.updateSettings(fieldGloveMode: v),
        ),
      ),
      (
        keywords: 'chat luong anh video 720p 1080p 4k quay phim chup anh chong rung',
        row: _buildNavRow(
          c,
          icon: Icons.high_quality_outlined,
          title: AppStrings.t('Chất lượng Ảnh & Video', 'Photo & Video Quality'),
          subtitle: AppStrings.t(
            'Ảnh: ${settings.photoQuality.displayName} · Video: ${settings.videoQuality.displayName}',
            'Photo: ${settings.photoQuality.displayName} · Video: ${settings.videoQuality.displayName}',
          ),
          onTap: _openMediaQualityScreen,
        ),
      ),
    ];
  }

  Widget _buildGridTypeRow(FulookColors c, SettingsModel settings) {
    const types = [
      GridOverlayType.none,
      GridOverlayType.thirds,
      GridOverlayType.crosshair,
    ];

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Row(
          children: [
            _buildRowIcon(c, Icons.grid_on_rounded),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                AppStrings.t('Kiểu lưới', 'Grid overlay'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              fit: FlexFit.loose,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: c.bgControl,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: types.map((type) {
                      final selected = settings.gridType == type;
                      return Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(8.5),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () {
                            if (selected) return;
                            HapticFeedback.selectionClick();
                            _controller.updateSettings(gridType: type);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            curve: Curves.easeOutCubic,
                            constraints: const BoxConstraints(
                              minHeight: 40,
                              minWidth: 44,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: selected ? c.bgCard : Colors.transparent,
                              borderRadius: BorderRadius.circular(8.5),
                            ),
                            child: Center(
                              child: Text(
                                type.displayName,
                                style: TextStyle(
                                  color: selected ? c.ink : c.ink2,
                                  fontSize: 12,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                ),
                              ),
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
      ),
    );
  }

  void _openMediaQualityScreen() {
    HapticFeedback.selectionClick();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _MediaQualityScreen(controller: _controller),
      ),
    );
  }

  Future<void> _confirmAndPurgeOriginals() async {
    if (_purgingOriginals || _originalsCount <= 0) return;
    HapticFeedback.selectionClick();
    final c = context.fulook;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: c.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          AppStrings.t('Dọn ảnh gốc dự phòng?', 'Clear original backups?'),
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          AppStrings.t(
            'Sẽ xóa $_originalsCount tệp ảnh/video gốc (${_formatStorageBytes(_originalsBytes)}) trong bộ nhớ dự phòng. Ảnh và video đã đóng tem GPS vẫn được giữ nguyên.',
            'This will delete $_originalsCount unwatermarked original file(s) (${_formatStorageBytes(_originalsBytes)}) from backup storage. Watermarked photos and videos will remain intact.',
          ),
          style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(AppStrings.current.cancel, style: TextStyle(color: c.ink2)),
          ),
          TextButton(
            key: const ValueKey('settings_confirm_purge_originals_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: c.danger),
            child: Text(
              AppStrings.t('Dọn ngay', 'Clear now'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _purgingOriginals = true);
    _subScreenSyncNotifier.value++;
    try {
      final purged = await StorageService.instance.purgeAllOriginals();
      await _loadStorageStats();
      if (mounted) {
        _showSnack(
          AppStrings.t(
            'Đã dọn ${purged.count} bản gốc (${_formatStorageBytes(purged.bytes)})',
            'Cleared ${purged.count} original(s) (${_formatStorageBytes(purged.bytes)})',
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _purgingOriginals = false);
        _subScreenSyncNotifier.value++;
      }
    }
  }

  bool _dailyReminderEnabled = true;
  bool _notifPermissionOk = true;

  Future<void> _loadDailyReminderStatus() async {
    try {
      final service = DailyReminderService.instance;
      final results = await Future.wait<bool>([
        service.isEnabled(),
        service.areNotificationsEnabled(),
      ]);
      if (!mounted) return;
      final enabled = results[0];
      final notifOk = results[1];
      setState(() {
        _dailyReminderEnabled = enabled;
        _notifPermissionOk = notifOk;
      });
      _subScreenSyncNotifier.value++;
      if (_controller.settings.dailyReminderEnabled != enabled) {
        unawaited(_controller.setDailyReminderEnabled(enabled));
      }
    } catch (e) {
      debugPrint('SettingsScreen _loadDailyReminderStatus error: $e');
    }
  }

  Widget _buildShutterSoundRow(FulookColors c, SettingsModel settings) {
    final shutterSupported = SettingsController.isShutterSoundSupportedPlatform;
    return _buildSwitchRow(
      c,
      icon: Icons.volume_up_outlined,
      title: AppStrings.t('Tiếng chụp ảnh', 'Shutter sound'),
      subtitle: shutterSupported
          ? AppStrings.t(
              'Phát tiếng màn trập khi chụp (tắt để chụp im lặng)',
              'Play shutter sound on capture (off for silent)',
            )
          : AppStrings.t(
              'Thiết bị hiện tại chưa hỗ trợ phát tiếng chụp ảnh',
              'Shutter sound is not supported on this device',
            ),
      value: settings.shutterSound,
      onChanged: (v) {
        _controller.updateSettings(shutterSound: v);
        if (v && !shutterSupported) {
          _showSnack(
            AppStrings.t(
              'Tiếng chụp ảnh chưa khả dụng trên thiết bị này',
              'Shutter sound is not available on this device',
            ),
            duration: const Duration(seconds: 3),
          );
        }
      },
    );
  }

  Widget _buildDailyReminderSection(FulookColors c) {
    const Color warnColor = Color(0xFFF59E0B);
    return Column(
      children: [
        SettingsSwitchRow(
          icon: Icons.notifications_active_outlined,
          title: AppStrings.t('Bật thông báo', 'Enable notifications'),
          value: _dailyReminderEnabled,
          onChanged: (val) async {
            setState(() => _dailyReminderEnabled = val);
            _subScreenSyncNotifier.value++;
            await _controller.setDailyReminderEnabled(val);
            await _loadDailyReminderStatus();
          },
        ),
        if (_dailyReminderEnabled && !_notifPermissionOk) ...[
          const SettingsInsetDivider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
            child: Row(
              children: [
                _buildRowIcon(c, Icons.notifications_off_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.t(
                          'Quyền thông báo đang tắt',
                          'Notifications are disabled',
                        ),
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1.5),
                      Text(
                        AppStrings.t(
                          'Bật thông báo để nhận tổng kết & thời tiết lúc 21:00',
                          'Allow notifications to receive the 9:00 PM summary & forecast',
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.ink2, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Material(
                  color: warnColor.withValues(alpha: c.isDark ? 0.22 : 0.14),
                  borderRadius: BorderRadius.circular(10),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () async {
                      HapticFeedback.selectionClick();
                      await DailyReminderService.instance
                          .openNotificationSettings();
                      await _loadDailyReminderStatus();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Text(
                        AppStrings.t('Bật ngay', 'Enable'),
                        style: const TextStyle(
                          color: warnColor,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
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

  Widget _buildStorageSection(FulookColors c) {
    final stats = _storageStats;
    final rawFulookBytes = stats?.totalBytes ?? 0;
    final mediaBytes =
        (rawFulookBytes - _originalsBytes - _pdfBytes).clamp(0, rawFulookBytes);
    final cacheTotalBytes = _cacheBytes + _tempCacheBytes;
    final grandTotalBytes =
        mediaBytes + _originalsBytes + _pdfBytes + cacheTotalBytes;

    const colorMedia = Color(0xFF0EA5E9);
    const colorOriginals = Color(0xFF8B5CF6);
    const colorPdf = Color(0xFFF59E0B);
    const colorCache = Color(0xFF14B8A6);

    final segments = <({String label, int bytes, Color color})>[
      (
        label: AppStrings.t('Ảnh & Video', 'Photos & Videos'),
        bytes: mediaBytes,
        color: colorMedia,
      ),
      (
        label: AppStrings.t('Ảnh gốc', 'Originals'),
        bytes: _originalsBytes,
        color: colorOriginals,
      ),
      (
        label: 'PDF',
        bytes: _pdfBytes,
        color: colorPdf,
      ),
      (
        label: AppStrings.t('Bộ nhớ đệm', 'Cache'),
        bytes: cacheTotalBytes,
        color: colorCache,
      ),
    ];

    final nonZeroSegments = segments.where((s) => s.bytes > 0).toList();

    Widget actionRow({
      Key? rowKey,
      required IconData icon,
      required Color dotColor,
      required String title,
      required String subtitle,
      required String sizeText,
      Widget? trailingAction,
      VoidCallback? onTap,
    }) {
      return Material(
        color: Colors.transparent,
        child: InkWell(
          key: rowKey,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
            child: Row(
              children: [
                _buildRowIcon(
                  c,
                  icon,
                  iconColor: dotColor,
                  bgColor: dotColor.withValues(alpha: c.isDark ? 0.18 : 0.12),
                ),
                const SizedBox(width: 12),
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
                      const SizedBox(height: 1.5),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.ink2, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  sizeText,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (trailingAction != null) ...[
                  const SizedBox(width: 6),
                  trailingAction,
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSectionCard(
          c,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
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
                            AppStrings.t('Dung lượng Fulook', 'Fulook Storage'),
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            stats == null
                                ? AppStrings.t('Đang tính...', 'Calculating...')
                                : _formatStorageBytes(grandTotalBytes),
                            key: const ValueKey('settings_storage_total_text'),
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Material(
                      color: c.bgControl,
                      borderRadius: BorderRadius.circular(10),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: const ValueKey('settings_refresh_storage_btn'),
                        onTap: _loadingStorage
                            ? null
                            : () => unawaited(
                                  _loadStorageStats(userInitiated: true),
                                ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_loadingStorage)
                                SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: c.skyDeep,
                                  ),
                                )
                              else
                                Icon(
                                  Icons.refresh_rounded,
                                  color: c.skyText,
                                  size: 16,
                                ),
                              const SizedBox(width: 5),
                              Text(
                                AppStrings.t('Quét lại', 'Rescan'),
                                style: TextStyle(
                                  color: c.skyText,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    height: 12,
                    child: nonZeroSegments.isEmpty || grandTotalBytes <= 0
                        ? Container(color: c.hairline.withValues(alpha: 0.45))
                        : Row(
                            children: [
                              for (int i = 0; i < nonZeroSegments.length; i++) ...[
                                if (i > 0)
                                  Container(width: 2, color: c.bgCard),
                                Expanded(
                                  flex: math.max(
                                    1,
                                    ((nonZeroSegments[i].bytes /
                                                grandTotalBytes) *
                                            1000)
                                        .round(),
                                  ),
                                  child: Container(
                                    color: nonZeroSegments[i].color,
                                  ),
                                ),
                              ],
                            ],
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  children: [
                    for (final seg in segments)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: seg.color,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${seg.label} (${_formatStorageBytes(seg.bytes)})',
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        _buildSectionCard(
          c,
          child: Column(
            children: [
              actionRow(
                icon: Icons.photo_library_outlined,
                dotColor: colorMedia,
                title: AppStrings.t('Ảnh & Video', 'Photos & Videos'),
                subtitle: stats == null
                    ? AppStrings.t('Đang tính...', 'Calculating...')
                    : AppStrings.t(
                        '${stats.photoCount} ảnh · ${stats.videoCount} video',
                        '${stats.photoCount} photos · ${stats.videoCount} videos',
                      ),
                sizeText: _formatStorageBytes(mediaBytes),
              ),
              _insetDivider(c),
              actionRow(
                icon: Icons.layers_outlined,
                dotColor: colorOriginals,
                title: AppStrings.t('Ảnh gốc (Originals)', 'Originals'),
                subtitle: AppStrings.t(
                  '$_originalsCount tệp chưa gắn tem',
                  '$_originalsCount unwatermarked file(s)',
                ),
                sizeText: _formatStorageBytes(_originalsBytes),
                trailingAction: _originalsCount > 0
                    ? Material(
                        color: c.danger.withValues(alpha: c.isDark ? 0.2 : 0.1),
                        borderRadius: BorderRadius.circular(8),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: const ValueKey('settings_purge_originals_btn'),
                          onTap: _purgingOriginals
                              ? null
                              : _confirmAndPurgeOriginals,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: Text(
                              _purgingOriginals
                                  ? '...'
                                  : AppStrings.t('Dọn', 'Clear'),
                              style: TextStyle(
                                color: c.danger,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      )
                    : null,
              ),
              _insetDivider(c),
              actionRow(
                icon: Icons.picture_as_pdf_outlined,
                dotColor: colorPdf,
                title: AppStrings.t('Báo cáo PDF', 'PDF Reports'),
                subtitle: AppStrings.t('$_pdfCount tệp PDF', '$_pdfCount PDF file(s)'),
                sizeText: _formatStorageBytes(_pdfBytes),
              ),
              _insetDivider(c),
              actionRow(
                rowKey: const ValueKey('settings_clear_cache_btn'),
                icon: Icons.cleaning_services_outlined,
                dotColor: colorCache,
                title: AppStrings.t('Bộ nhớ đệm & Bản đồ', 'Cache & Maps'),
                subtitle: AppStrings.t(
                  'Bản đồ (${_formatStorageBytes(_cacheBytes)}) · Tạm (${_formatStorageBytes(_tempCacheBytes)})',
                  'Maps (${_formatStorageBytes(_cacheBytes)}) · Temp (${_formatStorageBytes(_tempCacheBytes)})',
                ),
                sizeText: _formatStorageBytes(cacheTotalBytes),
                trailingAction: Icon(
                  Icons.chevron_right_rounded,
                  color: c.ink2,
                  size: 20,
                ),
                onTap: _openCacheScreen,
              ),
              _insetDivider(c),
              _buildNavRow(
                c,
                icon: Icons.map_outlined,
                title: AppStrings.t('Bản đồ Offline', 'Offline Maps'),
                onTap: () => _openOfflineHub(section: OfflineHubSection.storage),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildResetAllSection(FulookColors c, SettingsModel settings) {
    final hasCustom = _hasAnyCustomSettings(settings);
    return Center(
      child: TextButton(
        key: const ValueKey('settings_reset_all_btn'),
        onPressed: _confirmAndResetAllSettings,
        style: TextButton.styleFrom(
          foregroundColor: c.danger,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Text(
          AppStrings.t(
            'Khôi phục cài đặt mặc định',
            'Reset all settings to defaults',
          ),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: hasCustom ? c.danger : c.danger.withValues(alpha: 0.72),
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _buildNavRow(
    FulookColors c, {
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
  }) =>
      SettingsNavRow(
        icon: icon,
        title: title,
        subtitle: subtitle,
        onTap: onTap,
      );

  List<({String keywords, Widget row})> _buildInfoAndSupportRows(
    FulookColors c,
  ) {
    return [
      (
        keywords: 'huong dan su dung nhanh nguoi dung moi onboarding tro giup',
        row: _buildNavRow(
          c,
          icon: Icons.menu_book_rounded,
          title: AppStrings.t('Hướng dẫn sử dụng', 'User Guide'),
          subtitle: AppStrings.t(
            'Hướng dẫn chi tiết chụp ảnh, tem GPS, mã xác thực & ngoại tuyến',
            'Detailed guide for capture, GPS stamp, verification & offline tools',
          ),
          onTap: () {
            HapticFeedback.selectionClick();
            _openUserGuidePage();
          },
        ),
      ),
      (
        keywords:
            'chinh sach quyen rieng tu privacy quyen may anh vi tri luu tru quang cao',
        row: _buildNavRow(
          c,
          icon: Icons.privacy_tip_outlined,
          title: AppStrings.t('Chính sách quyền riêng tư', 'Privacy Policy'),
          subtitle: AppStrings.t(
            'Quyền máy ảnh, vị trí GPS, lưu trữ & quảng cáo',
            'Camera, GPS location, local storage & ads permissions',
          ),
          onTap: () => _showPrivacyPolicySheet(c),
        ),
      ),
      (
        keywords: 'gui phan hoi danh gia gop y sao chep chan doan ho tro',
        row: _buildNavRow(
          c,
          icon: Icons.star_outline_rounded,
          title: AppStrings.t('Đánh giá', 'Rate'),
          subtitle: AppStrings.t(
            'Chia sẻ cảm nhận của bạn về Fulook',
            'Share your experience with Fulook',
          ),
          onTap: () => _showFeedbackSheet(c),
        ),
      ),
      (
        keywords: 'phien ban version fulook cap nhat update ch play',
        row: InkWell(
          key: const ValueKey('settings_version_row'),
          onTap: _openVersionUpdateScreen,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
              child: Row(
                children: [
                  _buildRowIcon(c, Icons.system_update_rounded),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppStrings.t(
                            'Phiên bản & Cập nhật',
                            'Version & Updates',
                          ),
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          AppStrings.t(
                            'Kiểm tra bản mới & thông tin phiên bản',
                            'Check for updates & version info',
                          ),
                          style: TextStyle(color: c.ink2, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  ListenableBuilder(
                    listenable: AppUpdateService.instance,
                    builder: (context, _) {
                      final upd = AppUpdateService.instance;
                      final verLabel = 'v${upd.versionName}';
                      if (upd.isUpdateReadyToInstall || upd.hasActionableUpdate) {
                        final isReady = upd.isUpdateReadyToInstall;
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: isReady
                                    ? c.emerald.withValues(alpha: 0.14)
                                    : c.skyTint,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                isReady
                                    ? AppStrings.t('Sẵn sàng cài', 'Ready')
                                    : AppStrings.t('Có bản mới', 'Update'),
                                style: TextStyle(
                                  color: isReady ? c.emerald : c.skyText,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              verLabel,
                              style: TextStyle(
                                color: c.ink2,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        );
                      }
                      return Text(
                        verLabel,
                        style: TextStyle(
                          color: c.skyText,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, color: c.muted, size: 20),
                ],
              ),
            ),
          ),
        ),
      ),
    ];
  }

  void _openUserGuidePage() {
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => const _UserGuideScreen(),
        ),
      ),
    );
  }

  Future<void> _showPrivacyPolicySheet(FulookColors c) async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _PrivacyPolicyScreen(onShowSnack: _showSnack),
      ),
    );
  }

  String _buildFeedbackPayload(int stars, String note) {
    final s = _controller.settings;
    final platform = defaultTargetPlatform.name;
    final trimmedNote = note.trim();
    return [
      AppStrings.t(
        '=== Fulook Phản hồi & Chẩn đoán ===',
        '=== Fulook Feedback & Diagnostics ===',
      ),
      AppStrings.t('Đánh giá: $stars/5 sao', 'Rating: $stars/5 stars'),
      AppStrings.t(
        'Nội dung: ${trimmedNote.isNotEmpty ? trimmedNote : '(Không có ghi chú thêm)'}',
        'Note: ${trimmedNote.isNotEmpty ? trimmedNote : '(No additional notes)'}',
      ),
      AppStrings.t(
        'Ứng dụng: Fulook v$_appVersion ($platform)',
        'App: Fulook v$_appVersion ($platform)',
      ),
      AppStrings.t(
        'Giao diện: ${s.themeMode.displayName}',
        'Theme: ${s.themeMode.displayName}',
      ),
      AppStrings.t(
        'Tem GPS: ${s.showWatermark ? 'Bật' : 'Tắt'} • Video: ${s.videoQuality.displayName}',
        'GPS Stamp: ${s.showWatermark ? 'On' : 'Off'} • Video: ${s.videoQuality.displayName}',
      ),
      AppStrings.t(
        'Trạng thái GPS: ${_gpsSubtitle()}',
        'GPS Status: ${_gpsSubtitle()}',
      ),
    ].join('\n');
  }

  Future<void> _showFeedbackSheet(FulookColors c) async {
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _FeedbackSheetContent(
        colors: c,
        buildPayload: _buildFeedbackPayload,
        onActionComplete: (msg) {
          if (!mounted) return;
          _showSnack(msg, duration: const Duration(seconds: 3));
        },
      ),
    );
  }

  Widget _buildSwitchRow(
    FulookColors c, {
    required IconData icon,
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) =>
      SettingsSwitchRow(
        icon: icon,
        title: title,
        subtitle: subtitle,
        value: value,
        onChanged: onChanged,
      );
}

class _FeedbackSheetContent extends StatefulWidget {
  final FulookColors colors;
  final String Function(int stars, String note) buildPayload;
  final void Function(String message) onActionComplete;

  const _FeedbackSheetContent({
    required this.colors,
    required this.buildPayload,
    required this.onActionComplete,
  });

  @override
  State<_FeedbackSheetContent> createState() => _FeedbackSheetContentState();
}

class _FeedbackSheetContentState extends State<_FeedbackSheetContent> {
  static const _channel = MethodChannel('com.fulook.fulook/camera_lens');
  static const _supportEmail = 'mon2k3nd@gmail.com';
  static const _playMarketUrl = 'market://details?id=com.fulook.fulook';
  static const _playWebUrl =
      'https://play.google.com/store/apps/details?id=com.fulook.fulook';
  static String get _appStoreUrl => AppUpdateService.defaultIosStoreUrl;

  final TextEditingController _noteController = TextEditingController();
  int _selectedStars = 0;

  void _onNoteChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _noteController.addListener(_onNoteChanged);
  }

  @override
  void dispose() {
    _noteController.removeListener(_onNoteChanged);
    _noteController.dispose();
    super.dispose();
  }

  void _closeSheet() {
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop();
  }

  Future<bool> _openExternalUrl(String url, {String? fallbackUrl}) async {
    try {
      final ok = await _channel.invokeMethod<bool>('openExternalUrl', {
        'url': url,
        'fallbackUrl': ?fallbackUrl,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _sendEmailFeedback() async {
    HapticFeedback.mediumImpact();
    final stars = _selectedStars;
    final payload = widget.buildPayload(stars, _noteController.text);
    await Clipboard.setData(ClipboardData(text: payload));
    final subject = Uri.encodeComponent('Fulook Feedback ($stars/5★)');
    final body = Uri.encodeComponent(payload);
    final mailtoUrl = 'mailto:$_supportEmail?subject=$subject&body=$body';
    final opened = await _openExternalUrl(mailtoUrl);
    if (!mounted) return;
    _closeSheet();
    widget.onActionComplete(
      opened
          ? AppStrings.t(
              'Đang mở ứng dụng Email (đã điền sẵn góp ý & thông số)',
              'Opening Email app (feedback & diagnostics pre-filled)',
            )
          : AppStrings.t(
              'Đã sao chép góp ý & thông số — hãy gửi tới $_supportEmail',
              'Feedback & diagnostics copied — please send to $_supportEmail',
            ),
    );
  }

  Future<void> _openGooglePlayReview() async {
    HapticFeedback.mediumImpact();
    final stars = _selectedStars;
    final note = _noteController.text.trim();
    if (note.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: note));
    }
    final opened = Platform.isIOS
        ? await _openExternalUrl(_appStoreUrl)
        : await _openExternalUrl(
            _playMarketUrl,
            fallbackUrl: _playWebUrl,
          );
    if (!mounted) return;
    _closeSheet();
    widget.onActionComplete(
      opened
          ? (note.isNotEmpty
              ? AppStrings.t(
                  'Đã sao chép nhận xét ($stars★) — mở cửa hàng ứng dụng',
                  'Review ($stars★) copied — opening app store',
                )
              : AppStrings.t(
                  'Cảm ơn bạn đã đánh giá $stars★ cho Fulook!',
                  'Thank you for rating Fulook $stars★!',
                ))
          : AppStrings.t(
              'Không thể mở cửa hàng ứng dụng lúc này',
              'Unable to open app store right now',
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return Container(
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        math.max(bottomInset, bottomPad) + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: c.hairline,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                const SizedBox(width: 44),
                Expanded(
                  child: Text(
                    AppStrings.t('Đánh giá', 'Rate'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                SizedBox(
                  width: 44,
                  height: 44,
                  child: IconButton(
                    onPressed: _closeSheet,
                    icon: Icon(Icons.close_rounded, color: c.ink2, size: 21),
                    padding: EdgeInsets.zero,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _selectedStars == 0
                  ? AppStrings.t(
                      'Chọn số sao để đánh giá ứng dụng',
                      'Select a star rating to continue',
                    )
                  : AppStrings.t(
                      'Cảm ơn bạn đã dành thời gian đánh giá Fulook',
                      'Thank you for taking a moment to rate Fulook',
                    ),
              textAlign: TextAlign.center,
              style: TextStyle(color: c.ink2, fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (int s = 1; s <= 5; s++)
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: IconButton(
                      key: ValueKey('feedback_star_$s'),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        setState(() => _selectedStars = s);
                      },
                      icon: Icon(
                        s <= _selectedStars
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        size: 34,
                        color: s <= _selectedStars
                            ? const Color(0xFFF59E0B)
                            : c.ink2,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('feedback_note_field'),
              controller: _noteController,
              maxLines: 3,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => FocusScope.of(context).unfocus(),
              onTapOutside: (_) => FocusScope.of(context).unfocus(),
              style: TextStyle(color: c.ink, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: AppStrings.t(
                  'Chia sẻ cảm nhận hoặc góp ý của bạn (không bắt buộc)...',
                  'Share your thoughts or feedback (optional)...',
                ),
                hintStyle: TextStyle(color: c.ink2, fontSize: 13),
                filled: true,
                fillColor: c.bgElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: c.hairline),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: c.hairline),
                ),
              ),
            ),
            const SizedBox(height: 14),
            FilledButton(
              key: const ValueKey('feedback_submit_btn'),
              onPressed: _selectedStars == 0 ? null : _openGooglePlayReview,
              style: FilledButton.styleFrom(
                backgroundColor: c.skyDeep,
                foregroundColor: c.onAccent,
                disabledBackgroundColor: c.hairline,
                disabledForegroundColor: c.muted,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                Platform.isIOS
                    ? AppStrings.t('Đánh giá trên App Store', 'Rate on App Store')
                    : AppStrings.t('Đánh giá trên Google Play', 'Rate on Google Play'),
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              key: const ValueKey('feedback_email_btn'),
              onPressed: _sendEmailFeedback,
              icon: Icon(Icons.mail_outline_rounded, size: 17, color: c.ink2),
              label: Text(
                AppStrings.t(
                  'Gửi góp ý trực tiếp cho nhà phát triển',
                  'Send feedback directly to developer',
                ),
                style: TextStyle(
                  color: c.ink2,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomAddressDialog extends StatefulWidget {
  final String initialAddress;

  const _CustomAddressDialog({required this.initialAddress});

  @override
  State<_CustomAddressDialog> createState() => _CustomAddressDialogState();
}

class _CustomAddressDialogState extends State<_CustomAddressDialog> {
  late final TextEditingController _textController = TextEditingController(
    text: widget.initialAddress,
  );

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  void _popWith(String? result) {
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    return AlertDialog(
      backgroundColor: c.bgCard,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Text(
        AppStrings.t('Chỉnh địa chỉ tùy ý', 'Custom address'),
        style: TextStyle(
          color: c.ink,
          fontSize: 17,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: TextField(
        controller: _textController,
        autofocus: true,
        maxLines: 2,
        textInputAction: TextInputAction.done,
        onSubmitted: (v) => _popWith(v),
        style: TextStyle(color: c.ink, fontSize: 14),
        decoration: InputDecoration(
          hintText: AppStrings.t(
            'Nhập địa chỉ hiển thị trên tem...',
            'Enter address to show on stamp...',
          ),
          hintStyle: TextStyle(color: c.ink2.withValues(alpha: 0.6)),
          filled: true,
          fillColor: c.bgElevated,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => _popWith(''),
          child: Text(
            AppStrings.t('Mặc định GPS', 'GPS Default'),
            style: TextStyle(color: c.ink2),
          ),
        ),
        TextButton(
          onPressed: () => _popWith(null),
          child: Text(AppStrings.current.cancel, style: TextStyle(color: c.ink2)),
        ),
        ElevatedButton(
          onPressed: () => _popWith(_textController.text),
          style: ElevatedButton.styleFrom(
            backgroundColor: c.skyDeep,
            foregroundColor: c.onAccent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Text(AppStrings.t('Áp dụng', 'Apply')),
        ),
      ],
    );
  }
}

Future<int> _measureAppTempDirBytes() async {
  try {
    final tmp = await getTemporaryDirectory();
    if (!await tmp.exists()) return 0;
    int sum = 0;
    await for (final entity in tmp.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          sum += await entity.length();
        } catch (_) {}
      }
    }
    return sum;
  } catch (_) {
    return 0;
  }
}

class _CacheManagementScreen extends StatefulWidget {
  const _CacheManagementScreen();

  @override
  State<_CacheManagementScreen> createState() => _CacheManagementScreenState();
}

class _CacheManagementScreenState extends State<_CacheManagementScreen> {
  int _mapCacheBytes = 0;
  int _tempCacheBytes = 0;
  int _imageMemoryBytes = 0;
  bool _loading = true;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshBreakdown());
  }

  Future<void> _refreshBreakdown() async {
    if (mounted) setState(() => _loading = true);
    final results = await Future.wait([
      MapTileCacheService.instance.getDiskCacheBytes(),
      _measureAppTempDirBytes(),
    ]);
    if (!mounted) return;
    setState(() {
      _mapCacheBytes = results[0];
      _tempCacheBytes = results[1];
      _imageMemoryBytes = PaintingBinding.instance.imageCache.currentSizeBytes;
      _loading = false;
    });
  }

  int get _totalBytes => _mapCacheBytes + _tempCacheBytes + _imageMemoryBytes;

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    if (bytes < 1024 * 100) return '< 0.1 MB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _confirmAndClearCache() async {
    if (_clearing) return;
    final c = context.fulook;
    final totalLabel = _formatBytes(_totalBytes);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        key: const ValueKey('cache_clear_confirm_dialog'),
        backgroundColor: c.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
        contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        title: Text(
          AppStrings.t('Dọn bộ nhớ đệm?', 'Clear cache?'),
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          AppStrings.t(
            'Sẽ giải phóng $totalLabel tệp tạm và bản đồ đệm. Ảnh, video và ghi chú đã lưu của bạn sẽ được giữ nguyên.',
            'This will free up $totalLabel of temporary files and cached map tiles. Your saved photos, videos, and notes remain untouched.',
          ),
          style: TextStyle(color: c.muted, fontSize: 13.5, height: 1.45),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(AppStrings.current.cancel, style: TextStyle(color: c.ink2)),
          ),
          FilledButton(
            key: const ValueKey('cache_clear_confirm_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: c.danger,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text(
              AppStrings.t('Dọn ngay', 'Clear now'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    HapticFeedback.mediumImpact();
    setState(() => _clearing = true);
    try {
      final prevTotal = _totalBytes;
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      await MapTileCacheService.instance.clearCache();
      try {
        final pendingCaptures =
            await StorageService.instance.getPendingCaptures();
        final protectedPaths = pendingCaptures
            .map((e) => e['rawFilePath']?.toString())
            .whereType<String>()
            .toSet();
        final tmp = await getTemporaryDirectory();
        if (await tmp.exists()) {
          await for (final e
              in tmp.list(recursive: false, followLinks: false)) {
            if (protectedPaths.contains(e.path)) continue;
            final lower = e.path.toLowerCase();
            if (lower.endsWith('.mp4') ||
                lower.contains('fulook_vid_') ||
                lower.contains('_pending_video_draft')) {
              continue;
            }
            try {
              await e.delete(recursive: true);
            } catch (_) {}
          }
        }
      } catch (_) {}
      await _refreshBreakdown();
      if (!mounted) return;
      FulookFeedback.showSuccess(
        context,
        prevTotal > 0
            ? AppStrings.t(
                'Đã dọn bộ nhớ đệm (${_formatBytes(prevTotal)})',
                'Cache cleared (${_formatBytes(prevTotal)})',
              )
            : AppStrings.t('Bộ nhớ đệm đã sạch sẽ', 'Cache is already clean'),
      );
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final safePad = MediaQuery.paddingOf(context);
    return Scaffold(
      key: const ValueKey('cache_management_screen'),
      backgroundColor: c.bgChrome,
      appBar: AppBar(
        backgroundColor: c.bgChrome,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new_rounded, color: c.ink, size: 19),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          AppStrings.t('Bộ nhớ đệm', 'Cache'),
          style: TextStyle(
            color: c.ink,
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.8),
          child: Container(height: 0.8, color: c.hairline),
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          math.max(safePad.left, 16.0),
          16,
          math.max(safePad.right, 16.0),
          math.max(safePad.bottom, 16.0) + 16,
        ),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: c.bgCard,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: c.hairline),
            ),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: c.skyDeep.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    Icons.cleaning_services_rounded,
                    color: c.skyDeep,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.t('Tổng bộ nhớ đệm', 'Total cache'),
                        style: TextStyle(color: c.muted, fontSize: 12),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _loading
                            ? AppStrings.t('Đang tính...', 'Calculating...')
                            : _formatBytes(_totalBytes),
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              color: c.bgCard,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: c.hairline),
            ),
            child: Column(
              children: [
                _cacheItemRow(
                  c,
                  icon: Icons.map_outlined,
                  title: AppStrings.t('Đệm bản đồ offline', 'Offline map cache'),
                  subtitle: AppStrings.t(
                    'Ô bản đồ đã tải khi xem vị trí',
                    'Map tiles downloaded while viewing locations',
                  ),
                  sizeText: _formatBytes(_mapCacheBytes),
                ),
                Divider(height: 1, color: c.hairline),
                _cacheItemRow(
                  c,
                  icon: Icons.folder_delete_outlined,
                  title: AppStrings.t(
                    'Tệp tạm xử lý ảnh & video',
                    'Temporary media files',
                  ),
                  subtitle: AppStrings.t(
                    'Bộ đệm chụp/ghép tem và chia sẻ',
                    'Capture, stamping & sharing scratch files',
                  ),
                  sizeText: _formatBytes(_tempCacheBytes),
                ),
                Divider(height: 1, color: c.hairline),
                _cacheItemRow(
                  c,
                  icon: Icons.image_outlined,
                  title: AppStrings.t(
                    'Đệm hình ảnh trong RAM',
                    'In-memory image cache',
                  ),
                  subtitle: AppStrings.t(
                    'Ảnh thu nhỏ hiển thị nhanh',
                    'Fast-loading thumbnails',
                  ),
                  sizeText: _formatBytes(_imageMemoryBytes),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.bgControl,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.shield_outlined, color: c.emerald, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    AppStrings.t(
                      'Dọn bộ nhớ đệm an toàn tuyệt đối — ảnh, video và dữ liệu dự án đã lưu không bị xóa.',
                      'Clearing cache is completely safe — saved photos, videos, and project data will not be deleted.',
                    ),
                    style: TextStyle(
                      color: c.ink2,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 48,
            child: FilledButton.icon(
              key: const ValueKey('cache_clear_action_btn'),
              onPressed: _clearing ? null : _confirmAndClearCache,
              style: FilledButton.styleFrom(
                backgroundColor: c.skyDeep,
                foregroundColor: c.onAccent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: _clearing
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.onAccent,
                      ),
                    )
                  : const Icon(Icons.cleaning_services_rounded, size: 18),
              label: Text(
                _clearing
                    ? AppStrings.t(
                        'Đang dọn bộ nhớ đệm...',
                        'Clearing cache...',
                      )
                    : AppStrings.t('Dọn bộ nhớ đệm', 'Clear cache'),
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cacheItemRow(
    FulookColors c, {
    required IconData icon,
    required String title,
    required String subtitle,
    required String sizeText,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: c.bgControl,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: c.ink2, size: 18),
          ),
          const SizedBox(width: 12),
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
                  style: TextStyle(color: c.muted, fontSize: 11.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            sizeText,
            style: TextStyle(
              color: c.ink,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _MediaQualityScreen extends StatefulWidget {
  final SettingsController controller;

  const _MediaQualityScreen({required this.controller});

  @override
  State<_MediaQualityScreen> createState() => _MediaQualityScreenState();
}

class _MediaQualityScreenState extends State<_MediaQualityScreen> {
  static const MethodChannel _lensCh =
      MethodChannel('com.fulook.fulook/camera_lens');
  List<Map<String, dynamic>> _specs = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadHardwareSpecs());
  }

  Future<void> _loadHardwareSpecs() async {
    try {
      final raw =
          await _lensCh.invokeListMethod<dynamic>('getCameraHardwareSpecs');
      final parsed = <Map<String, dynamic>>[];
      if (raw != null) {
        for (final item in raw) {
          if (item is Map) {
            parsed.add(Map<String, dynamic>.from(item));
          }
        }
      }
      if (mounted) {
        setState(() {
          _specs = parsed;
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final safePad = MediaQuery.paddingOf(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final s = widget.controller.settings;
        final hasProbe = widget.controller.hasVideoCapabilityProbe;
        final maxCap = widget.controller.maxSupportedVideoQuality;

        return Scaffold(
          key: const ValueKey('media_quality_screen'),
          backgroundColor: c.bgChrome,
          appBar: AppBar(
            backgroundColor: c.bgChrome,
            elevation: 0,
            scrolledUnderElevation: 0,
            surfaceTintColor: Colors.transparent,
            centerTitle: true,
            leading: IconButton(
              icon: Icon(
                Icons.arrow_back_ios_new_rounded,
                color: c.ink,
                size: 19,
              ),
              onPressed: () => Navigator.of(context).pop(),
            ),
            title: Text(
              AppStrings.t('Chất lượng Ảnh & Video', 'Photo & Video Quality'),
              style: TextStyle(
                color: c.ink,
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(0.8),
              child: Container(height: 0.8, color: c.hairline),
            ),
          ),
          body: ListView(
            padding: EdgeInsets.fromLTRB(
              math.max(safePad.left, 16.0),
              12,
              math.max(safePad.right, 16.0),
              math.max(safePad.bottom, 16.0) + 20,
            ),
            children: [
              _sectionTitle(
                c,
                AppStrings.t('CHẤT LƯỢNG CHỤP ẢNH', 'PHOTO QUALITY'),
              ),
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  color: c.bgCard,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: c.hairline),
                ),
                child: Column(
                  children: [
                    for (int i = 0; i < PhotoQualityPreset.values.length; i++) ...[
                      if (i > 0) Divider(height: 1, color: c.hairline),
                      _photoOptionTile(
                        c,
                        preset: PhotoQualityPreset.values[i],
                        selected:
                            s.photoQuality == PhotoQualityPreset.values[i],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 18),
              _sectionTitle(
                c,
                AppStrings.t('CHẤT LƯỢNG QUAY VIDEO', 'VIDEO QUALITY'),
              ),
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  color: c.bgCard,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: c.hairline),
                ),
                child: Column(
                  children: [
                    for (int i = 0; i < VideoQualityPreset.values.length; i++) ...[
                      if (i > 0) Divider(height: 1, color: c.hairline),
                      _videoOptionTile(
                        c,
                        preset: VideoQualityPreset.values[i],
                        selected:
                            s.videoQuality == VideoQualityPreset.values[i],
                        supported: widget.controller.isVideoQualitySupported(
                          VideoQualityPreset.values[i],
                        ),
                        hasProbe: hasProbe,
                        maxCap: maxCap,
                      ),
                    ],
                  ],
                ),
              ),
              if (Platform.isAndroid || Platform.isIOS) ...[
                const SizedBox(height: 18),
                _sectionTitle(
                  c,
                  AppStrings.t(
                    'KHUNG HÌNH & CHỐNG RUNG',
                    'FRAME RATE & STABILIZATION',
                  ),
                ),
                const SizedBox(height: 8),
                _buildFpsAndEisCard(c, s),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _sectionTitle(FulookColors c, String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        text,
        style: TextStyle(
          color: c.muted,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _photoOptionTile(
    FulookColors c, {
    required PhotoQualityPreset preset,
    required bool selected,
  }) {
    final subtitle = switch (preset) {
      PhotoQualityPreset.fast => AppStrings.t(
          'Chụp tức thì, tối ưu tốc độ khi chụp nhanh liên tiếp',
          'Instant capture, optimized for rapid burst shots',
        ),
      PhotoQualityPreset.balanced => AppStrings.t(
          'Cân bằng giữa độ sắc nét và tốc độ lưu ảnh (Khuyên dùng)',
          'Balanced sharpness and save speed (Recommended)',
        ),
      PhotoQualityPreset.high => AppStrings.t(
          'Ưu tiên chất lượng xử lý cao nhất cho ảnh chi tiết sắc nét',
          'Prioritizes maximum processing quality for crisp details',
        ),
    };
    return InkWell(
      onTap: () {
        if (selected) return;
        HapticFeedback.selectionClick();
        widget.controller.updateSettings(photoQuality: preset);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              color: selected ? c.skyDeep : c.muted,
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    preset.displayName,
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(color: c.muted, fontSize: 11.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _videoOptionTile(
    FulookColors c, {
    required VideoQualityPreset preset,
    required bool selected,
    required bool supported,
    required bool hasProbe,
    required VideoQualityPreset maxCap,
  }) {
    final subtitle = switch (preset) {
      VideoQualityPreset.hd720 => AppStrings.t(
          '1280 × 720 · Nhẹ, tiết kiệm dung lượng',
          '1280 × 720 · Lightweight, saves storage',
        ),
      VideoQualityPreset.fhd1080 => AppStrings.t(
          '1920 × 1080 · Chuẩn Full HD rõ nét',
          '1920 × 1080 · Crisp Full HD standard',
        ),
      VideoQualityPreset.uhd4k => AppStrings.t(
          '3840 × 2160 · Siêu nét Ultra HD 4K',
          '3840 × 2160 · Ultra HD 4K sharp detail',
        ),
    };
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        if (!supported) {
          FulookFeedback.showInfo(
            context,
            AppStrings.t(
              'Ống kính hiện tại hỗ trợ tối đa ${maxCap.displayName}',
              'Current lens supports up to ${maxCap.displayName}',
            ),
          );
          return;
        }
        if (!selected) {
          widget.controller.updateSettings(videoQuality: preset);
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(
              !supported
                  ? Icons.lock_outline_rounded
                  : (selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded),
              color: !supported ? c.muted : (selected ? c.skyDeep : c.muted),
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    preset.displayName,
                    style: TextStyle(
                      color: supported ? c.ink : c.muted,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(color: c.muted, fontSize: 11.5),
                  ),
                ],
              ),
            ),
            if (hasProbe)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: supported
                      ? c.emerald.withValues(alpha: 0.14)
                      : c.bgControl,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  supported
                      ? AppStrings.t('Hỗ trợ', 'Supported')
                      : AppStrings.t('Không hỗ trợ', 'Unsupported'),
                  style: TextStyle(
                    color: supported ? c.emerald : c.muted,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFpsAndEisCard(FulookColors c, SettingsModel s) {
    final maxDeviceFps = _specs.isEmpty
        ? 60
        : _specs.fold<int>(
            30,
            (prev, cam) =>
                math.max(prev, (cam['maxFps'] as num?)?.toInt() ?? 30),
          );
    final anyEisSupported =
        _specs.isEmpty || _specs.any((cam) => cam['supportsEis'] == true);

    Widget fpsTile(int fps, String subtitle) {
      final supported = fps <= maxDeviceFps;
      final selected = s.videoFps == fps && supported;
      return InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          if (!supported) {
            FulookFeedback.showInfo(
              context,
              AppStrings.t(
                'Thiết bị hỗ trợ tối đa $maxDeviceFps fps',
                'Device supports up to $maxDeviceFps fps',
              ),
            );
            return;
          }
          if (!selected) {
            widget.controller.updateSettings(videoFps: fps);
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                !supported
                    ? Icons.lock_outline_rounded
                    : (selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded),
                color: !supported ? c.muted : (selected ? c.skyDeep : c.muted),
                size: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$fps fps',
                      style: TextStyle(
                        color: supported ? c.ink : c.muted,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(color: c.muted, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              if (_specs.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: supported
                        ? c.emerald.withValues(alpha: 0.14)
                        : c.bgControl,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    supported
                        ? AppStrings.t('Hỗ trợ', 'Supported')
                        : AppStrings.t('Không hỗ trợ', 'Unsupported'),
                    style: TextStyle(
                      color: supported ? c.emerald : c.muted,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        children: [
          fpsTile(
            30,
            AppStrings.t(
              'Ổn định, tiết kiệm pin & dung lượng khi quay dài',
              'Stable, saves battery & storage on long recordings',
            ),
          ),
          Divider(height: 1, color: c.hairline),
          fpsTile(
            60,
            AppStrings.t(
              'Chuyển động siêu mượt khi lia máy ngoài hiện trường',
              'Ultra-smooth motion when panning in the field',
            ),
          ),
          Divider(height: 1, color: c.hairline),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Icon(Icons.vibration_rounded, color: c.skyDeep, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.t(
                          'Chống rung khi quay',
                          'Video Stabilization',
                        ),
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        anyEisSupported
                            ? AppStrings.t(
                                'Giảm rung lắc khi vừa đi vừa quay video',
                                'Reduces shake while walking and recording',
                              )
                            : AppStrings.t(
                                'Thiết bị không hỗ trợ chống rung video',
                                'Video stabilization is not supported on this device',
                              ),
                        style: TextStyle(color: c.muted, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                FulookIosSwitch(
                  value: s.videoStabilization && anyEisSupported,
                  onChanged: anyEisSupported
                      ? (v) {
                          widget.controller
                              .updateSettings(videoStabilization: v);
                        }
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsSubPageScaffold extends StatelessWidget {
  final String title;
  final String Function()? titleBuilder;
  final SettingsController controller;
  final Listenable? syncListenable;
  final Widget? Function(
    BuildContext context,
    FulookColors c,
    SettingsModel settings,
  )? trailingBuilder;
  final Widget Function(
    BuildContext context,
    FulookColors c,
    SettingsModel settings,
  ) bodyBuilder;

  const _SettingsSubPageScaffold({
    required this.title,
    this.titleBuilder,
    required this.controller,
    this.syncListenable,
    this.trailingBuilder,
    required this.bodyBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final merged = syncListenable == null
        ? controller
        : Listenable.merge([controller, syncListenable!]);
    return ListenableBuilder(
      listenable: merged,
      builder: (context, _) {
        final c = context.fulook;
        final settings = controller.settings;
        final safePadding = MediaQuery.paddingOf(context);
        final isCompact = MediaQuery.sizeOf(context).height < 460;
        final trailing = trailingBuilder?.call(context, c, settings);

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: fulookSystemUiOverlay(settings.themeMode),
          child: Scaffold(
            backgroundColor: c.bgChrome,
            body: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: c.bgChrome,
                      border: Border(
                        bottom: BorderSide(color: c.hairline, width: 0.8),
                      ),
                    ),
                    height: isCompact ? 48 : 52,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: IconButton(
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              Navigator.of(context).pop();
                            },
                            tooltip: AppStrings.t('Quay lại', 'Back'),
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              Icons.arrow_back_ios_new_rounded,
                              color: c.ink,
                              size: 20,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            titleBuilder?.call() ?? title,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                        const SizedBox(width: 44, height: 44),
                      ],
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        14,
                        16,
                        math.max(safePadding.bottom, 16.0) + 16.0,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 680),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (trailing != null) ...[
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: trailing,
                                ),
                                const SizedBox(height: 8),
                              ],
                              bodyBuilder(context, c, settings),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _UserGuideScreen extends StatelessWidget {
  const _UserGuideScreen();

  @override
  Widget build(BuildContext context) {
    final c = FulookColors.forMode(
      SettingsController.instance.settings.themeMode,
    );
    final safePad = MediaQuery.paddingOf(context);
    final sections = <({
      IconData icon,
      String title,
      String summary,
      List<String> steps,
    })>[
      (
        icon: Icons.camera_alt_rounded,
        title: AppStrings.t(
          '1. Chụp ảnh, chụp liên tục & quay video',
          '1. Photo, Continuous Burst & Video',
        ),
        summary: AppStrings.t(
          'Thao tác nhanh trên màn hình máy ảnh chính.',
          'Quick controls on the main camera screen.',
        ),
        steps: [
          AppStrings.t(
            'Chạm nút chụp để chụp ảnh kèm tem GPS; nhấn giữ nút chụp để chụp liên tục với nhịp đều tay và thả ra để dừng.',
            'Tap the shutter to capture a GPS-stamped photo; press and hold to burst-shoot at a steady pace and release to stop.',
          ),
          AppStrings.t(
            'Chuyển sang tab Video để quay kèm ghim vị trí cố định trên khung hình, hỗ trợ cả quay ngang và quay dọc.',
            'Switch to the Video tab to record with a locked position stamp in both portrait and landscape.',
          ),
        ],
      ),
      (
        icon: Icons.document_scanner_rounded,
        title: AppStrings.t(
          '2. Quét tài liệu & giữ màu tự nhiên',
          '2. Document Scan & Natural Color',
        ),
        summary: AppStrings.t(
          'Chụp giấy tờ, hóa đơn hoặc bảng trắng rõ nét mà không bị lóa.',
          'Capture paperwork, receipts, or whiteboards clearly without glare.',
        ),
        steps: [
          AppStrings.t(
            'Chế độ Quét giữ ánh sáng trung thực ngay sau khi chụp để chữ không bị cháy sáng.',
            'Scan mode preserves balanced exposure right after capture so text stays legible.',
          ),
          AppStrings.t(
            'Có thể tinh chỉnh bộ lọc, cắt góc hoặc xuất PDF nhiều trang trực tiếp trong trình xem lại.',
            'Adjust filters, crop edges, or export multi-page PDFs directly in the review screen.',
          ),
        ],
      ),
      (
        icon: Icons.edit_location_alt_rounded,
        title: AppStrings.t(
          '3. Tùy biến tem GPS & Stamp Studio',
          '3. GPS Stamp & Stamp Studio',
        ),
        summary: AppStrings.t(
          'Cá nhân hóa mẫu tem, logo, tọa độ và thời gian.',
          'Customize stamp layout, logo, coordinates, and timestamps.',
        ),
        steps: [
          AppStrings.t(
            'Chạm trực tiếp vào tem trên màn hình chụp, hoặc vào Cài đặt → Tem GPS → Studio Tem để chọn mẫu tem, ẩn/hiện cao độ, la bàn, thời tiết hoặc thêm ghi chú công việc.',
            'Tap the live stamp on the camera screen, or open Settings → GPS Stamp → Stamp Studio to pick templates, toggle altitude, compass, weather, or add notes.',
          ),
          AppStrings.t(
            'Bật "Lưu thêm ảnh gốc" (Pro) nếu bạn muốn giữ song song 1 bản sạch không tem.',
            'Enable "Save unwatermarked original" (Pro) to keep a clean copy alongside the stamped photo.',
          ),
        ],
      ),
      (
        icon: Icons.verified_user_rounded,
        title: AppStrings.t(
          '4. Bảo mật, xác thực & công cụ ngoại tuyến',
          '4. Security, Verification & Offline Tools',
        ),
        summary: AppStrings.t(
          'Kiểm tra tính nguyên bản của ảnh/video và định vị khi mất mạng.',
          'Verify media integrity and navigate even without internet.',
        ),
        steps: [
          AppStrings.t(
            'Mỗi tệp được ký mã xác thực cục bộ và lưu siêu dữ liệu an toàn giúp kiểm tra xem tệp có bị chỉnh sửa hay không.',
            'Each captured file receives a local integrity seal so you can verify whether it has been altered.',
          ),
          AppStrings.t(
            'Dùng màn hình Vệ tinh GNSS, Địa điểm & Mốc đo 0m trong Cài đặt để theo dõi tín hiệu GPS khi tác nghiệp vùng sâu vùng xa.',
            'Use GNSS Satellites, Saved Places, and the 0m Anchor inside Settings when working in remote offline areas.',
          ),
        ],
      ),
    ];

    return Scaffold(
      backgroundColor: c.bgElevated,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildDestinationBar(
              context,
              c,
              AppStrings.t('Hướng dẫn sử dụng', 'User Guide'),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  math.max(safePad.bottom, 16) + 20,
                ),
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: c.bgCard,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: c.hairline),
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Image.asset(
                            SeasonalIconService.instance.activeInAppAssetPath,
                            width: 48,
                            height: 48,
                            fit: BoxFit.cover,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                AppStrings.t(
                                  'Làm chủ Fulook trong 2 phút',
                                  'Master Fulook in 2 minutes',
                                ),
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                AppStrings.t(
                                  'Tổng hợp các thao tác quan trọng khi chụp ảnh, đóng dấu GPS và quản lý dữ liệu.',
                                  'Essential workflows for GPS capture, stamp customization, and media verification.',
                                ),
                                style: TextStyle(
                                  color: c.ink2,
                                  fontSize: 12.5,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  for (final sec in sections) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: c.bgCard,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: c.hairline),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: c.skyDeep.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  sec.icon,
                                  color: c.skyDeep,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  sec.title,
                                  style: TextStyle(
                                    color: c.ink,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            sec.summary,
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 12.5,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 10),
                          for (final step in sec.steps)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Container(
                                      width: 5,
                                      height: 5,
                                      decoration: BoxDecoration(
                                        color: c.skyDeep,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      step,
                                      style: TextStyle(
                                        color: c.ink,
                                        fontSize: 13,
                                        height: 1.42,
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
                  const SizedBox(height: 4),
                  FilledButton.icon(
                    onPressed: () => showFulookOnboarding(context),
                    style: FilledButton.styleFrom(
                      backgroundColor: c.skyDeep,
                      foregroundColor: c.onAccent,
                      minimumSize: const Size.fromHeight(48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.play_circle_outline_rounded, size: 19),
                    label: Text(
                      AppStrings.t(
                        'Xem lại trình hướng dẫn 5 bước',
                        'Replay 5-step interactive walkthrough',
                      ),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PrivacyPolicyScreen extends StatelessWidget {
  final void Function(String message, {Duration duration}) onShowSnack;

  const _PrivacyPolicyScreen({required this.onShowSnack});

  @override
  Widget build(BuildContext context) {
    final c = FulookColors.forMode(
      SettingsController.instance.settings.themeMode,
    );
    final safePad = MediaQuery.paddingOf(context);
    final clauses = <({IconData icon, String title, String body})>[
      (
        icon: Icons.shield_outlined,
        title: AppStrings.t(
          '1. Nguyên tắc lưu trữ tại thiết bị (Local-First)',
          '1. Local-First Data Principle',
        ),
        body: AppStrings.t(
          'Fulook không yêu cầu tài khoản đăng nhập và không tải ảnh, video hay nhật ký vị trí cá nhân của bạn lên máy chủ riêng. Mọi dữ liệu chụp được xử lý và lưu trữ trực tiếp trên thiết bị.',
          'Fulook does not require an account and never uploads your personal photos, videos, or location history to private servers. Everything is processed and stored locally on your device.',
        ),
      ),
      (
        icon: Icons.camera_alt_outlined,
        title: AppStrings.t('2. Quyền Máy ảnh & Micro', '2. Camera & Microphone'),
        body: AppStrings.t(
          'Chỉ được kích hoạt khi bạn mở giao diện chụp ảnh, quét tài liệu hoặc bấm quay video. Fulook tuyệt đối không ghi âm hoặc chụp hình ngầm khi ứng dụng ở nền.',
          'Activated only while you are using the camera, document scanner, or video recorder. Fulook never captures audio or video in the background.',
        ),
      ),
      (
        icon: Icons.location_on_outlined,
        title: AppStrings.t(
          '3. Vị trí GPS, GNSS & Cảm biến',
          '3. GPS Location, GNSS & Sensors',
        ),
        body: AppStrings.t(
          'Tọa độ GPS, độ cao, thông số vệ tinh và hướng la bàn được dùng để gắn tem lên ảnh/video, lưu địa điểm ngoại tuyến và đo khoảng cách mốc 0m. Khi có mạng, tọa độ chỉ được gửi tới dịch vụ bản đồ/thời tiết để lấy tên đường và dự báo thời tiết tương ứng.',
          'GPS coordinates, altitude, satellite telemetry, and compass heading are used to stamp media, save offline places, and measure 0m anchor distance. When online, coordinates are sent solely to map/weather providers to resolve street names and forecasts.',
        ),
      ),
      (
        icon: Icons.photo_library_outlined,
        title: AppStrings.t(
          '4. Thư viện ảnh & Lưu trữ cục bộ',
          '4. Media Library & Local Storage',
        ),
        body: AppStrings.t(
          'Quyền truy cập thư viện giúp lưu ảnh/video đã đóng tem vào album của bạn và xem lại lịch sử chụp. Khi bạn xóa tệp trong ứng dụng hoặc gỡ cài đặt, dữ liệu cục bộ do ứng dụng quản lý sẽ được xóa theo.',
          'Media permissions allow saving stamped photos/videos to your gallery and viewing capture history. Deleting items or uninstalling removes app-managed local data.',
        ),
      ),
      (
        icon: Icons.notifications_none_rounded,
        title: AppStrings.t(
          '5. Thông báo cục bộ',
          '5. Local Notifications',
        ),
        body: AppStrings.t(
          'Nếu bạn cấp quyền, ứng dụng chỉ gửi thông báo cục bộ vào cuối ngày (21:00) để tổng kết số ảnh/video bạn đã chụp trong ngày hoặc dự báo thời tiết ngày mai.',
          'When permitted, local notifications are scheduled only for the evening summary (9:00 PM) reporting your daily capture count or tomorrow’s weather forecast.',
        ),
      ),
      (
        icon: Icons.ads_click_outlined,
        title: AppStrings.t(
          '6. Quảng cáo & Mua hàng trong ứng dụng',
          '6. Ads & In-App Purchases',
        ),
        body: AppStrings.t(
          'Phiên bản miễn phí sử dụng Google AdMob để hiển thị quảng cáo tuân thủ chính sách bảo mật của Google. Giao dịch nâng cấp Fulook Pro được xử lý an toàn qua Google Play / App Store; Fulook không thu thập thông tin thẻ thanh toán. Khi nâng cấp Pro, toàn bộ quảng cáo sẽ được tắt.',
          'The free version uses Google AdMob under Google’s privacy policy. Fulook Pro purchases are processed securely by Google Play / App Store; Fulook never accesses payment card details. Upgrading to Pro removes all ads.',
        ),
      ),
      (
        icon: Icons.mail_outline_rounded,
        title: AppStrings.t(
          '7. Liên hệ & Quyền kiểm soát của bạn',
          '7. Contact & Your Controls',
        ),
        body: AppStrings.t(
          'Bạn có thể thu hồi bất kỳ quyền nào trong Cài đặt hệ thống hoặc xóa dữ liệu ứng dụng bất cứ lúc nào. Mọi thắc mắc xin liên hệ: mon2k3nd@gmail.com.',
          'You may revoke any permission in system Settings or clear app data at any time. For privacy inquiries, contact: mon2k3nd@gmail.com.',
        ),
      ),
    ];

    return Scaffold(
      backgroundColor: c.bgElevated,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildDestinationBar(
              context,
              c,
              AppStrings.t('Chính sách quyền riêng tư', 'Privacy Policy'),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  math.max(safePad.bottom, 16) + 20,
                ),
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: c.bgCard,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: c.hairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppStrings.t(
                            'Cam kết bảo vệ quyền riêng tư',
                            'Our Privacy Commitment',
                          ),
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          AppStrings.t(
                            'Cập nhật lần cuối: 2026 · Áp dụng cho Fulook trên Android & iOS',
                            'Last updated: 2026 · Applies to Fulook on Android & iOS',
                          ),
                          style: TextStyle(
                            color: c.skyText,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  for (final clause in clauses)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(15),
                      decoration: BoxDecoration(
                        color: c.bgCard,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: c.hairline),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: c.skyDeep.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              clause.icon,
                              color: c.skyDeep,
                              size: 18,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  clause.title,
                                  style: TextStyle(
                                    color: c.ink,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  clause.body,
                                  style: TextStyle(
                                    color: c.ink2,
                                    fontSize: 12.5,
                                    height: 1.45,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    onPressed: () async {
                      HapticFeedback.selectionClick();
                      final tileCache = MapTileCacheService.instance;
                      final isOnline =
                          !tileCache.isKnownOffline && await tileCache.isOnline();
                      if (!isOnline) {
                        await Clipboard.setData(
                          const ClipboardData(
                            text: LocationService.privacyPolicyUrl,
                          ),
                        );
                        onShowSnack(
                          AppStrings.t(
                            'Đang ngoại tuyến — đã sao chép liên kết chính sách quyền riêng tư.',
                            'Offline — privacy policy link copied to clipboard.',
                          ),
                        );
                        return;
                      }
                      final opened = await LocationService.instance
                          .openExternalUrl(LocationService.privacyPolicyUrl);
                      if (!opened) {
                        await Clipboard.setData(
                          const ClipboardData(
                            text: LocationService.privacyPolicyUrl,
                          ),
                        );
                        onShowSnack(
                          AppStrings.t(
                            'Đã sao chép liên kết chính sách quyền riêng tư.',
                            'Privacy policy link copied to clipboard.',
                          ),
                        );
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: c.skyText,
                      side: BorderSide(color: c.hairline),
                      minimumSize: const Size.fromHeight(48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 17),
                    label: Text(
                      AppStrings.t(
                        'Xem bản đầy đủ trực tuyến',
                        'View full policy online',
                      ),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _buildDestinationBar(
  BuildContext context,
  FulookColors c,
  String title,
) {
  return Container(
    padding: const EdgeInsets.fromLTRB(8, 6, 16, 10),
    decoration: BoxDecoration(
      color: c.bgElevated,
      border: Border(bottom: BorderSide(color: c.hairline, width: 0.7)),
    ),
    child: Row(
      children: [
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          tooltip: AppStrings.t('Quay lại', 'Back'),
          icon: Icon(Icons.arrow_back_rounded, color: c.ink, size: 22),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: c.ink,
              fontSize: 17.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    ),
  );
}
