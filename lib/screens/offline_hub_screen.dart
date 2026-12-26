import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/integrity_verify_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/map_tile_cache_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_coach_marks.dart';
import 'package:fulook/widgets/fulook_feedback.dart';

enum OfflineHubSection { all, gnss, field, storage, integrity }

/// Screen 5: Trung tâm Offline & Vệ tinh GNSS.
/// Displays live static GNSS skyplot (updating only when satellite snapshots
/// arrive), real GPS accuracy/coordinates, offline DB summary, and local storage stats.
class OfflineHubScreen extends StatefulWidget {
  final OfflineHubSection initialSection;

  const OfflineHubScreen({
    super.key,
    this.initialSection = OfflineHubSection.all,
  });

  @override
  State<OfflineHubScreen> createState() => _OfflineHubScreenState();
}

class _OfflineHubScreenState extends State<OfflineHubScreen>
    with WidgetsBindingObserver {
  late OfflineHubSection _activeSection = widget.initialSection;
  final LocationService _locationService = LocationService.instance;
  final SettingsController _settingsController = SettingsController.instance;

  StreamSubscription<GnssSnapshot>? _gnssSub;
  StreamSubscription<Position>? _positionSub;
  StreamSubscription<GpsStatus>? _statusSub;
  StreamSubscription<List<SavedPlace>>? _savedPlacesSub;
  StreamSubscription<bool>? _anchorSub;

  final ValueNotifier<GnssSnapshot> _gnssNotifier =
      ValueNotifier<GnssSnapshot>(const GnssSnapshot());
  final ValueNotifier<Position?> _positionNotifier = ValueNotifier<Position?>(
    null,
  );
  final ValueNotifier<GpsStatus> _gpsStatusNotifier = ValueNotifier<GpsStatus>(
    GpsStatus.searching,
  );

  GnssSnapshot get _gnss => _gnssNotifier.value;
  Position? get _position => _positionNotifier.value;
  GpsStatus get _gpsStatus => _gpsStatusNotifier.value;

  /// Reference-counted GNSS owner id so CameraScreen route pauses never kill
  /// the live satellite stream while this hub is open.
  static const String _gnssOwnerId = 'offline_hub';

  /// Max horizontal GPS error (m) accepted for 0m anchors & saved places.
  static const double _maxTrustedFixAccuracyM = 50.0;

  StorageStats? _storageStats;
  int _mapTileCacheBytes = 0;
  bool _clearingMapCache = false;
  bool _isNetworkOffline = false;
  bool _isPrecachingTiles = false;
  int _precacheDone = 0;
  int _precacheTotal = 0;
  List<SavedPlace> _savedPlaces = const [];
  bool _loadingStorage = true;
  bool _storageLoadFailed = false;
  bool _isRefreshingLocation = false;
  BatchIntegritySummary? _integritySummary;
  bool _isAuditingIntegrity = false;
  bool _isSealingIntegrity = false;
  bool _integrityDetailsExpanded = false;

  final GlobalKey _coachTabsKey = GlobalKey();
  final GlobalKey _coachGnssKey = GlobalKey();
  final GlobalKey _coachIntegrityKey = GlobalKey();
  Timer? _coachTimer;
  OverlayEntry? _coachOverlayEntry;

  @override
  void initState() {
    super.initState();
    _gnssNotifier.value = _locationService.currentGnss;
    _positionNotifier.value = _locationService.currentPosition;
    _gpsStatusNotifier.value = _locationService.gpsStatus;
    _savedPlaces = _locationService.savedPlaces;

    final cachedStats = StorageService.instance.peekCachedStats;
    if (cachedStats != null) {
      _storageStats = cachedStats;
      _loadingStorage = false;
    }

    WidgetsBinding.instance.addObserver(this);
    _locationService.startGnssMonitoring(force: true, ownerId: _gnssOwnerId);
    _locationService.loadSavedPlaces();
    _settingsController.addListener(_onSettingsChanged);

    _gnssSub = _locationService.gnssStream.listen((snapshot) {
      if (mounted) _gnssNotifier.value = snapshot;
    });
    _positionSub = _locationService.positionStream.listen((pos) {
      if (mounted) _positionNotifier.value = pos;
    });
    _statusSub = _locationService.statusStream.listen((status) {
      if (mounted) _gpsStatusNotifier.value = status;
    });
    _savedPlacesSub = _locationService.savedPlacesStream.listen((places) {
      if (mounted) setState(() => _savedPlaces = places);
    });
    _anchorSub = _locationService.anchorStream.listen((_) {
      if (mounted) setState(() {});
    });

    _loadStorageStats();
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      unawaited(_refreshNetworkStatus());
    }
    _coachTimer = Timer(
      const Duration(milliseconds: 450),
      _maybeShowOfflineHubCoachMarks,
    );
  }

  void _removeCoachOverlay() {
    _coachOverlayEntry?.remove();
    _coachOverlayEntry = null;
  }

  Future<void> _maybeShowOfflineHubCoachMarks() async {
    if (!mounted ||
        _coachOverlayEntry != null ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    if (!await FulookCoachMarksOverlay.shouldShowForScreen('offline_hub')) {
      return;
    }
    if (!mounted ||
        _coachOverlayEntry != null ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    final steps = <CoachMarkStep>[
      if (_coachTabsKey.currentContext != null)
        CoachMarkStep(
          targetKey: _coachTabsKey,
          title: AppStrings.t('Bộ lọc khu vực', 'Section Filter'),
          description: AppStrings.t('Chuyển nhanh giữa Vệ tinh, Mốc & Điểm, Lưu trữ và SHA-256', 'Quickly switch between Satellites, Anchors & Places, Storage, and SHA-256'),
        ),
      if (_coachGnssKey.currentContext != null)
        CoachMarkStep(
          targetKey: _coachGnssKey,
          title: AppStrings.t('Vệ tinh GNSS & Tọa độ', 'GNSS Satellites & Coordinates'),
          description: AppStrings.t('Theo dõi tín hiệu vệ tinh, sai số GPS và làm mới định vị', 'Monitor satellite signals, GPS accuracy, and refresh location'),
        ),
      if (_coachIntegrityKey.currentContext != null)
        CoachMarkStep(
          targetKey: _coachIntegrityKey,
          title: AppStrings.t('Toàn vẹn SHA-256', 'SHA-256 Integrity'),
          description: AppStrings.t('Quét và niêm phong dấu vân tay số để xác thực ảnh/video', 'Scan and seal digital fingerprints to verify photos and videos'),
        ),
    ];
    if (steps.isEmpty) return;
    await FulookCoachMarksOverlay.markScreenSeen('offline_hub');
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
    WidgetsBinding.instance.removeObserver(this);
    _coachTimer?.cancel();
    _removeCoachOverlay();
    _locationService.stopGnssMonitoring(ownerId: _gnssOwnerId);
    _settingsController.removeListener(_onSettingsChanged);
    _gnssSub?.cancel();
    _positionSub?.cancel();
    _statusSub?.cancel();
    _savedPlacesSub?.cancel();
    _anchorSub?.cancel();
    _gnssNotifier.dispose();
    _positionNotifier.dispose();
    _gpsStatusNotifier.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_locationService.startPositionStreamIfPermitted());
      unawaited(_locationService.refreshLocationNow());
      unawaited(_refreshNetworkStatus());
    }
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  bool get _isOfflineNow =>
      _isNetworkOffline || MapTileCacheService.instance.isKnownOffline;

  Future<void> _refreshNetworkStatus() async {
    final online = await MapTileCacheService.instance.isOnline();
    if (!mounted) return;
    final offline = !online;
    if (offline != _isNetworkOffline) {
      setState(() => _isNetworkOffline = offline);
    }
  }

  Future<void> _loadStorageStats({bool userInitiated = false}) async {
    if (userInitiated) {
      HapticFeedback.selectionClick();
      setState(() => _loadingStorage = true);
    }
    try {
      final stats = await StorageService.instance.getLocalStorageStats();
      final tileBytes = await MapTileCacheService.instance.getDiskCacheBytes();
      if (!mounted) return;
      setState(() {
        _storageStats = stats;
        _mapTileCacheBytes = tileBytes;
        _storageLoadFailed = false;
        _loadingStorage = false;
      });
    } catch (_) {
      if (!mounted) return;
      // Never fake "0 MB" on failure: keep the last real reading (if any)
      // and surface the read error honestly.
      setState(() {
        _storageLoadFailed = true;
        _loadingStorage = false;
      });
    }
  }

  void _showHubSnack(
    String message, {
    SnackBarAction? action,
    FulookFeedbackTone tone = FulookFeedbackTone.info,
  }) {
    if (!mounted) return;
    if (action == null) {
      FulookFeedback.show(
        context,
        message,
        tone: tone,
        duration: const Duration(seconds: 2),
      );
      return;
    }
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          duration: const Duration(seconds: 4),
        ),
      );
  }

  static bool _isUsablePosition(Position? p) =>
      p != null &&
      p.latitude.isFinite &&
      p.longitude.isFinite &&
      (p.latitude != 0.0 || p.longitude != 0.0);

  /// Returns a Vietnamese reason when [p] is not trustworthy enough to be
  /// stored as a 0m anchor / saved place, or `null` when it is acceptable.
  String? _untrustedFixReason(Position? p) {
    if (!_isUsablePosition(p)) {
      return AppStrings.t('Chưa có tọa độ GPS thực — ra nơi thoáng rồi bấm "Làm mới định vị".', 'No real GPS fix yet — move to open sky and tap "Refresh location".');
    }
    if (p!.isMocked ||
        _locationService.currentDeviceSecurity.isMockLocationDetected) {
      return AppStrings.t('Phát hiện vị trí giả lập (Fake GPS) — không thể dùng tọa độ này.', 'Mock location (Fake GPS) detected — cannot use these coordinates.');
    }
    if (!p.accuracy.isFinite || p.accuracy <= 0) {
      return AppStrings.t('Thiết bị không báo sai số GPS — chưa đủ tin cậy để lưu tọa độ.', 'Device did not report GPS accuracy — not reliable enough to save.');
    }
    if (p.accuracy > _maxTrustedFixAccuracyM) {
      return AppStrings.t('Sai số GPS hiện tại ±${p.accuracy.round()}m quá lớn (> ${_maxTrustedFixAccuracyM.round()}m) — ra nơi thoáng để khóa vệ tinh.', 'Current GPS accuracy ±${p.accuracy.round()}m is too high (> ${_maxTrustedFixAccuracyM.round()}m) — move to open sky.');
    }
    return null;
  }

  Future<void> _openAppSettingsSafely() async {
    try {
      final opened = await Geolocator.openAppSettings();
      if (!opened && mounted) {
        _showHubSnack(AppStrings.t('Không thể mở Cài đặt ứng dụng trên thiết bị này.', 'Unable to open App Settings on this device.'));
      }
    } catch (_) {
      if (mounted) {
        _showHubSnack(AppStrings.t('Không thể mở Cài đặt ứng dụng trên thiết bị này.', 'Unable to open App Settings on this device.'));
      }
    }
  }

  Future<void> _refreshLocation() async {
    if (_isRefreshingLocation) return;
    HapticFeedback.selectionClick();
    final prevTimestamp = _position?.timestamp;
    final prevAddress = _locationService.currentAddress;
    setState(() => _isRefreshingLocation = true);
    Object? refreshError;
    try {
      _locationService.startGnssMonitoring(force: true, ownerId: _gnssOwnerId);
      await Future.wait([
        _locationService.refreshGnssNow(),
        _refreshNetworkStatus(),
      ]);
    } catch (e) {
      refreshError = e;
    } finally {
      if (mounted) {
        _gnssNotifier.value = _locationService.currentGnss;
        _positionNotifier.value = _locationService.currentPosition;
        _gpsStatusNotifier.value = _locationService.gpsStatus;
        setState(() => _isRefreshingLocation = false);
      }
    }
    if (!mounted) return;

    final status = _locationService.gpsStatus;
    final pos = _locationService.currentPosition;
    final gnss = _locationService.currentGnss;
    if (status == GpsStatus.disabled) {
      _showHubSnack(
        AppStrings.t('Dịch vụ vị trí (GPS) đang tắt — bật GPS để định vị.', 'Location services (GPS) are off — enable GPS to locate.'),
        action: SnackBarAction(
          label: AppStrings.t('Mở cài đặt', 'Open Settings'),
          onPressed: () =>
              unawaited(_locationService.openSystemLocationSettings()),
        ),
      );
      return;
    }
    if (status == GpsStatus.denied) {
      _showHubSnack(
        AppStrings.t('Ứng dụng chưa được cấp quyền Vị trí.', 'Location permission has not been granted.'),
        action: SnackBarAction(
          label: AppStrings.t('Cấp quyền', 'Grant'),
          onPressed: () => unawaited(_openAppSettingsSafely()),
        ),
      );
      return;
    }
    if (refreshError != null) {
      FulookFeedback.showError(
        context,
        refreshError,
        fallback: AppStrings.t('Không làm mới được định vị lúc này. Vui lòng thử lại.', 'Unable to refresh location right now. Please try again.'),
      );
      return;
    }
    if (!_isUsablePosition(pos)) {
      _showHubSnack(
        gnss.unavailableReason ??
            AppStrings.t('Chưa lấy được vị trí — ra nơi thoáng và thử lại.', 'Could not get location — move to open sky and try again.'),
      );
      return;
    }
    final newAddress = _locationService.currentAddress?.trim();
    final addressChanged =
        newAddress != null && newAddress.isNotEmpty && newAddress != prevAddress;
    final isFresh =
        prevTimestamp == null ||
        pos!.timestamp.isAfter(prevTimestamp) ||
        addressChanged;
    final accPart = (pos!.accuracy.isFinite && pos.accuracy > 0)
        ? ' ±${pos.accuracy.round()}m'
        : '';
    final detailPart = Platform.isIOS
        ? (newAddress != null && newAddress.isNotEmpty
            ? ' • $newAddress'
            : '')
        : (gnss.usedCount > 0
            ? AppStrings.t(' • ${gnss.usedCount}/${gnss.totalCount} vệ tinh dùng định vị', ' • ${gnss.usedCount}/${gnss.totalCount} satellites in fix')
            : AppStrings.t(' • chưa có vệ tinh tham gia định vị', ' • no satellites in fix yet'));
    _showHubSnack(
      isFresh
          ? AppStrings.t('Đã cập nhật vị trí$accPart$detailPart', 'Location updated$accPart$detailPart')
          : AppStrings.t('Chưa có bản định vị mới — vẫn dùng vị trí trước đó$accPart$detailPart', 'No newer fix — keeping previous location$accPart$detailPart'),
    );
  }

  String _formatStorageSize(int bytes) {
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(bytes < 10 * 1024 ? 1 : 0)} KB';
    }
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
    return '${mb.toStringAsFixed(1)} MB';
  }

  static String _formatAge(Duration d) {
    final s = d.inSeconds;
    if (s < 60) return AppStrings.t('$s giây trước', '${s}s ago');
    if (s < 3600) return AppStrings.t('${d.inMinutes} phút trước', '${d.inMinutes}m ago');
    return AppStrings.t('${d.inHours} giờ trước', '${d.inHours}h ago');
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
            if (widget.initialSection == OfflineHubSection.all)
              KeyedSubtree(key: _coachTabsKey, child: _buildSectionTabs(c)),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: ListView(
                    scrollCacheExtent: const ScrollCacheExtent.pixels(2500),
                    padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad),
                    children: [
                      if (_activeSection == OfflineHubSection.gnss) ...[
                        _buildDedicatedSectionHero(
                          c,
                          icon: Icons.satellite_alt_rounded,
                          title: AppStrings.t(
                            'Vệ tinh GNSS & Tín hiệu',
                            'GNSS Satellites & Signal',
                          ),
                          subtitle: AppStrings.t(
                            'Theo dõi trạng thái khóa vệ tinh, sai số ngang (m), độ cao và chất lượng tín hiệu GPS/GLONASS/Galileo theo thời gian thực.',
                            'Monitor satellite fix status, horizontal accuracy (m), altitude, and real-time GPS/GLONASS/Galileo signal quality.',
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_activeSection == OfflineHubSection.all ||
                          _activeSection == OfflineHubSection.gnss) ...[
                        KeyedSubtree(
                          key: _coachGnssKey,
                          child: RepaintBoundary(
                            child: ListenableBuilder(
                              listenable: Listenable.merge([
                                _gnssNotifier,
                                _positionNotifier,
                                _gpsStatusNotifier,
                              ]),
                              builder: (context, _) => _buildGnssSection(c),
                            ),
                          ),
                        ),
                      ],
                      if (_activeSection == OfflineHubSection.all) ...[
                        const SizedBox(height: 18),
                        _insetDivider(c),
                        const SizedBox(height: 16),
                      ],
                      if (_activeSection == OfflineHubSection.field) ...[
                        _buildDedicatedSectionHero(
                          c,
                          icon: Icons.place_rounded,
                          title: AppStrings.t(
                            'Địa điểm & Mốc đo 0m',
                            'Places & 0m Anchor',
                          ),
                          subtitle: AppStrings.t(
                            'Đặt mốc 0m để đo khoảng cách thực địa và lưu nhanh tọa độ công trình, điểm khảo sát dùng lại khi ngoại tuyến.',
                            'Set a 0m anchor for field distance measurements and save worksite or survey coordinates for offline reuse.',
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_activeSection == OfflineHubSection.all ||
                          _activeSection == OfflineHubSection.field) ...[
                        _buildSectionLabel(c, AppStrings.t('THƯỚC ĐO KHOẢNG CÁCH GPS (0M)', 'GPS DISTANCE ANCHOR (0M)')),
                        const SizedBox(height: 8),
                        RepaintBoundary(
                          child: ValueListenableBuilder<Position?>(
                            valueListenable: _positionNotifier,
                            builder: (context, _, _) =>
                                _buildDistanceAnchorSection(c),
                          ),
                        ),
                        const SizedBox(height: 18),
                        _insetDivider(c),
                        const SizedBox(height: 16),
                        _buildSavedPlacesHeader(c),
                        const SizedBox(height: 8),
                        RepaintBoundary(child: _buildSavedPlacesSection(c)),
                      ],
                      if (_activeSection == OfflineHubSection.all) ...[
                        const SizedBox(height: 18),
                        _insetDivider(c),
                        const SizedBox(height: 16),
                      ],
                      if (_activeSection == OfflineHubSection.all ||
                          _activeSection == OfflineHubSection.storage) ...[
                        _buildSectionLabel(c, AppStrings.t('LƯU TRỮ', 'STORAGE')),
                        const SizedBox(height: 8),
                        RepaintBoundary(child: _buildLocalStorageSection(c)),
                      ],
                      if (_activeSection == OfflineHubSection.all) ...[
                        const SizedBox(height: 18),
                        _insetDivider(c),
                        const SizedBox(height: 16),
                      ],
                      if (_activeSection == OfflineHubSection.integrity) ...[
                        _buildDedicatedSectionHero(
                          c,
                          icon: Icons.verified_user_rounded,
                          title: AppStrings.t(
                            'Bảo mật & Kiểm tra toàn vẹn',
                            'Security & Integrity Audit',
                          ),
                          subtitle: AppStrings.t(
                            'Xác minh tệp ảnh/video còn nguyên bản so với lúc chụp bằng chữ ký cục bộ và nhật ký kiểm chứng.',
                            'Verify whether captured photos and videos remain unaltered using local cryptographic seals and audit records.',
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_activeSection == OfflineHubSection.all ||
                          _activeSection == OfflineHubSection.integrity) ...[
                        _buildSectionLabel(c, AppStrings.t('BẢO MẬT & TOÀN VẸN SHA-256', 'SECURITY & SHA-256 INTEGRITY')),
                        const SizedBox(height: 8),
                        KeyedSubtree(
                          key: _coachIntegrityKey,
                          child: RepaintBoundary(
                            child: _buildIntegrityAuditSection(c),
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      Center(
                        child: Text(
                          AppStrings.t('Ảnh, địa điểm & mốc đo được lưu cục bộ trên thiết bị', 'Photos, places & anchors are stored locally on this device'),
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

  Widget _buildDedicatedSectionHero(
    FulookColors c, {
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.hairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: c.skyDeep.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(icon, color: c.skyDeep, size: 20),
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
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: c.ink2,
                    fontSize: 12,
                    height: 1.38,
                  ),
                ),
              ],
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
                size: 19,
              ),
            ),
          ),
          Expanded(
            child: Text(
              switch (_activeSection) {
                OfflineHubSection.gnss => AppStrings.t('Vệ tinh GNSS & Tọa độ', 'GNSS Satellites & Coordinates'),
                OfflineHubSection.field => AppStrings.t('Mốc 0m & Địa điểm Offline', '0m Anchor & Offline Places'),
                OfflineHubSection.storage => AppStrings.t('Dung lượng & Bản đồ Offline', 'Storage & Offline Maps'),
                OfflineHubSection.integrity => AppStrings.t('Bảo mật & Toàn vẹn SHA-256', 'Security & SHA-256 Integrity'),
                OfflineHubSection.all => AppStrings.t('Trung tâm Offline & Vệ tinh GNSS', 'Offline Hub & GNSS Satellites'),
              },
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
          const SizedBox(width: 44),
        ],
      ),
    );
  }

  Widget _buildSectionTabs(FulookColors c) {
    final items = <(OfflineHubSection, String, IconData)>[
      (OfflineHubSection.all, AppStrings.t('Tất cả', 'All'), Icons.dashboard_outlined),
      (OfflineHubSection.gnss, AppStrings.t('Vệ tinh', 'Satellites'), Icons.satellite_alt_rounded),
      (OfflineHubSection.field, AppStrings.t('Mốc & Điểm', 'Anchors'), Icons.place_outlined),
      (OfflineHubSection.storage, AppStrings.t('Lưu trữ', 'Storage'), Icons.sd_storage_outlined),
      (OfflineHubSection.integrity, 'SHA-256', Icons.verified_user_outlined),
    ];

    Widget buildTab(int i, {double horizontalPad = 6, bool useFitted = false}) {
      final active = _activeSection == items[i].$1;
      final labelRow = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            items[i].$3,
            size: 13.5,
            color: active ? c.onAccent : c.ink2,
          ),
          const SizedBox(width: 4),
          Text(
            items[i].$2,
            maxLines: 1,
            style: TextStyle(
              color: active ? c.onAccent : c.ink2,
              fontSize: 11.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w600,
            ),
          ),
        ],
      );

      return GestureDetector(
        key: ValueKey('hub_tab_${items[i].$1.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          final sec = items[i].$1;
          if (_activeSection == sec) return;
          HapticFeedback.selectionClick();
          setState(() => _activeSection = sec);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.symmetric(
            horizontal: horizontalPad,
            vertical: useFitted ? 0 : 6,
          ),
          alignment: useFitted ? Alignment.center : null,
          decoration: BoxDecoration(
            color: active ? c.skyDeep : c.bgControl,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active ? c.skyDeep : c.hairline,
              width: 1,
            ),
          ),
          child: useFitted
              ? FittedBox(fit: BoxFit.scaleDown, child: labelRow)
              : labelRow,
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: c.bgChrome,
        border: Border(bottom: BorderSide(color: c.hairline, width: 0.8)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 400) {
            return SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: [
                  for (int i = 0; i < items.length; i++)
                    SizedBox(
                      height: 30,
                      child: buildTab(i, horizontalPad: 10),
                    ),
                ],
              ),
            );
          }
          return SizedBox(
            height: 32,
            child: Row(
              children: [
                for (int i = 0; i < items.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(child: buildTab(i, horizontalPad: 6, useFitted: true)),
                ],
              ],
            ),
          );
        },
      ),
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

  Widget _buildGnssSection(FulookColors c) {
    final gnss = _gnss;
    final constellationTotals = <String, int>{};
    final constellationUsed = <String, int>{};
    for (final sat in gnss.satellites) {
      final key = switch (sat.constellation.toLowerCase()) {
        'gps' || 'glonass' || 'galileo' || 'beidou' =>
          sat.constellation.toLowerCase(),
        _ => 'other',
      };
      constellationTotals[key] = (constellationTotals[key] ?? 0) + 1;
      if (sat.usedInFix) {
        constellationUsed[key] = (constellationUsed[key] ?? 0) + 1;
      }
    }
    String legendLabel(String name, String key) {
      final total = constellationTotals[key] ?? 0;
      final used = constellationUsed[key] ?? 0;
      return total > 0 ? '$name ($used/$total)' : '$name (0)';
    }

    final isIos = !kIsWeb && Platform.isIOS;
    final pos = _position;
    final hasPos = _isUsablePosition(pos);
    final hasRawSatellites = gnss.totalCount > 0 && gnss.satellites.isNotEmpty;
    final hasSatFix = gnss.usedCount > 0;
    final hasValidAcc =
        hasPos && pos!.accuracy.isFinite && pos.accuracy > 0;
    final accPart = hasValidAcc ? ' • ±${pos.accuracy.round()}m' : '';
    final fixAge = hasPos ? DateTime.now().difference(pos!.timestamp) : null;
    final isStaleFix = fixAge != null && fixAge.inSeconds > 60;

    final String statusText;
    final Color statusColor;
    if (_gpsStatus == GpsStatus.disabled) {
      statusText = AppStrings.t('GPS đang tắt', 'GPS is off');
      statusColor = c.danger;
    } else if (_gpsStatus == GpsStatus.denied) {
      statusText = AppStrings.t('Chưa cấp quyền', 'Permission needed');
      statusColor = c.danger;
    } else if (isIos) {
      if (hasPos) {
        final strongFix = hasValidAcc && pos.accuracy <= 25;
        statusText = strongFix
            ? AppStrings.t('GPS đã khóa$accPart', 'GPS locked$accPart')
            : AppStrings.t('Đang định vị$accPart', 'Location active$accPart');
        statusColor = strongFix ? c.emerald : c.skyText;
      } else {
        statusText = AppStrings.t('Đang tìm tín hiệu GPS', 'Acquiring GPS fix');
        statusColor = c.skyText;
      }
    } else if (hasSatFix) {
      statusText = AppStrings.t('Khóa ${gnss.usedCount}/${gnss.totalCount} vệ tinh$accPart', 'Locked ${gnss.usedCount}/${gnss.totalCount} satellites$accPart');
      statusColor = c.emerald;
    } else if (hasPos) {
      statusText = AppStrings.t('Chưa khóa vệ tinh$accPart', 'No satellite lock$accPart');
      statusColor = c.skyText;
    } else {
      statusText = hasRawSatellites
          ? AppStrings.t('Đang bắt ${gnss.totalCount} vệ tinh', 'Tracking ${gnss.totalCount} satellites')
          : AppStrings.t('Đang tìm vệ tinh', 'Searching satellites');
      statusColor = c.skyText;
    }

    String? fixSourceText;
    if (hasPos) {
      final isOffline = _isOfflineNow;
      final String source;
      if (isIos) {
        source = AppStrings.t(
          'Nguồn: Apple CoreLocation (GPS / GLONASS / Galileo)',
          'Source: Apple CoreLocation (GPS / GLONASS / Galileo)',
        );
      } else {
        source = hasSatFix
            ? AppStrings.t('Nguồn: GNSS vệ tinh (${gnss.usedCount} vệ tinh dùng định vị)', 'Source: GNSS satellites (${gnss.usedCount} in fix)')
            : isOffline
                ? (hasRawSatellites
                    ? AppStrings.t('Nguồn: Vị trí gần nhất / bộ nhớ đệm — đang bắt ${gnss.totalCount} vệ tinh nhưng chưa khóa vệ tinh', 'Source: Last known / cached — tracking ${gnss.totalCount} satellites without lock')
                    : AppStrings.t('Nguồn: Vị trí gần nhất / bộ nhớ đệm — chưa khóa vệ tinh', 'Source: Last known / cached — no satellite lock'))
                : (hasRawSatellites
                    ? AppStrings.t('Nguồn: Wi-Fi/mạng di động — đang bắt ${gnss.totalCount} vệ tinh nhưng chưa dùng để định vị', 'Source: Wi-Fi/cellular — tracking ${gnss.totalCount} satellites not yet in fix')
                    : AppStrings.t('Nguồn: Wi-Fi/mạng di động hoặc vị trí gần nhất — chưa nhận dữ liệu vệ tinh', 'Source: Wi-Fi/cellular or last known — no satellite data yet'));
      }
      fixSourceText = isStaleFix
          ? AppStrings.t('$source • cập nhật ${_formatAge(fixAge)}', '$source • updated ${_formatAge(fixAge)}')
          : source;
    }

    final coordPreview = hasPos
        ? LocationService.formatCoordinatesWithFormat(
            pos!,
            _settingsController.settings.coordinateFormat,
          )
        : null;
    final accText = hasValidAcc ? '±${pos.accuracy.round()}m' : '--';

    final AltitudeReading altReading =
        (!hasPos || identical(pos, _locationService.currentPosition))
            ? _locationService.currentAltitudeReading
            : LocationService.evaluateAltitude(pos);
    final altValid = altReading.isValid &&
        altReading.meters != null &&
        altReading.meters!.isFinite;
    final String altLabel;
    if (altValid && altReading.datum == AltitudeDatum.msl) {
      altLabel = AppStrings.t('Cao độ MSL', 'MSL Altitude');
    } else if (altValid && altReading.datum == AltitudeDatum.wgs84) {
      altLabel = AppStrings.t('Cao độ WGS-84', 'WGS-84 Altitude');
    } else {
      altLabel = AppStrings.t('Cao độ', 'Altitude');
    }
    final altText = altValid ? '${altReading.meters!.round()}m' : '--';
    final String altHint = altValid
        ? (altReading.datum == AltitudeDatum.wgs84
            ? AppStrings.t('Cao độ WGS-84 (ellipsoid, chưa quy đổi về mực nước biển)${altReading.accuracyMeters != null && altReading.accuracyMeters! > 0 ? ' • ±${altReading.accuracyMeters!.round()}m' : ''}', 'WGS-84 altitude (ellipsoid, not converted to sea level)${altReading.accuracyMeters != null && altReading.accuracyMeters! > 0 ? ' • ±${altReading.accuracyMeters!.round()}m' : ''}')
            : (altReading.accuracyMeters != null &&
                    altReading.accuracyMeters! > 0)
                ? AppStrings.t('Sai số cao độ ±${altReading.accuracyMeters!.round()}m', 'Altitude accuracy ±${altReading.accuracyMeters!.round()}m')
                : '')
        : (hasPos
            ? (altReading.unavailableReason ??
                AppStrings.t('Chưa có cao độ GPS đạt chuẩn (cần khóa vệ tinh ngoài trời)', 'No valid GPS altitude yet (outdoor satellite lock needed)'))
            : '');

    final double? avgCn0 = gnss.avgCn0DbHz ?? gnss.computedAvgCn0DbHz;
    final snrText = (avgCn0 != null && avgCn0.isFinite && avgCn0 > 0)
        ? '${avgCn0.toStringAsFixed(1)} dB-Hz'
        : '--';

    final String noSatHint;
    if (_gpsStatus == GpsStatus.disabled) {
      noSatHint = AppStrings.t('Bật Dịch vụ vị trí (GPS) để thu tín hiệu vệ tinh.', 'Enable Location Services (GPS) to receive satellite signals.');
    } else if (_gpsStatus == GpsStatus.denied) {
      noSatHint = AppStrings.t('Cấp quyền Vị trí chính xác để hiển thị vệ tinh thực.', 'Grant precise Location permission to display live satellites.');
    } else {
      noSatHint = gnss.unavailableReason ??
          AppStrings.t('Chưa nhận dữ liệu vệ tinh thô từ chip GNSS. Ra nơi thoáng (ngoài trời) rồi bấm "Làm mới định vị".', 'No raw satellite data from GNSS chip yet. Move outdoors and tap "Refresh location".');
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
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
                Hero(
                  tag: FulookHeroTags.settingsToHubCard,
                  child: Material(
                    type: MaterialType.transparency,
                    child: Text(
                      isIos
                          ? AppStrings.t('Định vị GPS & CoreLocation', 'GPS & CoreLocation Status')
                          : AppStrings.t('Bầu trời vệ tinh GNSS', 'GNSS Satellite Skyplot'),
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                Text(
                  statusText,
                  key: const ValueKey('hub_gnss_status_text'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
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
          if (fixSourceText != null) ...[
            const SizedBox(height: 3),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                fixSourceText,
                key: const ValueKey('hub_fix_source_text'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: (hasSatFix || (isIos && hasPos)) ? c.ink2 : c.muted,
                  fontSize: 11,
                  height: 1.3,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _telemetryTile(c, label: AppStrings.t('Sai số', 'Accuracy'), value: accText),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _telemetryTile(c, label: altLabel, value: altText),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: isIos
                    ? _telemetryTile(
                        c,
                        label: AppStrings.t('Chất lượng', 'Fix Quality'),
                        value: !hasValidAcc
                            ? '--'
                            : pos.accuracy <= 10
                                ? AppStrings.t('Rất cao', 'High')
                                : pos.accuracy <= 25
                                    ? AppStrings.t('Tốt', 'Good')
                                    : AppStrings.t('Trung bình', 'Fair'),
                      )
                    : _telemetryTile(c, label: AppStrings.t('Tín hiệu TB', 'Avg Signal'), value: snrText),
              ),
            ],
          ),
          if (altHint.isNotEmpty) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                altHint,
                key: const ValueKey('hub_altitude_hint'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.muted, fontSize: 11, height: 1.3),
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (isIos)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                color: c.bgControl,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: c.skyTint,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      Icons.gps_fixed_rounded,
                      size: 20,
                      color: c.skyDeep,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppStrings.t(
                            'Định vị đa hệ thống Apple CoreLocation',
                            'Apple CoreLocation Multi-Constellation GPS',
                          ),
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          AppStrings.t(
                            'iPhone tự động kết hợp GPS, GLONASS và Galileo qua CoreLocation. Hệ điều hành iOS không mở danh sách từng vệ tinh thô cho ứng dụng bên thứ ba — tọa độ, độ chính xác, cao độ và la bàn vẫn hoạt động đầy đủ.',
                            'iPhone automatically fuses GPS, GLONASS, and Galileo via CoreLocation. iOS does not expose raw individual satellite lists to third-party apps — coordinates, accuracy, altitude, and compass remain fully active.',
                          ),
                          style: TextStyle(
                            color: c.ink2,
                            fontSize: 11.5,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            )
          else
          ListenableBuilder(
            listenable: ProService.instance,
            builder: (context, _) {
              final isPro = ProService.instance.isPro;
              if (!isPro) {
                return Material(
                  color: c.bgControl,
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const ValueKey('hub_gnss_skyplot_pro_lock'),
                    onTap: () => ProService.showPaywall(
                      context,
                      featureTitle: AppStrings.t(
                        'Bầu trời vệ tinh GNSS Skyplot trực tiếp',
                        'Live GNSS Satellite Skyplot',
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 16,
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: c.skyTint,
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: Icon(
                              Icons.satellite_alt_rounded,
                              size: 22,
                              color: c.skyDeep,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                AppStrings.t(
                                  'Bầu trời vệ tinh GNSS Skyplot',
                                  'Live GNSS Satellite Skyplot',
                                ),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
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
                          ),
                          const SizedBox(height: 4),
                          Text(
                            AppStrings.t(
                              'Xem radar vệ tinh trực tiếp GPS, GLONASS, Galileo, BeiDou và cường độ tín hiệu SNR.',
                              'Inspect live GPS, GLONASS, Galileo, BeiDou skyplot radar & SNR signal strength.',
                            ),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: c.ink2,
                              fontSize: 11.5,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: c.skyDeep,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Text(
                              AppStrings.t(
                                'Mở khóa với Fulook Pro',
                                'Unlock with Fulook Pro',
                              ),
                              style: TextStyle(
                                color: c.onAccent,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }
              return Column(
                children: [
                  Center(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final skySize = math.min(
                          188.0,
                          math.max(120.0, constraints.maxWidth),
                        );
                        return RepaintBoundary(
                          child: SizedBox(
                            width: skySize,
                            height: skySize,
                            child: CustomPaint(
                              size: Size(skySize, skySize),
                              painter: _GnssSkyplotPainter(
                                satellites: gnss.satellites,
                                colors: c,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  if (!hasRawSatellites) ...[
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        noSatHint,
                        key: const ValueKey('hub_no_satellite_hint'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 11.5,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 14,
                    runSpacing: 6,
                    children: [
                      _legendChip(
                        c,
                        const Color(0xFF0EA5E9),
                        legendLabel('GPS', 'gps'),
                      ),
                      _legendChip(
                        c,
                        const Color(0xFF10B981),
                        legendLabel('GLONASS', 'glonass'),
                      ),
                      _legendChip(
                        c,
                        const Color(0xFFF59E0B),
                        legendLabel('Galileo', 'galileo'),
                      ),
                      _legendChip(
                        c,
                        const Color(0xFF8B5CF6),
                        legendLabel('BeiDou', 'beidou'),
                      ),
                      if ((constellationTotals['other'] ?? 0) > 0)
                        _legendChip(
                          c,
                          const Color(0xFF64748B),
                          legendLabel(AppStrings.t('Khác', 'Other'), 'other'),
                        ),
                    ],
                  ),
                  if (hasRawSatellites) ...[
                    const SizedBox(height: 6),
                    Text(
                      AppStrings.t(
                        'Chấm đặc = vệ tinh dùng định vị • vòng rỗng = chỉ đang theo dõi',
                        'Solid dot = satellite in fix • hollow ring = tracking only',
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.muted, fontSize: 10.5),
                    ),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              onPressed: _isRefreshingLocation ? null : _refreshLocation,
              style: TextButton.styleFrom(
                foregroundColor: c.skyText,
                backgroundColor: c.bgControl,
                padding: const EdgeInsets.symmetric(vertical: 11),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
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
                    ? AppStrings.t('Đang làm mới định vị...', 'Refreshing location...')
                    : AppStrings.t('Làm mới định vị', 'Refresh location'),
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

  Widget _telemetryTile(
    FulookColors c, {
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: c.bgControl,
        borderRadius: BorderRadius.circular(10),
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

  Future<void> _setDistanceAnchorHere() async {
    HapticFeedback.selectionClick();
    final reason = _untrustedFixReason(_position);
    if (reason != null) {
      _showHubSnack(reason);
      return;
    }
    final ok = await _locationService.setDistanceAnchor(
      latitude: _position!.latitude,
      longitude: _position!.longitude,
    );
    if (ok && _settingsController.settings.activeSavedPlaceId != null) {
      await _settingsController.updateSettings(clearActiveSavedPlaceId: true);
    }
    if (!mounted) return;
    setState(() {});
    _showHubSnack(
      ok
          ? AppStrings.t('Đã đặt mốc 0m tại vị trí hiện tại (±${_position!.accuracy.round()}m)', '0m anchor set at current location (±${_position!.accuracy.round()}m)')
          : AppStrings.t('Chưa có tọa độ GPS để đặt mốc 0m', 'No GPS coordinates to set 0m anchor'),
    );
  }

  Future<void> _clearDistanceAnchor() async {
    HapticFeedback.selectionClick();
    await _locationService.clearDistanceAnchor();
    if (_settingsController.settings.activeSavedPlaceId != null) {
      await _settingsController.updateSettings(clearActiveSavedPlaceId: true);
    }
    if (!mounted) return;
    setState(() {});
    _showHubSnack(AppStrings.t('Đã xóa mốc đo khoảng cách', 'Distance anchor cleared'));
  }

  Widget _buildDistanceAnchorSection(FulookColors c) {
    final hasAnchor = _locationService.hasDistanceAnchor;
    final distInfo = _locationService.distanceFromAnchor(_position);
    final anchorLabel = _locationService.anchorLabel?.trim() ?? '';
    final fmt = _settingsController.settings.coordinateFormat;
    final anchorCoords = hasAnchor
        ? LocationService.formatCoordinatesFromLatLngWithFormat(
            _locationService.anchorLatitude!,
            _locationService.anchorLongitude!,
            fmt,
          )
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (distInfo != null) ...[
            Text(
              distInfo.formatted,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.skyText,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (anchorLabel.isNotEmpty || anchorCoords != null) ...[
              const SizedBox(height: 3),
              Text(
                anchorLabel.isNotEmpty
                    ? AppStrings.t('Mốc: $anchorLabel${anchorCoords != null ? ' ($anchorCoords)' : ''}', 'Anchor: $anchorLabel${anchorCoords != null ? ' ($anchorCoords)' : ''}')
                    : AppStrings.t('Mốc: $anchorCoords', 'Anchor: $anchorCoords'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.ink2, fontSize: 12),
              ),
            ],
            if (_position != null &&
                _position!.accuracy.isFinite &&
                _position!.accuracy > 0) ...[
              const SizedBox(height: 3),
              Text(
                AppStrings.t('Sai số GPS hiện tại ±${_position!.accuracy.round()}m (khoảng cách mang tính tham khảo)', 'Current GPS accuracy ±${_position!.accuracy.round()}m (distance is approximate)'),
                key: const ValueKey('hub_distance_uncertainty'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.muted, fontSize: 11, height: 1.3),
              ),
            ],
          ] else if (hasAnchor) ...[
            Text(
              AppStrings.t('Đã đặt mốc 0m - đang chờ tín hiệu GPS hiện tại', '0m anchor set - waiting for current GPS signal'),
              style: TextStyle(
                color: c.ink,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (anchorLabel.isNotEmpty || anchorCoords != null) ...[
              const SizedBox(height: 3),
              Text(
                anchorLabel.isNotEmpty
                    ? AppStrings.t('Mốc: $anchorLabel${anchorCoords != null ? ' ($anchorCoords)' : ''}', 'Anchor: $anchorLabel${anchorCoords != null ? ' ($anchorCoords)' : ''}')
                    : AppStrings.t('Mốc: $anchorCoords', 'Anchor: $anchorCoords'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.ink2, fontSize: 12),
              ),
            ],
            if (_position != null &&
                _position!.accuracy.isFinite &&
                _position!.accuracy > 0) ...[
              const SizedBox(height: 3),
              Text(
                AppStrings.t('Sai số GPS hiện tại ±${_position!.accuracy.round()}m (khoảng cách mang tính tham khảo)', 'Current GPS accuracy ±${_position!.accuracy.round()}m (distance is approximate)'),
                key: const ValueKey('hub_distance_uncertainty'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.muted, fontSize: 11, height: 1.3),
              ),
            ],
          ] else
            Text(
              AppStrings.t('Đặt mốc 0m tại vị trí đứng để đo khoảng cách thực tế', 'Set a 0m anchor at your current spot to measure distance'),
              style: TextStyle(color: c.ink2, fontSize: 12.5, height: 1.35),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _setDistanceAnchorHere,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 42),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: c.skyTint,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.my_location_rounded,
                          size: 15,
                          color: c.skyText,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          AppStrings.t('Đặt mốc 0m', 'Set 0m anchor'),
                          maxLines: 1,
                          style: TextStyle(
                            color: c.skyText,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: hasAnchor ? _clearDistanceAnchor : null,
                child: Opacity(
                  opacity: hasAnchor ? 1.0 : 0.45,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 42),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: c.bgControl,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.clear_rounded,
                            size: 15,
                            color: hasAnchor ? c.danger : c.muted,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            AppStrings.t('Xóa mốc', 'Clear anchor'),
                            maxLines: 1,
                            style: TextStyle(
                              color: hasAnchor ? c.danger : c.muted,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showAddSavedPlaceDialog() async {
    HapticFeedback.selectionClick();
    final reason = _untrustedFixReason(_position);
    if (reason != null) {
      _showHubSnack(reason);
      return;
    }
    final pos = _position!;
    final currentAddr = (_locationService.currentAddress ?? '').trim();
    final coordPreview = LocationService.formatCoordinatesFromLatLngWithFormat(
      pos.latitude,
      pos.longitude,
      _settingsController.settings.coordinateFormat,
    );
    final defaultName = currentAddr.isNotEmpty
        ? currentAddr.split(',').first.trim()
        : '';

    final result = await showDialog<({String name, String address})>(
      context: context,
      builder: (_) => _AddSavedPlaceDialog(
        initialName: defaultName,
        initialAddress: currentAddr,
        coordPreview: coordPreview,
        isOffline: _isOfflineNow,
      ),
    );

    if (result == null || !mounted) return;
    final nameText = result.name.trim();
    final addrText = result.address.trim().isNotEmpty
        ? result.address.trim()
        : currentAddr;
    if (nameText.isEmpty) {
      _showHubSnack(AppStrings.t('Vui lòng nhập tên gợi nhớ cho địa điểm', 'Please enter a label for this place'));
      return;
    }

    final created = await _locationService.savePlace(
      name: nameText,
      address: addrText,
      latitude: pos.latitude,
      longitude: pos.longitude,
    );
    if (!mounted) return;

    _showHubSnack(
      created != null
          ? AppStrings.t('Đã lưu vị trí: ${created.name}', 'Saved place: ${created.name}')
          : AppStrings.t('Không thể lưu vị trí từ tọa độ hiện tại', 'Unable to save place from current coordinates'),
    );
  }

  Widget _buildSavedPlacesHeader(FulookColors c) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Text(
              AppStrings.t('ĐỊA ĐIỂM ĐÃ LƯU', 'SAVED PLACES'),
              style: TextStyle(
                color: c.muted,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.7,
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _showAddSavedPlaceDialog,
              child: Container(
                constraints: const BoxConstraints(minHeight: 40),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: c.skyTint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    AppStrings.t('+ Lưu vị trí hiện tại', '+ Save current location'),
                    maxLines: 1,
                    style: TextStyle(
                      color: c.skyText,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSavedPlacesSection(FulookColors c) {
    if (_savedPlaces.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Text(
          AppStrings.t('Chưa có địa điểm nào được lưu trên thiết bị.', 'No saved places on this device yet.'),
          style: TextStyle(color: c.ink2, fontSize: 12.5),
        ),
      );
    }

    final fmt = _settingsController.settings.coordinateFormat;
    return Column(
      children: [
        for (int i = 0; i < _savedPlaces.length; i++) ...[
          if (i > 0) _insetDivider(c),
          _buildSavedPlaceRow(c, _savedPlaces[i], fmt),
        ],
      ],
    );
  }

  Future<void> _confirmDeleteSavedPlace(
    FulookColors c,
    SavedPlace place,
  ) async {
    HapticFeedback.selectionClick();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: c.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          AppStrings.t('Xóa địa điểm "${place.name}"?', 'Delete place "${place.name}"?'),
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          AppStrings.t('Địa điểm sẽ bị xóa khỏi danh sách đã lưu trên thiết bị.', 'This place will be removed from saved places on this device.'),
          style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(AppStrings.t('Hủy', 'Cancel'), style: TextStyle(color: c.ink2)),
          ),
          TextButton(
            key: ValueKey('hub_confirm_delete_place_${place.id}'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: c.danger),
            child: Text(
              AppStrings.t('Xóa', 'Delete'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final wasActive =
        _settingsController.settings.activeSavedPlaceId == place.id;
    await _locationService.deleteSavedPlace(place.id);
    if (wasActive) {
      await _settingsController.updateSettings(clearActiveSavedPlaceId: true);
      await _locationService.clearDistanceAnchor();
    }
    if (!mounted) return;
    _showHubSnack(
      AppStrings.t('Đã xóa địa điểm: ${place.name}', 'Deleted place: ${place.name}'),
      action: SnackBarAction(
        label: AppStrings.t('Hoàn tác', 'Undo'),
        onPressed: () async {
          final restored = await _locationService.savePlace(
            name: place.name,
            address: place.address,
            latitude: place.latitude,
            longitude: place.longitude,
          );
          if (restored != null && wasActive) {
            await _locationService.setDistanceAnchor(
              label: restored.name,
              latitude: restored.latitude,
              longitude: restored.longitude,
            );
            await _settingsController.updateSettings(
              showAnchorDistance: true,
              activeSavedPlaceId: restored.id,
            );
          }
        },
      ),
    );
  }

  Widget _buildSavedPlaceRow(
    FulookColors c,
    SavedPlace place,
    CoordinateFormat fmt,
  ) {
    final coordStr = LocationService.formatCoordinatesFromLatLngWithFormat(
      place.latitude,
      place.longitude,
      fmt,
    );
    final isActive = _settingsController.settings.activeSavedPlaceId == place.id;
    return Material(
      color: isActive ? c.skyTint : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: () async {
          HapticFeedback.selectionClick();
          if (isActive) {
            await _settingsController.updateSettings(
              clearActiveSavedPlaceId: true,
            );
            await _locationService.clearDistanceAnchor();
            if (!mounted) return;
            FulookFeedback.showInfo(
              context,
              AppStrings.t('Đã bỏ chọn mốc vị trí tham chiếu', 'Cleared reference place anchor'),
              duration: const Duration(seconds: 2),
            );
            return;
          }
          await _locationService.setDistanceAnchor(
            label: place.name,
            latitude: place.latitude,
            longitude: place.longitude,
          );
          await _settingsController.updateSettings(
            showAnchorDistance: true,
            activeSavedPlaceId: place.id,
          );
          if (!mounted) return;
          FulookFeedback.showSuccess(
            context,
            AppStrings.t('Đã đặt mốc tham chiếu GPS: ${place.name} (Địa chỉ tem vẫn lấy tự động theo GPS)', 'Reference GPS anchor set: ${place.name} (stamp address still uses live GPS)'),
            duration: const Duration(seconds: 2),
          );
        },
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          child: Row(
            children: [
              Icon(Icons.place_outlined, color: c.skyText, size: 19),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      place.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (place.address.trim().isNotEmpty) ...[
                      const SizedBox(height: 1.5),
                      Text(
                        place.address,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c.ink2, fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 2),
                    Text(
                      coordStr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.muted,
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: ValueKey('hub_copy_place_${place.id}'),
                onPressed: () async {
                  HapticFeedback.selectionClick();
                  await Clipboard.setData(ClipboardData(text: coordStr));
                  if (!mounted) return;
                  _showHubSnack(AppStrings.t('Đã sao chép tọa độ: $coordStr', 'Copied coordinates: $coordStr'));
                },
                tooltip: AppStrings.t('Sao chép tọa độ', 'Copy coordinates'),
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.copy_rounded,
                  color: c.skyText,
                  size: 18,
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: ValueKey('hub_delete_place_${place.id}'),
                onPressed: () => _confirmDeleteSavedPlace(c, place),
                tooltip: AppStrings.t('Xóa địa điểm', 'Delete place'),
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: c.muted,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLocalStorageSection(FulookColors c) {
    final stats = _storageStats;
    final hasStats = stats != null;
    final totalBytes = stats?.totalBytes ?? 0;
    final photos = stats?.photoCount ?? 0;
    final videos = stats?.videoCount ?? 0;

    final String sizeText;
    final String countText;
    if (_loadingStorage && !hasStats) {
      sizeText = '--';
      countText = AppStrings.t('Đang quét tệp thực tế...', 'Scanning local files...');
    } else if (_storageLoadFailed && !hasStats) {
      sizeText = '--';
      countText = AppStrings.t('Không đọc được thư mục lưu trữ cục bộ', 'Unable to read local storage folder');
    } else {
      sizeText = _formatStorageSize(totalBytes);
      countText = AppStrings.t('$photos ảnh • $videos video trong thư mục Fulook', '$photos photos • $videos videos in Fulook folder');
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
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
                      AppStrings.t('Dung lượng tệp Fulook', 'Fulook File Storage'),
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      countText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _storageLoadFailed && !hasStats ? c.danger : c.ink2,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                sizeText,
                key: const ValueKey('hub_storage_size_text'),
                style: TextStyle(
                  color: c.skyText,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: const ValueKey('hub_refresh_storage_btn'),
                onPressed: _loadingStorage
                    ? null
                    : () => unawaited(_loadStorageStats(userInitiated: true)),
                tooltip: AppStrings.t('Quét lại dung lượng', 'Rescan storage'),
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                padding: EdgeInsets.zero,
                icon: _loadingStorage
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.skyText,
                        ),
                      )
                    : Icon(
                        Icons.refresh_rounded,
                        color: c.skyText,
                        size: 18,
                      ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            AppStrings.t('Đo trực tiếp từ tệp ảnh, video & metadata .meta.json đang lưu trên máy', 'Measured directly from saved photos, videos & .meta.json metadata'),
            style: TextStyle(color: c.muted, fontSize: 11, height: 1.3),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppStrings.t('Cache bản đồ Offline', 'Offline Map Cache'),
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      AppStrings.t('Tự giới hạn tối đa 50 MB trên thiết bị', 'Auto-capped at 50 MB on device'),
                      style: TextStyle(color: c.ink2, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _formatStorageSize(_mapTileCacheBytes),
                key: const ValueKey('hub_map_cache_size_text'),
                style: TextStyle(
                  color: c.ink2,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                key: const ValueKey('hub_clear_map_cache_btn'),
                behavior: HitTestBehavior.opaque,
                onTap: (_clearingMapCache ||
                        _isPrecachingTiles ||
                        _mapTileCacheBytes <= 0)
                    ? null
                    : () async {
                        HapticFeedback.selectionClick();
                        setState(() => _clearingMapCache = true);
                        await MapTileCacheService.instance.clearCache();
                        if (!mounted) return;
                        setState(() {
                          _mapTileCacheBytes = 0;
                          _clearingMapCache = false;
                        });
                        _showHubSnack(AppStrings.t('Đã xóa cache bản đồ Offline', 'Offline map cache cleared'));
                      },
                child: Opacity(
                  opacity: _mapTileCacheBytes > 0 ? 1.0 : 0.45,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 40),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: c.bgControl,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _clearingMapCache ? AppStrings.t('Đang xóa...', 'Clearing...') : AppStrings.t('Xóa cache', 'Clear cache'),
                      style: TextStyle(
                        color: _mapTileCacheBytes > 0 ? c.danger : c.muted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              key: const ValueKey('offline_hub_precache_tiles_btn'),
              onPressed: _isPrecachingTiles ? null : _precacheAreaTiles,
              style: TextButton.styleFrom(
                foregroundColor: c.skyText,
                backgroundColor: c.skyTint,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: _isPrecachingTiles
                  ? SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.skyText,
                      ),
                    )
                  : Icon(
                      Icons.download_for_offline_outlined,
                      size: 17,
                      color: c.skyText,
                    ),
              label: Text(
                _isPrecachingTiles
                    ? AppStrings.t('Đang tải bản đồ ($_precacheDone/$_precacheTotal)...', 'Downloading map ($_precacheDone/$_precacheTotal)...')
                    : AppStrings.t('Tải sẵn bản đồ khu vực', 'Pre-download area map'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.skyText,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _precacheAreaTiles() async {
    if (_isPrecachingTiles) return;
    HapticFeedback.selectionClick();

    final centers = <({double lat, double lng})>[];
    if (_isUsablePosition(_position)) {
      centers.add((lat: _position!.latitude, lng: _position!.longitude));
    }
    final activeId = _settingsController.settings.activeSavedPlaceId;
    if (activeId != null) {
      for (final p in _savedPlaces) {
        if (p.id == activeId) {
          centers.add((lat: p.latitude, lng: p.longitude));
          break;
        }
      }
    }
    if (centers.isEmpty && _savedPlaces.isNotEmpty) {
      for (final p in _savedPlaces.take(3)) {
        centers.add((lat: p.latitude, lng: p.longitude));
      }
    }
    if (centers.isEmpty) {
      _showHubSnack(
        AppStrings.t('Chưa có tọa độ GPS hoặc địa điểm đã lưu để tải sẵn bản đồ.', 'No GPS coordinates or saved place available to pre-download map.'),
      );
      return;
    }

    final tileCache = MapTileCacheService.instance;
    tileCache.resetOfflineCooldown();
    final online = await tileCache.isOnline();
    if (!mounted) return;
    if (!online) {
      if (!_isNetworkOffline) {
        setState(() => _isNetworkOffline = true);
      }
      _showHubSnack(
        AppStrings.t('Không có kết nối mạng — hãy kết nối Wi-Fi/4G để tải sẵn bản đồ khu vực.', 'No network connection — connect to Wi-Fi/cellular to pre-download map.'),
      );
      return;
    }
    if (_isNetworkOffline) {
      setState(() => _isNetworkOffline = false);
    }

    final tileSet = <MapTileCoord>{};
    for (final center in centers) {
      for (final zoom in const [14, 15, 16]) {
        final cTile = MapTileCacheService.latLngToTile(
          center.lat,
          center.lng,
          zoom,
        );
        final n = 1 << zoom;
        for (int dy = -1; dy <= 1; dy++) {
          final ty = (cTile.y + dy).clamp(0, n - 1);
          for (int dx = -1; dx <= 1; dx++) {
            final tx = (((cTile.x + dx) % n) + n) % n;
            tileSet.add(MapTileCoord(zoom, tx, ty));
          }
        }
      }
    }

    final tiles = tileSet.toList(growable: false);
    setState(() {
      _isPrecachingTiles = true;
      _precacheDone = 0;
      _precacheTotal = tiles.length;
    });

    int succeeded = 0;
    int processed = 0;
    bool abortedOffline = false;
    const int batchSize = 3;

    try {
      for (int i = 0; i < tiles.length; i += batchSize) {
        if (!mounted) break;
        if (tileCache.isInOfflineCooldown) {
          abortedOffline = true;
          break;
        }
        final end = math.min(i + batchSize, tiles.length);
        final batch = tiles.sublist(i, end);
        final results = await Future.wait(
          batch.map((t) => tileCache.getTileBytes(t.z, t.x, t.y)),
        );
        for (final bytes in results) {
          if (bytes != null && bytes.isNotEmpty) {
            succeeded++;
          }
        }
        processed += batch.length;
        if (mounted) {
          setState(() => _precacheDone = processed);
        }
        if (tileCache.isInOfflineCooldown) {
          abortedOffline = true;
          break;
        }
      }

      final updatedBytes = await tileCache.getDiskCacheBytes();
      if (!mounted) return;
      setState(() {
        _mapTileCacheBytes = updatedBytes;
        _isPrecachingTiles = false;
        if (abortedOffline) {
          _isNetworkOffline = true;
        }
      });

      if (abortedOffline) {
        _showHubSnack(
          AppStrings.t('Mất kết nối mạng — đã tải được $succeeded/${tiles.length} ô bản đồ.', 'Network lost — downloaded $succeeded/${tiles.length} map tiles.'),
        );
      } else if (succeeded > 0) {
        _showHubSnack(
          AppStrings.t('Đã tải sẵn $succeeded/${tiles.length} ô bản đồ khu vực (zoom 14–16).', 'Pre-downloaded $succeeded/${tiles.length} area map tiles (zoom 14–16).'),
        );
      } else {
        _showHubSnack(
          AppStrings.t('Không tải được ô bản đồ mới — vui lòng kiểm tra kết nối mạng.', 'Could not download new map tiles — please check network connection.'),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isPrecachingTiles = false);
        _showHubSnack(AppStrings.t('Không thể tải sẵn bản đồ khu vực lúc này.', 'Unable to pre-download area map right now.'));
      }
    }
  }

  void _openIntegrityVerifyScreen() {
    HapticFeedback.selectionClick();
    Navigator.of(context).push<void>(
      FulookTransitions.slideFadeRoute<void>(
        page: const IntegrityVerifyScreen(),
      ),
    );
  }

  Future<void> _runHubIntegrityAudit() async {
    if (_isAuditingIntegrity || _isSealingIntegrity || !mounted) return;
    HapticFeedback.selectionClick();
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t(
        'Kiểm định toàn vẹn SHA-256 hàng loạt',
        'Batch SHA-256 Integrity Audit',
      ),
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _isAuditingIntegrity = true);
    try {
      final summary = await StorageService.instance.verifyAllMediaIntegrity();
      if (!mounted) return;
      setState(() {
        _integritySummary = summary;
        _isAuditingIntegrity = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _isAuditingIntegrity = false);
        FulookFeedback.showError(
          context,
          e,
          fallback: AppStrings.t('Không kiểm tra được toàn vẹn tệp lúc này.', 'Unable to audit file integrity right now.'),
        );
      }
    }
  }

  Future<void> _sealUnsealedFromHub() async {
    final summary = _integritySummary;
    if (summary == null || _isSealingIntegrity || _isAuditingIntegrity) return;
    if (!await ProService.requirePro(
      context,
      featureTitle: AppStrings.t(
        'Niêm phong SHA-256 hàng loạt',
        'Batch SHA-256 sealing',
      ),
    )) {
      return;
    }
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    setState(() => _isSealingIntegrity = true);
    try {
      for (final item in summary.items) {
        if (!mounted) break;
        if (item.report.status == IntegrityStatus.unsealed) {
          try {
            await StorageService.instance.sealExistingMedia(item.file);
          } catch (_) {}
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isSealingIntegrity = false);
        await _runHubIntegrityAudit();
      }
    }
  }

  Widget _buildIntegrityAuditSection(FulookColors c) {
    final summary = _integritySummary;
    Widget statPill(String text, Color fg, Color bg) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          text,
          style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w700),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            summary == null
                ? AppStrings.t('Kiểm tra dấu vân tay SHA-256 và niêm phong metadata của toàn bộ ảnh/video', 'Verify SHA-256 fingerprints and metadata seals for all photos & videos')
                : AppStrings.t('Đã quét ${summary.totalChecked} tệp trên thiết bị', 'Scanned ${summary.totalChecked} files on device'),
            style: TextStyle(color: c.ink2, fontSize: 12, height: 1.35),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ListenableBuilder(
                listenable: ProService.instance,
                builder: (context, _) {
                  final showPro = !ProService.instance.isPro;
                  return GestureDetector(
                    key: const ValueKey('hub_integrity_audit_btn'),
                    behavior: HitTestBehavior.opaque,
                    onTap: (_isAuditingIntegrity || _isSealingIntegrity)
                        ? null
                        : _runHubIntegrityAudit,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 42),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: c.skyTint,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_isAuditingIntegrity)
                            SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: c.skyText,
                              ),
                            )
                          else
                            Icon(
                              Icons.verified_user_outlined,
                              size: 15,
                              color: c.skyText,
                            ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _isAuditingIntegrity
                                  ? AppStrings.t(
                                      'Đang quét SHA-256...',
                                      'Scanning SHA-256...',
                                    )
                                  : AppStrings.t(
                                      'Kiểm tra toàn vẹn thư viện',
                                      'Audit Library Integrity',
                                    ),
                              softWrap: true,
                              style: TextStyle(
                                color: c.skyText,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (showPro) ...[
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
                    ),
                  );
                },
              ),
              GestureDetector(
                key: const ValueKey('hub_open_integrity_screen_btn'),
                behavior: HitTestBehavior.opaque,
                onTap: _openIntegrityVerifyScreen,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 42),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: c.bgCard,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: c.hairline),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.manage_search_rounded,
                        size: 16,
                        color: c.skyText,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          AppStrings.t(
                            'Kiểm tra tệp riêng lẻ',
                            'Verify Single File',
                          ),
                          softWrap: true,
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (summary != null && summary.unsealedCount > 0)
                GestureDetector(
                  key: const ValueKey('hub_seal_unsealed_btn'),
                  behavior: HitTestBehavior.opaque,
                  onTap: (_isSealingIntegrity || _isAuditingIntegrity)
                      ? null
                      : _sealUnsealedFromHub,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 42),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: c.skyDeep,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _isSealingIntegrity
                          ? AppStrings.t('Đang niêm phong...', 'Sealing...')
                          : AppStrings.t('Niêm phong ${summary.unsealedCount} tệp', 'Seal ${summary.unsealedCount} files'),
                      style: TextStyle(
                        color: c.onAccent,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (summary != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                statPill(
                  AppStrings.t('Toàn vẹn: ${summary.verifiedCount}', 'Verified: ${summary.verifiedCount}'),
                  c.emerald,
                  c.emeraldTint,
                ),
                statPill(
                  AppStrings.t('Sửa đổi: ${summary.tamperedCount}', 'Tampered: ${summary.tamperedCount}'),
                  summary.tamperedCount > 0 ? c.danger : c.ink2,
                  summary.tamperedCount > 0 ? c.dangerTint : c.bgControl,
                ),
                if (summary.missingCount > 0)
                  statPill(
                    AppStrings.t('Thiếu tệp: ${summary.missingCount}', 'Missing: ${summary.missingCount}'),
                    c.danger,
                    c.dangerTint,
                  ),
                statPill(
                  AppStrings.t('Chưa niêm phong: ${summary.unsealedCount}', 'Unsealed: ${summary.unsealedCount}'),
                  c.ink2,
                  c.bgControl,
                ),
              ],
            ),
            if (summary.tamperedCount > 0 ||
                summary.missingCount > 0 ||
                summary.unsealedCount > 0) ...[
              const SizedBox(height: 8),
              Builder(
                builder: (context) {
                  final flagged = summary.items
                      .where((it) => it.report.status != IntegrityStatus.verified)
                      .toList();
                  if (flagged.isEmpty) return const SizedBox.shrink();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        key: const ValueKey('hub_integrity_flagged_toggle'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _integrityDetailsExpanded =
                                !_integrityDetailsExpanded;
                          });
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 40),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: summary.tamperedCount > 0
                                ? c.dangerTint
                                : c.bgControl,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: summary.tamperedCount > 0
                                  ? c.danger.withValues(alpha: 0.35)
                                  : c.hairline,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                summary.tamperedCount > 0
                                    ? Icons.warning_amber_rounded
                                    : Icons.info_outline_rounded,
                                size: 16,
                                color: summary.tamperedCount > 0
                                    ? c.danger
                                    : c.ink2,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  AppStrings.t('Danh sách ${flagged.length} tệp cần chú ý', '${flagged.length} files needing attention'),
                                  style: TextStyle(
                                    color: summary.tamperedCount > 0
                                        ? c.danger
                                        : c.ink,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Icon(
                                _integrityDetailsExpanded
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                size: 18,
                                color: summary.tamperedCount > 0
                                    ? c.danger
                                    : c.ink2,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_integrityDetailsExpanded) ...[
                        const SizedBox(height: 6),
                        Container(
                          key: const ValueKey('hub_integrity_flagged_list'),
                          decoration: BoxDecoration(
                            color: c.bgControl,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: c.hairline, width: 0.8),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          child: Column(
                            children: [
                              for (int i = 0; i < flagged.length; i++) ...[
                                if (i > 0)
                                  Divider(
                                    height: 10,
                                    thickness: 0.7,
                                    color: c.hairline,
                                  ),
                                Builder(
                                  builder: (_) {
                                    final item = flagged[i];
                                    final name = item.file.path
                                        .split(RegExp(r'[/\\]'))
                                        .last;
                                    final st = item.report.status;
                                    final isTampered = item.report.isTampered;
                                    final stLabel = switch (st) {
                                      IntegrityStatus.fileTampered =>
                                        AppStrings.t('File bị sửa đổi', 'File modified'),
                                      IntegrityStatus.metadataTampered =>
                                        AppStrings.t('Metadata không khớp', 'Metadata mismatch'),
                                      IntegrityStatus.unsealed =>
                                        AppStrings.t('Chưa niêm phong', 'Unsealed'),
                                      IntegrityStatus.missingFile =>
                                        AppStrings.t('Không tìm thấy tệp', 'File missing'),
                                      IntegrityStatus.verified => AppStrings.t('Toàn vẹn', 'Verified'),
                                    };
                                    return Row(
                                      children: [
                                        Icon(
                                          isTampered
                                              ? Icons.gpp_bad_outlined
                                              : Icons.lock_open_rounded,
                                          size: 15,
                                          color: isTampered
                                              ? c.danger
                                              : c.ink2,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: c.ink,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              fontFamily: 'monospace',
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isTampered
                                                ? c.dangerTint
                                                : c.bgChrome,
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                          child: Text(
                                            stLabel,
                                            style: TextStyle(
                                              color: isTampered
                                                  ? c.danger
                                                  : c.ink2,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Manifest: ${StorageService.shortSha256(summary.manifestSha256)}',
                        softWrap: true,
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'monospace',
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        summary.manifestSha256,
                        softWrap: true,
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 9.5,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  key: const ValueKey('hub_copy_manifest_btn'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () async {
                    await Clipboard.setData(
                      ClipboardData(text: summary.manifestSha256),
                    );
                    if (!mounted) return;
                    FulookFeedback.showSuccess(
                      context,
                      AppStrings.t('Đã sao chép Manifest SHA-256', 'SHA-256 Manifest copied'),
                      duration: const Duration(seconds: 2),
                    );
                  },
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 40,
                    ),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: c.skyTint,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      AppStrings.t('Sao chép', 'Copy'),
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
          ],
        ],
      ),
    );
  }
}

/// Static crisp GNSS skyplot painter: repaints only when satellites or theme change.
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
          : const Color(0xFFF4F4F5);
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
      // Native layer defaults missing az/el to 0/0: never plot an unknown
      // sky position as if the satellite sat exactly on the north horizon.
      if (sat.azimuth == 0.0 && sat.elevation <= 0.0) continue;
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
    tp.dispose();
  }

  @override
  bool shouldRepaint(covariant _GnssSkyplotPainter oldDelegate) {
    return oldDelegate.colors != colors ||
        !listEquals(oldDelegate.satellites, satellites);
  }
}

class _AddSavedPlaceDialog extends StatefulWidget {
  final String initialName;
  final String initialAddress;
  final String coordPreview;
  final bool isOffline;

  const _AddSavedPlaceDialog({
    required this.initialName,
    required this.initialAddress,
    required this.coordPreview,
    required this.isOffline,
  });

  @override
  State<_AddSavedPlaceDialog> createState() => _AddSavedPlaceDialogState();
}

class _AddSavedPlaceDialogState extends State<_AddSavedPlaceDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _addrCtrl;
  String? _nameError;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _addrCtrl = TextEditingController(text: widget.initialAddress);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _addrCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = AppStrings.t('Vui lòng nhập tên gợi nhớ', 'Please enter a label name'));
      return;
    }
    Navigator.of(context).pop((
      name: name,
      address: _addrCtrl.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final hasGpsAddr = widget.initialAddress.trim().isNotEmpty;
    final gpsAddr = hasGpsAddr
        ? widget.initialAddress.trim()
        : (widget.isOffline
            ? AppStrings.t('Không có mạng để tra địa chỉ — lưu theo tên gợi nhớ & tọa độ ${widget.coordPreview}', 'Offline — saving with label & coordinates ${widget.coordPreview}')
            : AppStrings.t('Chưa tra được địa chỉ từ GPS — lưu theo tên gợi nhớ & tọa độ ${widget.coordPreview}', 'Address not resolved — saving with label & coordinates ${widget.coordPreview}'));
    return AlertDialog(
      backgroundColor: c.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      title: Text(
        AppStrings.t('Lưu vị trí hiện tại', 'Save current location'),
        style: TextStyle(
          color: c.ink,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameCtrl,
              textInputAction: TextInputAction.next,
              onChanged: (value) {
                if (_nameError != null && value.trim().isNotEmpty) {
                  setState(() => _nameError = null);
                }
              },
              style: TextStyle(color: c.ink, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: AppStrings.t('Tên gợi nhớ (VD: Công trường A1)', 'Label (e.g. Site A1)'),
                hintStyle: TextStyle(color: c.muted, fontSize: 12.5),
                errorText: _nameError,
                filled: true,
                fillColor: c.bgControl,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _addrCtrl,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              style: TextStyle(color: c.ink, fontSize: 13),
              decoration: InputDecoration(
                hintText: widget.isOffline
                    ? AppStrings.t('Địa chỉ (tùy chọn khi ngoại tuyến)', 'Address (optional when offline)')
                    : AppStrings.t('Địa chỉ (tùy chọn)', 'Address (optional)'),
                hintStyle: TextStyle(color: c.muted, fontSize: 12.5),
                filled: true,
                fillColor: c.bgControl,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: c.bgControl,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.gps_fixed_rounded, size: 15, color: c.skyText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      gpsAddr,
                      style: TextStyle(color: c.ink2, fontSize: 12, height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppStrings.t('Hủy', 'Cancel'), style: TextStyle(color: c.ink2)),
        ),
        TextButton(
          onPressed: _submit,
          style: TextButton.styleFrom(foregroundColor: c.skyDeep),
          child: Text(
            AppStrings.t('Lưu', 'Save'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}
