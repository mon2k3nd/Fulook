import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fulook/foldable/external_preview_coordinator.dart';
import 'package:fulook/foldable/fold_layout_policy.dart';
import 'package:fulook/foldable/session_review_store.dart';
import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/gallery_screen.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/scan_review_screen.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/ad_service.dart';
import 'package:fulook/services/app_update_service.dart';
import 'package:fulook/services/pro_service.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/native_camera_service.dart';
import 'package:fulook/services/permission_coordinator.dart';
import 'package:fulook/services/scan_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/services/watermark_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/camera/camera_hud_widgets.dart';
import 'package:fulook/widgets/camera/camera_picker_bars.dart';
import 'package:fulook/widgets/foldable/fold_fullscreen_viewer.dart';
import 'package:fulook/widgets/foldable/fold_ghost_overlay.dart';
import 'package:fulook/widgets/foldable/fold_rear_selfie_shell.dart';
import 'package:fulook/widgets/foldable/fold_side_panel.dart';
import 'package:fulook/widgets/foldable/fold_split_divider.dart';
import 'package:fulook/widgets/foldable/fold_tabletop_bottom_deck.dart';
import 'package:fulook/widgets/fulook_coach_marks.dart';
import 'package:fulook/widgets/fulook_feedback.dart';
import 'package:fulook/widgets/fulook_intro_overlay.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';

part 'camera_screen_geometry.dart';
part 'camera_screen_deck.dart';
part 'camera_screen_fold_v2.dart';

enum CameraMode { photo, video, compare, scan }

class _VideoSnapshot {
  final Position? position;
  final String? address;
  final double? heading;
  final GnssSnapshot gnss;
  final EnvironmentData env;
  final DateTime timestamp;
  final SettingsModel settings;
  final double zoom;
  final double? targetAspectRatio;
  final int quarterTurns;

  const _VideoSnapshot({
    required this.position,
    required this.address,
    required this.heading,
    required this.gnss,
    required this.env,
    required this.timestamp,
    required this.settings,
    required this.zoom,
    this.targetAspectRatio,
    this.quarterTurns = 0,
  });
}

String _computeShortSha256Isolate(Uint8List bytes) =>
    StorageService.shortSha256(StorageService.computeBytesSha256(bytes));

class _FlyingThumbFlight {
  final int id;
  final String? imagePath;
  final Uint8List? memoryBytes;
  final bool isDemo;
  final Rect startRect;
  final Rect endRect;
  final AnimationController controller;

  const _FlyingThumbFlight({
    required this.id,
    required this.startRect,
    required this.endRect,
    required this.controller,
    this.imagePath,
    this.memoryBytes,
    this.isDemo = false,
  });
}

@visibleForTesting
class CameraScreenDebugBridge {
  final VoidCallback enableDemoMode;
  final void Function({String? path, bool isVideo}) simulateSavedCapture;
  final void Function(int count) setSessionUnseenForTest;
  final int Function() getSessionUnseenCount;
  final FlashMode Function() getFlashMode;
  final bool Function() getSelfieFillLight;
  final bool Function() getHasCustomTapFocusPoint;
  final bool Function() getIsAeAfLocked;
  final List<ResolutionPreset> Function() getPhotoResolutionFallbacks;
  final int Function() getFlyingThumbCount;
  final void Function(String path)? loadCompareReferenceForTest;
  final SessionReviewStore? sessionReviewStore;
  final ExternalPreviewCoordinator? externalCoordinator;
  final FoldLayoutDecision? Function()? getLastFoldDecision;
  final void Function(List<FoldFeatureData>? features)? setDebugFoldFeatures;
  final void Function(bool? isLeftHold)? setDebugLandscapeLeftHold;
  final void Function(FoldPanelSide side)? setFoldPanelSideForTest;

  const CameraScreenDebugBridge({
    required this.enableDemoMode,
    required this.simulateSavedCapture,
    required this.setSessionUnseenForTest,
    required this.getSessionUnseenCount,
    required this.getFlashMode,
    required this.getSelfieFillLight,
    required this.getHasCustomTapFocusPoint,
    required this.getIsAeAfLocked,
    required this.getPhotoResolutionFallbacks,
    required this.getFlyingThumbCount,
    this.loadCompareReferenceForTest,
    this.sessionReviewStore,
    this.externalCoordinator,
    this.getLastFoldDecision,
    this.setDebugFoldFeatures,
    this.setDebugLandscapeLeftHold,
    this.setFoldPanelSideForTest,
  });
}

/// Minimalist, flagship field-camera screen for FULOOK.
class CameraScreen extends StatefulWidget {
  final void Function(CameraScreenDebugBridge bridge)? debugBridgeCallback;
  @visibleForTesting
  final ExternalDisplayAdapter? externalDisplayAdapter;
  @visibleForTesting
  final SessionReviewStore? sessionReviewStore;
  @visibleForTesting
  final List<FoldFeatureData>? debugFoldFeatures;
  @visibleForTesting
  final bool? debugLandscapeLeftHold;

  const CameraScreen({
    super.key,
    this.debugBridgeCallback,
    this.externalDisplayAdapter,
    this.sessionReviewStore,
    this.debugFoldFeatures,
    this.debugLandscapeLeftHold,
  });

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin, RouteAware {
  static const _orientationCh = EventChannel('com.fulook.fulook/orientation');
  static const _volumeShutterCh =
      EventChannel('com.fulook.fulook/volume_shutter');
  static const _volumeShutterCtrlCh =
      MethodChannel('com.fulook.fulook/volume_shutter_ctrl');
  static const _audioCh = MethodChannel('com.fulook.fulook/audio');
  static const _cameraLensCh = MethodChannel('com.fulook.fulook/camera_lens');

  static const _snapDur = Duration(milliseconds: 140);
  static const _aspectDur = Duration(milliseconds: 260);
  static const _drawerDur = Duration(milliseconds: 180);
  static const _snapCurve = Curves.easeOutCubic;
  static const double _baseFocalMm = 24.0;

  bool get _isAndroid => Platform.isAndroid;
  bool get _isMobile => Platform.isAndroid || Platform.isIOS;

  List<CameraDescription> _cameras = [];
  CameraController? _controller;
  int _selectedCameraIndex = 0;
  int? _mainBackCameraIndex;
  int? _ultrawideBackCameraIndex;
  int? _frontCameraIndex;
  double _ultrawideZoomRatio = 0.5;
  double _mainBackMinZoom = 1.0;
  double _mainBackMaxZoom = 1.0;
  double? _pendingLensSwitchZoom;
  bool get _isUltrawideLensActive =>
      _ultrawideBackCameraIndex != null &&
      _selectedCameraIndex == _ultrawideBackCameraIndex;
  VideoQualityPreset? _activeVideoQuality;
  int? _activeVideoFps;
  bool? _activeVideoStabilization;
  ResolutionPreset? _activeAppliedPreset;
  Map<String, bool> _flashCapabilities = const {};
  bool _isCameraInitialized = false;
  bool _isInitialColdBoot = true;
  bool _isSoftReinitializing = false;
  bool _isCameraBusy = false;
  bool _isInitializingCamera = false;
  bool _isSwitchingLens = false;
  bool _isFindingCameras = false;
  bool _isRequestingMicPermission = false;
  bool _pendingAudioEnableAfterInit = false;
  bool _isPushingRoute = false;
  bool _isModalSheetOpen = false;
  Future<void>? _pauseFuture;
  bool _isAppPaused = false;
  bool _isRoutePaused = false;
  bool _isDemoMode = false;
  bool _startupPermissionsDone = false;
  bool _isCameraPermissionDenied = false;
  DateTime? _lastBackPressAt;
  String? _cameraErrorMessage;

  ModalRoute<void>? _subscribedRoute;

  int? _nativeQuarterTurns;
  DeviceOrientation? _lastReportedOrientation;
  DeviceOrientation? _lastLockedCaptureOrientation;
  double _animatedRotationTurns = 0.0;
  int _lastEffectiveQuarterTurns = 0;
  double _flipIconTurns = 0.0;

  CameraMode _cameraMode = CameraMode.photo;
  bool _ghostEnabled = false;
  String? _ghostPhotoPath;
  String? _ghostMeasuredPath;
  Size? _ghostMeasuredSize;
  double _ghostOpacity = 0.40;
  bool _isComparePickerOpen = false;
  List<File> _compareRecentPhotos = const [];
  bool _isLoadingCompareRecent = false;
  late final SessionReviewStore _sessionReviewStore;
  bool _ownsSessionReviewStore = false;
  late final ExternalPreviewCoordinator _externalCoordinator;
  FoldPanelSide _foldPanelSide = FoldPanelSide.right;
  bool _foldPanelCollapsed = false;
  bool _wasFoldWideSplitActive = false;
  bool? _foldCaptureLandscapeOverride;
  bool _isFoldOuterModeBarOpen = false;
  final Map<String, double> _foldSplitFractionsByClass = {};
  FoldLayoutDecision? _lastFoldDecision;
  List<FoldFeatureData>? _debugFoldFeaturesOverride;
  bool? _debugLandscapeLeftHoldOverride;
  final Map<String, Uint8List> _videoThumbCache = {};
  final Set<String> _videoThumbLoading = {};
  bool _compareSplitMode = false;
  double _compareSplitFraction = 0.50;
  Map<String, dynamic>? _pendingCompareBeforeSnapshot;
  int _comparePresetLoadEpoch = 0;

  bool _isQuickToolsOpen = false;

  bool _isTopAdShowing = false;
  DateTime? _recordingStartedAt;
  bool _isRecordingVideo = false;
  bool _isVideoPaused = false;
  bool _isVideoTorchOn = false;
  int _activeVideoProcessingCount = 0;
  bool get _isProcessingVideo => _activeVideoProcessingCount > 0;
  final ValueNotifier<int> _recordingSecondsNotifier = ValueNotifier<int>(0);
  int _recordingElapsedMs = 0;
  DateTime? _recordingLastResumedAt;
  _VideoSnapshot? _videoStart;
  int? _videoLockedQuarterTurns;

  FlashMode _currentFlashMode = FlashMode.off;
  bool get _hasFlash {
    if (_isDemoMode || _cameras.isEmpty || _selectedCameraIndex >= _cameras.length) {
      return _isDemoMode;
    }
    final desc = _cameras[_selectedCameraIndex];
    final hwCap = _flashCapabilities[desc.name];
    if (hwCap != null) return hwCap;
    return desc.lensDirection == CameraLensDirection.back;
  }

  static const String _aeAfHintPrefKey = 'fulook_ae_af_hint_shown_v1';
  Offset? _focusPoint;
  bool _showFocusEvOverlay = false;
  bool _isDraggingEv = false;
  bool _hasCustomTapFocusPoint = false;
  bool _isAeAfLocked = false;
  bool _aeAfHintShown = false;
  double _evValue = 0.0;
  double _minExposureOffset = -1.5;
  double _maxExposureOffset = 1.5;
  bool _isApplyingExposure = false;
  double? _pendingExposureOffset;

  bool _isFilterBarOpen = false;
  bool _isRatioBarOpen = false;
  bool _isFlashBarOpen = false;
  bool _isBottomQuickMenuOpen = false;
  bool _isVideoAudioMuted = false;
  ScanEnhanceMode _defaultScanEnhanceMode = ScanEnhanceMode.original;
  DateTime? _cameraInitializedAt;
  bool get _useNativeAndroidCamera => _isAndroid && !_isDemoMode;
  Completer<void> _nativeViewCreatedCompleter = Completer<void>();
  Size? _nativePreviewSize;
  double _nativeEvStep = 0.33;
  int _nativeMinEvIndex = 0;
  int _nativeMaxEvIndex = 0;
  DateTime? _lastTakePictureAt;
  bool _isCapturing = false;
  bool _isBurstRunning = false;
  bool _isHoldBurstActive = false;
  final ValueNotifier<double> _zoomNotifier = ValueNotifier<double>(1.0);
  final ValueNotifier<double> _committedHwZoomNotifier =
      ValueNotifier<double>(1.0);
  final ValueNotifier<bool> _isPinchZoomingNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _zoomDialExpandedNotifier =
      ValueNotifier<bool>(false);
  bool get _isZoomDialExpanded => _zoomDialExpandedNotifier.value;
  set _isZoomDialExpanded(bool value) {
    if (_zoomDialExpandedNotifier.value != value) {
      _zoomDialExpandedNotifier.value = value;
    }
  }
  final GlobalKey _previewFreezeKey = GlobalKey();
  ui.Image? _lensSwitchFreezeImage;
  Timer? _deferredPauseDisposeTimer;
  Timer? _deferredUpdateTimer;
  Timer? _onboardingTimer;
  OverlayEntry? _coachMarksEntry;
  final GlobalKey _coachModeKey = GlobalKey(debugLabel: 'coach_mode');
  final GlobalKey _coachZoomKey = GlobalKey(debugLabel: 'coach_zoom');
  final GlobalKey _coachShutterKey = GlobalKey(debugLabel: 'coach_shutter');
  final GlobalKey _coachGalleryKey = GlobalKey(debugLabel: 'coach_gallery');
  bool _onboardingChecked = false;
  CameraController? _pausedDeferredController;
  bool? _cachedMicGranted;
  GpsStatus _gpsStatus = LocationService.instance.gpsStatus;
  bool _dismissedLocationHint = false;
  bool _dismissedApproxLocationHint = false;
  bool _dismissedMicHint = false;
  bool _selfieFillLight = false;
  bool _isFrontScreenFlashing = false;

  Future<void> _setScreenBrightness(double brightness) async {
    if (!_isMobile) return;
    try {
      await _cameraLensCh.invokeMethod<void>(
        'setWindowBrightness',
        {'brightness': brightness},
      );
    } catch (_) {}
  }
  int _captureSeq = 0;
  int _latestSavedSeq = 0;
  Future<void>? _pendingPhotoSaveFuture;
  final List<Uint8List> _pendingScanPages = <Uint8List>[];

  late final AnimationController _focusAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  late final Animation<double> _focusScale = Tween<double>(begin: 1.34, end: 1.0)
      .animate(CurvedAnimation(parent: _focusAnim, curve: Curves.easeOutCubic));
  late final AnimationController _focusFadeAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    reverseDuration: const Duration(milliseconds: 280),
  );
  late final CurvedAnimation _focusFadeOpacity = CurvedAnimation(
    parent: _focusFadeAnim,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  late final AnimationController _shutterFlashAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 90),
    value: 1.0,
  );
  late final Animation<double> _shutterFlashOpacity =
      Tween<double>(begin: 0.65, end: 0.0).animate(
    CurvedAnimation(parent: _shutterFlashAnim, curve: Curves.easeOutQuad),
  );

  late final AnimationController _recPulseAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
    value: 1.0,
  );
  late final Animation<double> _recPulseOpacity =
      Tween<double>(begin: 0.25, end: 1.0).animate(_recPulseAnim);

  late final AnimationController _thumbPopAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );
  late final Animation<double> _thumbPopScale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(begin: 1.0, end: 1.15)
          .chain(CurveTween(curve: Curves.easeOutBack)),
      weight: 45,
    ),
    TweenSequenceItem(
      tween: Tween(begin: 1.15, end: 1.0)
          .chain(CurveTween(curve: Curves.easeInOutCubic)),
      weight: 55,
    ),
  ]).animate(_thumbPopAnim);

  late final AnimationController _toastAnim =
      AnimationController(vsync: this, duration: _snapDur);
  late final CurvedAnimation _toastOpacity = CurvedAnimation(
    parent: _toastAnim,
    curve: Curves.easeOut,
  );

  late final AnimationController _aspectAnim = AnimationController(
    vsync: this,
    duration: _aspectDur,
    value: 1.0,
  );
  late final CurvedAnimation _aspectCurve = CurvedAnimation(
    parent: _aspectAnim,
    curve: Curves.easeOutCubic,
  );
  late final AnimationController _zoomGlideAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  late final AnimationController _zoomFlingAnim =
      AnimationController.unbounded(vsync: this);
  late final AnimationController _modeSwitchAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 1.0,
  );
  late final AnimationController _quickToolsDrawerAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 220),
  );
  late final CurvedAnimation _quickToolsDrawerCurve = CurvedAnimation(
    parent: _quickToolsDrawerAnim,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  late final AnimationController _bottomQuickMenuAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 220),
  );
  late final CurvedAnimation _bottomQuickMenuCurve = CurvedAnimation(
    parent: _bottomQuickMenuAnim,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  _CameraGeometry? _aspectFromGeo;
  _CameraGeometry? _aspectTargetGeo;
  CameraAspectRatio? _lastAspectRatio;

  String? _microToastMessage;
  String? _latestThumbnailPath;
  String? _latestPhotoOnlyPath;
  bool _hasValidThumbnail = false;
  int _sessionUnseenCaptures = 0;

  final GlobalKey _stageStackKey = GlobalKey();
  final GlobalKey _viewfinderStageKey = GlobalKey();
  final GlobalKey _galleryThumbKey = GlobalKey();
  final List<_FlyingThumbFlight> _flyingThumbs = [];
  Future<void> _photoSaveQueue = Future<void>.value();
  int _nextFlightId = 0;

  final ValueNotifier<DateTime> _timestampNotifier =
      ValueNotifier<DateTime>(DateTime.now());
  Position? _currentPosition;
  String? _currentAddress;
  final ValueNotifier<double?> _compassHeadingNotifier =
      ValueNotifier<double?>(null);
  GnssSnapshot _currentGnss = const GnssSnapshot();
  final ValueNotifier<LevelReading> _levelReadingNotifier =
      ValueNotifier<LevelReading>(const LevelReading());
  EnvironmentData _currentEnv = const EnvironmentData();
  bool _wasHorizonLevel = false;
  bool _wasSensorDataEnabled = false;
  final ValueNotifier<DeviceSecurityCheckResult> _securityNotifier =
      ValueNotifier<DeviceSecurityCheckResult>(
    LocationService.instance.currentDeviceSecurity,
  );
  final ValueNotifier<bool> _securityCheckingNotifier =
      ValueNotifier<bool>(false);
  bool _isSecurityDialogOpen = false;
  BuildContext? _securityDialogContext;
  bool _isSecurityCheckPending = false;

  double _currentZoomLevel = 1.0;
  double _minZoomLevel = 1.0;
  double _maxZoomLevel = 1.0;
  double _baseScale = 1.0;
  double _pinchStartScale = 1.0;
  double _zoomGlideFrom = 1.0;
  double _zoomGlideTo = 1.0;
  bool _pinchOccurredInGesture = false;
  bool _isPinchZooming = false;
  bool _isDraggingZoomDial = false;
  bool _isNativeZoomAnimating = false;
  double? _nativeZoomAnimTargetLogical;
  Timer? _nativeZoomAnimSafetyTimer;
  double _vernierRawZoom = 1.0;
  bool _isSettingZoom = false;
  double? _pendingZoomTarget;
  double _lastSentHwZoom = 1.0;
  int _lastVernierTickIndex = -1;
  double? _lastOpticalStopHaptic;
  int _lastHapticAtMs = 0;
  DateTime _lastTickAudioTime = DateTime.fromMillisecondsSinceEpoch(0);
  int _activeGesturePointers = 0;
  int _viewfinderSwipeAxis = 0; // 0 = undecided, 1 = vertical EV, 2 = horizontal mode
  double _viewfinderSwipeDx = 0.0;
  double _viewfinderSwipeDy = 0.0;
  bool _viewfinderModeSwiped = false;
  double _modeBarDragDx = 0.0;
  int _countdownRemaining = 0;

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _recordingTimer;
  Timer? _clockTimer;
  Timer? _focusHideTimer;
  Timer? _zoomCollapseTimer;
  Timer? _countdownTimer;
  Stopwatch? _countdownStopwatch;
  int _countdownTotalSeconds = 0;
  int _countdownTicks = 0;
  Timer? _toastTimer;

  bool get _hasHardwareZoom =>
      !_isDemoMode &&
      (_mainBackMaxZoom > _mainBackMinZoom + 0.05 ||
          _maxZoomLevel > _minZoomLevel + 0.05 ||
          _ultrawideBackCameraIndex != null);
  double get _dialMinZoom {
    if (_isDemoMode) return 0.5;
    if (_isFrontCameraActive) return _minZoomLevel;
    // On iOS (physical lens switch cannot happen mid-recording), hide the
    // unswitchable 0.5x stop once video recording starts on the 1x lens.
    if (_isRecordingVideo &&
        !_isAndroid &&
        !_isUltrawideLensActive &&
        _minZoomLevel >= 0.99) {
      return 1.0;
    }
    if (_mainBackMinZoom < 0.99 || _minZoomLevel < 0.99) {
      final rawMin = math.min(_mainBackMinZoom, _minZoomLevel);
      return rawMin.clamp(0.4, 1.0);
    }
    if (_ultrawideBackCameraIndex != null) {
      return _ultrawideZoomRatio;
    }
    return _minZoomLevel.clamp(0.5, 1.0);
  }

  double get _dialMaxZoom {
    final double rawMax;
    if (_isDemoMode) {
      rawMax = 10.0;
    } else {
      final hwMax = math.max(_mainBackMaxZoom, _maxZoomLevel);
      rawMax = hwMax > _minZoomLevel + 0.05 ? hwMax : 5.0;
    }
    return math.max(_dialMinZoom, rawMax);
  }

  bool get _canZoom => _dialMaxZoom > _dialMinZoom + 0.05;
  double get _vernierTrackWidth {
    final octaves = math.max(1.0, math.log(_dialMaxZoom / _dialMinZoom) / math.ln2);
    return math.max(360.0, octaves * 250.0);
  }

  double _digitalPreviewScaleFor(double zoom) {
    if (_isDemoMode) return zoom.clamp(0.65, 6.0);
    if (_isUltrawideLensActive) return 1.0;
    if (_maxZoomLevel <= _minZoomLevel + 0.05) {
      return zoom.clamp(1.0, 5.0);
    }
    if (zoom > _maxZoomLevel + 0.01) {
      return (zoom / math.max(1.0, _maxZoomLevel)).clamp(1.0, 2.5);
    }
    return 1.0;
  }

  double _hardwareZoomFor(double logicalZoom) {
    if (_isUltrawideLensActive) {
      final uwScale = logicalZoom / math.max(0.2, _ultrawideZoomRatio);
      return uwScale.clamp(_minZoomLevel, _maxZoomLevel);
    }
    return logicalZoom.clamp(_minZoomLevel, _maxZoomLevel);
  }
  bool get _supportsExposureOffset =>
      _isDemoMode || (_maxExposureOffset > _minExposureOffset + 0.05);
  double get _effectiveEvMin =>
      _isDemoMode ? -1.5 : math.max(-1.5, _minExposureOffset);
  double get _effectiveEvMax =>
      _isDemoMode ? 1.5 : math.min(1.5, _maxExposureOffset);

  bool get _isFrontCameraActive =>
      !_isDemoMode &&
      _cameras.isNotEmpty &&
      _selectedCameraIndex < _cameras.length &&
      _cameras[_selectedCameraIndex].lensDirection == CameraLensDirection.front;

  bool get _shouldEnableVolumeShutter =>
      _isAndroid &&
      !_isAppPaused &&
      !_isRoutePaused &&
      (_subscribedRoute?.isCurrent ?? true) &&
      SettingsController.instance.settings.volumeKeyShutter;

  int get _rawSensorQuarterTurns {
    if (_nativeQuarterTurns != null) return _nativeQuarterTurns!;
    final c = _controller;
    if (c != null && c.value.isInitialized) {
      return switch (c.value.deviceOrientation) {
        DeviceOrientation.landscapeLeft => 1,
        DeviceOrientation.landscapeRight => 3,
        DeviceOrientation.portraitDown => 2,
        DeviceOrientation.portraitUp => 0,
      };
    }
    return 0;
  }

  int _effectiveQuarterTurnsFor(bool isLandscape) =>
      isLandscape ? 0 : _rawSensorQuarterTurns;

  void _updateTargetQuarterTurns(int newQuarter) {
    final normalized = ((newQuarter % 4) + 4) % 4;
    if (normalized == _lastEffectiveQuarterTurns) return;
    int diff = (normalized - _lastEffectiveQuarterTurns) % 4;
    if (diff > 2) diff -= 4;
    if (diff < -2) diff += 4;
    _lastEffectiveQuarterTurns = normalized;
    _animatedRotationTurns += diff * 0.25;
  }

  void _onCameraControllerChanged() {
    if (!mounted || _controller == null) return;
    if (_controller!.value.hasError &&
        !_isInitializingCamera &&
        !_isAppPaused &&
        !_isRoutePaused &&
        !_isDemoMode) {
      unawaited(_ensureCameraReady());
      return;
    }
    final dev = _controller!.value.deviceOrientation;
    if (dev != _lastReportedOrientation) {
      _lastReportedOrientation = dev;
      if (_nativeQuarterTurns == null) {
        _updateTargetQuarterTurns(_rawSensorQuarterTurns);
        setState(() {});
      }
    }
  }

  Future<void> _quietly(Future<void> Function() fn) async {
    try {
      await fn();
    } catch (_) {}
  }

  bool? _lastUnfoldedWide;

  Future<void> _lockPortrait() {
    if (!_isMobile) return Future<void>.value();
    double? shortestLogical;
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isNotEmpty) {
      final view = views.first;
      if (view.devicePixelRatio > 0 && !view.physicalSize.isEmpty) {
        shortestLogical = view.physicalSize.shortestSide / view.devicePixelRatio;
      }
    }
    final hasFoldHardware = _externalCoordinator.capabilities.hasRearDisplayArea ||
        _externalCoordinator.nativeFoldingFeatures.isNotEmpty ||
        (_debugFoldFeaturesOverride?.isNotEmpty ?? false);
    final isUnfoldedWide =
        (shortestLogical != null && shortestLogical >= 600.0) || hasFoldHardware;
    _lastUnfoldedWide = isUnfoldedWide;
    return isUnfoldedWide
        ? _unlockOrientations()
        : _quietly(() => SystemChrome.setPreferredOrientations(
              const [DeviceOrientation.portraitUp],
            ));
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!_isMobile) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(_subscribedRoute?.isCurrent ?? true)) return;
      final isWide = MediaQuery.sizeOf(context).shortestSide >= 600.0;
      if (_lastUnfoldedWide != isWide) {
        unawaited(_lockPortrait());
      }
    });
  }

  Future<void> _unlockOrientations() => _isMobile
      ? _quietly(() => SystemChrome.setPreferredOrientations(const [
            DeviceOrientation.portraitUp,
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]))
      : Future<void>.value();

  Future<void> _maybeCheckAutoAppUpdate() async {
    if (!mounted || !_isMobile || _isDemoMode) return;
    if (FulookIntroOverlay.isCurrentlyShowing || !_startupPermissionsDone) {
      _deferredUpdateTimer?.cancel();
      _deferredUpdateTimer = Timer(const Duration(milliseconds: 800), () {
        if (mounted) unawaited(_maybeCheckAutoAppUpdate());
      });
      return;
    }
    await _checkAutoAppUpdate();
  }

  Future<void> _checkAutoAppUpdate() async {
    if (!_isMobile || _isDemoMode) return;
    try {
      final status = await AppUpdateService.instance.checkForUpdate(
        background: true,
      );
      if (!mounted) return;
      if (status == AppUpdateStatus.downloaded) {
        ScaffoldMessenger.maybeOf(context)
          ?..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 8),
              content: Text(
                AppStrings.t(
                  'Bản cập nhật Fulook đã tải xong. Khởi động lại để cài đặt.',
                  'A Fulook update is downloaded. Restart to install.',
                ),
              ),
              action: SnackBarAction(
                label: AppStrings.t('Cài ngay', 'Install'),
                onPressed: () {
                  unawaited(
                    AppUpdateService.instance.completeDownloadedUpdate(),
                  );
                },
              ),
            ),
          );
      } else if (status == AppUpdateStatus.storeOnly) {
        final storeLabel = Platform.isIOS ? 'App Store' : 'Google Play';
        ScaffoldMessenger.maybeOf(context)
          ?..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 8),
              content: Text(
                AppStrings.t(
                  'Đã có phiên bản Fulook mới trên $storeLabel',
                  'A new version of Fulook is available on $storeLabel',
                ),
              ),
              action: SnackBarAction(
                label: AppStrings.t('Cập nhật', 'Update'),
                onPressed: () {
                  unawaited(AppUpdateService.instance.openStoreListing());
                },
              ),
            ),
          );
      }
    } catch (_) {}
  }

  Future<void> _setCameraScreenSecure(bool secure) async {
    if (!_isAndroid) return;
    try {
      await _cameraLensCh.invokeMethod<void>(
        'setSecureScreen',
        {'secure': secure},
      );
    } catch (_) {}
  }

  Future<void> _syncVolumeShutter({
    bool? forceEnabled,
    bool? keepScreenOn,
  }) async {
    if (!_isMobile) return;
    final enabled = forceEnabled ?? (mounted && _shouldEnableVolumeShutter);
    // Keep the screen awake whenever the app is active in the foreground
    // (including when Gallery, Settings, Studio, or Hub are pushed above
    // CameraScreen). Only release the idle timer when explicitly requested
    // (app paused/inactive/backgrounded or screen disposed).
    final screenAwake = keepScreenOn ?? (mounted && !_isAppPaused);
    if (_isAndroid) {
      await _quietly(() => _volumeShutterCtrlCh
          .invokeMethod<void>('setEnabled', {'enabled': enabled}));
      await _quietly(() => _volumeShutterCtrlCh
          .invokeMethod<void>('setKeepScreenOn', {'enabled': screenAwake}));
    } else {
      await _quietly(() => _cameraLensCh
          .invokeMethod<void>('setKeepScreenOn', {'enabled': screenAwake}));
    }
  }

  Future<void> _playShutterAudio() async {
    // On iOS, AVCapturePhotoOutput natively plays Apple's shutter sound when
    // enabled (and our patched camera_avfoundation suppresses it when off),
    // so firing AudioServicesPlaySystemSound(1108) here would double-click.
    if (!_isAndroid || !SettingsController.instance.settings.shutterSound) return;
    await _quietly(() => _audioCh.invokeMethod<void>('playShutter'));
  }

  void _playTickAudio() {
    final now = DateTime.now();
    if (now.difference(_lastTickAudioTime).inMilliseconds < 36) return;
    _lastTickAudioTime = now;
    HapticFeedback.selectionClick();
    if (!_isMobile || !SettingsController.instance.settings.shutterSound) return;
    unawaited(_audioCh.invokeMethod<void>('playTick').catchError((_) {}));
  }

  void _showMicroToast(
    String message, {
    Duration duration = const Duration(milliseconds: 1400),
  }) {
    _toastTimer?.cancel();
    if (!mounted) return;
    setState(() => _microToastMessage = message);
    _toastAnim.forward(from: 0.0);
    _toastTimer = Timer(duration, () {
      if (!mounted) return;
      _toastAnim.reverse().then((_) {
        if (mounted && _toastAnim.status == AnimationStatus.dismissed) {
          setState(() => _microToastMessage = null);
        }
      });
    });
  }

  @override
  void initState() {
    super.initState();
    _debugFoldFeaturesOverride = widget.debugFoldFeatures;
    _debugLandscapeLeftHoldOverride = widget.debugLandscapeLeftHold;
    if (widget.sessionReviewStore != null) {
      _sessionReviewStore = widget.sessionReviewStore!;
      _ownsSessionReviewStore = false;
    } else {
      _sessionReviewStore = SessionReviewStore();
      _ownsSessionReviewStore = true;
    }
    _sessionReviewStore.addListener(_handleFoldV2SessionStoreChanged);
    _externalCoordinator = ExternalPreviewCoordinator(
      adapter: widget.externalDisplayAdapter,
    );
    _externalCoordinator.addListener(_handleFoldV2ExternalStateChanged);
    unawaited(_externalCoordinator.initialize());
    unawaited(_loadFoldV2Preferences());
    _zoomGlideAnim.addListener(_onZoomGlideTick);
    _zoomGlideAnim.addStatusListener(_onZoomGlideStatus);
    _zoomFlingAnim.addListener(_onZoomFlingTick);
    _zoomFlingAnim.addStatusListener(_onZoomFlingStatus);
    WidgetsBinding.instance.addObserver(this);
    _lockPortrait();
    if (_isMobile) {
      try {
        _subs.add(_orientationCh.receiveBroadcastStream().listen((dynamic e) {
          final parsed = e is int ? e : int.tryParse('$e');
          if (parsed == null || parsed < 0 || parsed > 3) return;
          if (_nativeQuarterTurns != parsed && mounted) {
            setState(() {
              _nativeQuarterTurns = parsed;
              _updateTargetQuarterTurns(parsed);
            });
          }
        }, onError: (_) {}));
      } catch (_) {}
    }
    if (_isAndroid) {
      try {
        _subs.add(_volumeShutterCh.receiveBroadcastStream().listen((dynamic e) {
          if (!mounted || !_shouldEnableVolumeShutter) return;
          if (e == 'volume_up' || e == 'volume_down') {
            _onShutterPressed();
          }
        }, onError: (_) {}));
      } catch (_) {}
    }
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final now = DateTime.now();
      final prev = _timestampNotifier.value;
      if (_isRecordingVideo ||
          SettingsController.instance.settings.showSeconds ||
          now.minute != prev.minute ||
          now.hour != prev.hour ||
          now.day != prev.day) {
        _timestampNotifier.value = now;
      }
    });
    _subs.add(
      LocationService.instance.statusStream.listen((st) {
        if (mounted && _gpsStatus != st) {
          setState(() => _gpsStatus = st);
        }
      }),
    );
    SettingsController.instance.addListener(_onSettingsChanged);
    if (!SettingsController.instance.isLoaded) {
      SettingsController.instance.load();
    }
    unawaited(_bootstrapPermissionsAndInit());
    _loadMediaSummary();
    if (_isMobile) {
      _cameraLensCh.setMethodCallHandler((call) async {
        if (call.method == 'onLaunchModeChanged' && mounted) {
          final mode = call.arguments as String?;
          _applyLaunchShortcutMode(mode);
        }
      });
      unawaited(_consumeLaunchShortcutMode());
    }
    if (widget.debugBridgeCallback != null) {
      widget.debugBridgeCallback!(
        CameraScreenDebugBridge(
          enableDemoMode: () {
            if (!mounted) return;
            setState(() {
              _isDemoMode = true;
              _isInitialColdBoot = false;
              _cameraErrorMessage = null;
            });
          },
          simulateSavedCapture: ({String? path, bool isVideo = false}) {
            if (!mounted) return;
            final now = DateTime.now();
            _sessionReviewStore.beginCapture(
              capturedAt: now,
              tempFilePath: path,
              isVideo: isVideo,
              isDemo: path == null,
              initialStatus: SessionMediaStatus.saved,
              locationTitle: _extractFoldLocationTitle(
                _currentAddress ?? LocationService.instance.currentAddress,
              ),
              locationSubtitle: _extractFoldLocationSubtitle(
                _currentAddress ?? LocationService.instance.currentAddress,
                now,
              ),
            );
            setState(() {
              if (path != null && path.isNotEmpty) {
                _latestThumbnailPath = path;
                if (!isVideo) _latestPhotoOnlyPath = path;
                _hasValidThumbnail = true;
              }
              _sessionUnseenCaptures += 1;
            });
            _launchFlyToGalleryAnimation(
              imagePath: isVideo ? null : path,
              isDemo: path == null,
            );
          },
          setSessionUnseenForTest: (count) {
            if (!mounted) return;
            setState(() => _sessionUnseenCaptures = count);
          },
          getSessionUnseenCount: () => _sessionUnseenCaptures,
          getFlashMode: () => _currentFlashMode,
          getSelfieFillLight: () => _selfieFillLight,
          getHasCustomTapFocusPoint: () => _hasCustomTapFocusPoint,
          getIsAeAfLocked: () => false,
          getPhotoResolutionFallbacks: _photoResolutionFallbacks,
          getFlyingThumbCount: () => _flyingThumbs.length,
          loadCompareReferenceForTest: (path) =>
              unawaited(_selectCompareReferencePhoto(path)),
          sessionReviewStore: _sessionReviewStore,
          externalCoordinator: _externalCoordinator,
          getLastFoldDecision: () => _lastFoldDecision,
          setDebugFoldFeatures: (features) {
            if (!mounted) return;
            setState(() => _debugFoldFeaturesOverride = features);
          },
          setDebugLandscapeLeftHold: (isLeftHold) {
            if (!mounted) return;
            setState(() => _debugLandscapeLeftHoldOverride = isLeftHold);
          },
          setFoldPanelSideForTest: (side) {
            if (!mounted) return;
            setState(() => _foldPanelSide = side);
          },
        ),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_syncVolumeShutter());
        unawaited(_setCameraScreenSecure(false));
        unawaited(_verifyAndEnforceDeviceSecurity());
        _deferredUpdateTimer?.cancel();
        _deferredUpdateTimer = Timer(const Duration(milliseconds: 2200), () {
          if (mounted) unawaited(_maybeCheckAutoAppUpdate());
        });
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is ModalRoute<void> && route != _subscribedRoute) {
      if (_subscribedRoute != null) {
        fulookRouteObserver.unsubscribe(this);
      }
      _subscribedRoute = route;
      fulookRouteObserver.subscribe(this, route);
    }
    unawaited(_syncVolumeShutter());
  }

  @override
  void didPushNext() {
    _pauseCameraSensorsForRoute();
  }

  @override
  void didPopNext() {
    if (!_isPushingRoute) {
      unawaited(_lockPortrait());
    }
    _resumeCameraSensorsForRoute();
  }

  @override
  void didPop() {
    _pauseCameraSensorsForRoute();
  }

  void _pauseCameraSensorsForRoute() {
    _isRoutePaused = true;
    _isQuickToolsOpen = false;
    _isFilterBarOpen = false;
    _isRatioBarOpen = false;
    _isFlashBarOpen = false;
    _isFoldOuterModeBarOpen = false;
    _isZoomDialExpanded = false;
    _zoomCollapseTimer?.cancel();
    _cancelNativeZoomAnimation();
    _quickToolsDrawerAnim.value = 0.0;
    if (_countdownRemaining > 0) _cancelCountdown();
    if (_useNativeAndroidCamera && !_isRecordingVideo && _isCameraInitialized) {
      _pendingLensSwitchZoom = _currentZoomLevel;
      _isCameraInitialized = false;
      NativeCameraService.instance.onNativeZoomChanged = null;
      unawaited(NativeCameraService.instance.unbindAll());
    } else if (!_useNativeAndroidCamera &&
        _controller != null &&
        !_isRecordingVideo &&
        _isPreviewHealthy) {
      unawaited(_quietly(() => _controller!.pausePreview()));
    }
    LocationService.instance.approximateLocationNotifier
        .removeListener(_onApproxLocationChanged);
    LocationService.instance.stopLevelMonitoring();
    _wasSensorDataEnabled = false;
    LocationService.instance.stopEnvironmentMonitoring();
    unawaited(_syncVolumeShutter(forceEnabled: false));
    unawaited(_setCameraScreenSecure(false));
  }

  void _resumeCameraSensorsForRoute() {
    _isRoutePaused = false;
    if (!_isAppPaused && !_isDemoMode) {
      final c = _controller;
      if (c != null && c.value.isInitialized && !c.value.hasError) {
        unawaited(
          _quietly(() => c.resumePreview()).then((_) {
            if (mounted && !_isAppPaused && !_isRoutePaused && !_isPreviewHealthy) {
              unawaited(_ensureCameraReady());
            }
          }),
        );
      }
      _schedulePreviewWatchdog(delay: const Duration(milliseconds: 800));
      if (!_isPreviewHealthy) {
        unawaited(_ensureCameraReady());
      }
    }
    _syncHardwareSensors();
    unawaited(_syncVolumeShutter());
    unawaited(_verifyAndEnforceDeviceSecurity());
  }

  void _onApproxLocationChanged() {
    if (mounted) setState(() {});
  }

  void _initServices() {
    final loc = LocationService.instance;
    loc.approximateLocationNotifier.addListener(_onApproxLocationChanged);
    _currentPosition = loc.currentPosition;
    _currentAddress = loc.currentAddress;
    _compassHeadingNotifier.value = loc.compassHeading;
    _currentGnss = loc.currentGnss;
    _levelReadingNotifier.value = loc.currentLevel;
    _currentEnv = loc.currentEnvironment;

    _subs.addAll([
      loc.positionStream.listen((p) {
        if (!mounted) return;
        final prev = _currentPosition;
        if (prev != null &&
            prev.latitude == p.latitude &&
            prev.longitude == p.longitude &&
            prev.accuracy == p.accuracy &&
            prev.altitude == p.altitude) {
          return;
        }
        setState(() => _currentPosition = p);
      }),
      loc.addressStream.listen((a) {
        if (!mounted || a == _currentAddress) return;
        setState(() => _currentAddress = a);
      }),
      loc.headingStream.listen((h) {
        if (!mounted) return;
        final prev = _compassHeadingNotifier.value;
        if (prev != null && h != null) {
          var diff = (h - prev).abs() % 360.0;
          if (diff > 180.0) diff = 360.0 - diff;
          if (diff < 0.5) return;
        } else if (prev == h) {
          return;
        }
        _compassHeadingNotifier.value = h;
      }),
      loc.gnssStream.listen((g) {
        if (!mounted) return;
        if (g.usedCount == _currentGnss.usedCount &&
            g.totalCount == _currentGnss.totalCount &&
            g.avgCn0DbHz == _currentGnss.avgCn0DbHz) {
          return;
        }
        setState(() => _currentGnss = g);
      }),
      loc.levelStream.listen((r) {
        if (!mounted) return;
        if (r.isLevel &&
            !_wasHorizonLevel &&
            SettingsController.instance.settings.showLevel) {
          HapticFeedback.selectionClick();
          _wasHorizonLevel = true;
        } else if (r.rollDegrees.abs() > 2.8) {
          _wasHorizonLevel = false;
        }
        _levelReadingNotifier.value = r;
      }),
      loc.environmentStream.listen((e) {
        if (!mounted) return;
        if (e.pressureHpa == _currentEnv.pressureHpa &&
            e.temperatureC == _currentEnv.temperatureC) {
          return;
        }
        setState(() => _currentEnv = e);
      }),
      loc.anchorStream.listen((_) => mounted ? setState(() {}) : null),
      loc.deviceSecurityStream.listen((res) {
        if (mounted) _applyDeviceSecurityResult(res);
      }),
    ]);

    _syncHardwareSensors();
    unawaited(loc.startPositionStreamIfPermitted());
    _onboardingTimer = Timer(
      const Duration(milliseconds: 1100),
      _maybeShowFirstRunOnboarding,
    );
  }

  Future<void> _maybeShowFirstRunOnboarding() async {
    if (!mounted || _onboardingChecked) return;
    if (context.findAncestorWidgetOfExactType<FulookIntroOverlay>() == null) {
      return;
    }
    if (FulookIntroOverlay.isCurrentlyShowing || !_startupPermissionsDone) {
      _onboardingTimer?.cancel();
      _onboardingTimer = Timer(
        const Duration(milliseconds: 400),
        _maybeShowFirstRunOnboarding,
      );
      return;
    }
    if (!SettingsController.instance.isLoaded) {
      await SettingsController.instance.load();
    }
    if (!mounted || _onboardingChecked) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true) ||
        _isRecordingVideo ||
        _isComparePickingActive) {
      return;
    }
    _onboardingChecked = true;
    if (SettingsController.instance.settings.hasSeenOnboarding) return;
    await SettingsController.instance.setHasSeenOnboarding(true);
    if (!mounted) return;
    _showCoachMarks();
  }

  void _showCoachMarks() {
    if (_coachMarksEntry != null) return;
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    late final OverlayEntry entry;
    void close() {
      if (_coachMarksEntry == entry) {
        entry.remove();
        _coachMarksEntry = null;
      }
    }

    entry = OverlayEntry(
      builder: (_) => SizedBox.expand(
        child: FulookCoachMarksOverlay(
          steps: [
            CoachMarkStep(
              targetKey: _coachModeKey,
              title: AppStrings.t('Chế độ chụp', 'Capture Modes'),
              description: AppStrings.t('Chuyển giữa Ảnh, Video, Scan và Trước–Sau.', 'Switch between Photo, Video, Scan, and Before–After.'),
            ),
            CoachMarkStep(
              targetKey: _coachZoomKey,
              title: AppStrings.t('Zoom & ống kính', 'Zoom & Lenses'),
              description: AppStrings.t('Vuốt hoặc chạm để zoom và đổi ống kính.', 'Swipe or tap to zoom and switch lenses.'),
            ),
            CoachMarkStep(
              targetKey: _coachShutterKey,
              title: AppStrings.t('Nút chụp', 'Shutter'),
              description: AppStrings.t('Chạm để chụp ảnh hoặc quay video.', 'Tap to take a photo or record video.'),
            ),
            CoachMarkStep(
              targetKey: _coachGalleryKey,
              title: AppStrings.t('Thư viện', 'Gallery'),
              description: AppStrings.t('Xem lại ảnh/video vừa chụp, lọc theo dự án và bản đồ.', 'Review recent captures, project folders, and map.'),
            ),
          ],
          onFinish: close,
        ),
      ),
    );
    _coachMarksEntry = entry;
    overlay.insert(entry);
  }

  void _syncHardwareSensors() {
    if (_isAppPaused || _isRoutePaused) return;
    final loc = LocationService.instance;
    final s = SettingsController.instance.settings;
    loc.startCompass();
    loc.startGnssMonitoring();
    s.showLevel ? loc.startLevelMonitoring() : loc.stopLevelMonitoring();
    if (s.showSensorData) {
      final justEnabled = !_wasSensorDataEnabled;
      _wasSensorDataEnabled = true;
      loc.startEnvironmentMonitoring(force: justEnabled);
      if (justEnabled || !loc.currentEnvironment.hasData) {
        unawaited(loc.refreshEnvironmentNow(forceWeather: justEnabled));
      }
    } else {
      _wasSensorDataEnabled = false;
      loc.stopEnvironmentMonitoring();
    }
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    final nextAspect = SettingsController.instance.settings.aspectRatio;
    if (_lastAspectRatio != null &&
        _lastAspectRatio != nextAspect &&
        _aspectTargetGeo != null) {
      final tNow = _aspectAnim.isAnimating ? _aspectCurve.value : 1.0;
      final canLerpFromPrev = _aspectFromGeo != null &&
          _aspectFromGeo!.screenW == _aspectTargetGeo!.screenW &&
          _aspectFromGeo!.screenH == _aspectTargetGeo!.screenH;
      _aspectFromGeo = canLerpFromPrev
          ? _CameraGeometry.lerp(_aspectFromGeo!, _aspectTargetGeo!, tNow)
          : _aspectTargetGeo;
      _aspectAnim.forward(from: 0.0);
    }
    _lastAspectRatio = nextAspect;
    _syncDualPreviewLiveState();
    _syncHardwareSensors();
    unawaited(_syncVolumeShutter());

    final curSettings = SettingsController.instance.settings;
    final nextQuality =
        SettingsController.instance.clampVideoQuality(curSettings.videoQuality);
    final videoQualityChanged =
        _activeVideoQuality != null && nextQuality != _activeVideoQuality;
    final videoFpsChanged =
        _activeVideoFps != null && curSettings.videoFps != _activeVideoFps;
    final videoEisChanged = _activeVideoStabilization != null &&
        curSettings.videoStabilization != _activeVideoStabilization;
    if (!_useNativeAndroidCamera &&
        _cameraMode == CameraMode.video &&
        videoEisChanged &&
        !videoQualityChanged &&
        !videoFpsChanged &&
        !_isRecordingVideo &&
        _controller != null &&
        _isCameraInitialized) {
      _activeVideoStabilization = curSettings.videoStabilization;
      unawaited(
        _quietly(
          () => _controller!.setVideoStabilizationMode(
            curSettings.videoStabilization
                ? VideoStabilizationMode.level1
                : VideoStabilizationMode.off,
            allowFallback: true,
          ),
        ),
      );
    }
    final videoConfigChanged = _useNativeAndroidCamera
        ? (videoFpsChanged || videoEisChanged)
        : videoFpsChanged;
    if (_cameraMode == CameraMode.video &&
        (videoQualityChanged || videoConfigChanged) &&
        !_isRecordingVideo &&
        !_isDemoMode &&
        !_isAppPaused &&
        !_isInitializingCamera &&
        _cameras.isNotEmpty) {
      _pendingLensSwitchZoom = _currentZoomLevel;
      unawaited(_setupCameraController(
        _cameras[_selectedCameraIndex],
        softReinit: true,
      ));
    }
    setState(() {});
  }

  bool _checkedVideoDraftRecovery = false;

  Future<void> _consumeLaunchShortcutMode() async {
    try {
      final mode = await _cameraLensCh.invokeMethod<String>('consumeLaunchMode');
      if (mounted && mode != null && mode.isNotEmpty) {
        _applyLaunchShortcutMode(mode);
      }
    } catch (_) {}
  }

  void _applyLaunchShortcutMode(String? mode) {
    if (!mounted || _isRecordingVideo || _isCapturing) return;
    final target = switch (mode) {
      'photo' => CameraMode.photo,
      'video' => CameraMode.video,
      'scan' => CameraMode.scan,
      _ => null,
    };
    if (target != null && target != _cameraMode) {
      unawaited(_switchCameraMode(target));
    }
  }

  Future<void> _loadMediaSummary() async {
    if (!_checkedVideoDraftRecovery) {
      _checkedVideoDraftRecovery = true;
      unawaited(StorageService.instance.cleanupStaleTempFiles());
      unawaited(_recoverPendingCapturesIfNeeded());
      unawaited(
        StorageService.instance.recoverPendingVideoDraftIfNeeded().then((file) {
          if (file != null && mounted) {
            _showMicroToast(AppStrings.t('Đã khôi phục video bị ngắt cùng thông số gốc', 'Recovered interrupted video with original metadata'));
            unawaited(_loadMediaSummary());
          }
        }).catchError((_) {}),
      );
    }
    try {
      final files = await StorageService.instance.getSavedPhotos();
      String? latestAny;
      String? latestPhoto;
      for (final f in files) {
        latestAny ??= f.path;
        if (!StorageService.isVideoFile(f)) {
          latestPhoto = f.path;
          break;
        }
      }
      final validThumb = latestAny != null && await File(latestAny).exists();
      final validPhoto =
          latestPhoto != null && await File(latestPhoto).exists();
      final validGhost =
          _ghostPhotoPath != null && await File(_ghostPhotoPath!).exists();
      if (mounted) {
        setState(() {
          _latestThumbnailPath = validThumb ? latestAny : null;
          _hasValidThumbnail = validThumb;
          _latestPhotoOnlyPath = validPhoto ? latestPhoto : null;
          if (!validGhost) _ghostPhotoPath = null;
        });
      }
    } catch (e) {
      debugPrint('Media summary error: $e');
    }
  }

  Future<void> _waitForIntroOverlayToFinish() async {
    if (!mounted) return;
    if (context.findAncestorWidgetOfExactType<FulookIntroOverlay>() == null) {
      return;
    }
    const maxAttempts = 40; // ~4.8s safety cap
    for (int i = 0; i < maxAttempts && mounted; i++) {
      if (!FulookIntroOverlay.isCurrentlyShowing) return;
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
  }

  Future<void> _bootstrapPermissionsAndInit() async {
    bool cameraAlreadyGranted = false;
    try {
      cameraAlreadyGranted = await Permission.camera.isGranted;
    } catch (_) {}
    if (!mounted) return;

    if (cameraAlreadyGranted) {
      // Returning user: warm up camera & passive GPS immediately behind the
      // launch intro for 0ms perceived boot, then run any retry permission
      // prompts strictly after the intro finishes.
      _initServices();
      final camFuture = _initCameras();
      await _waitForIntroOverlayToFinish();
      if (!mounted) return;
      try {
        await PermissionCoordinator.instance.requestStartupPermissions(context);
      } catch (_) {}
      _startupPermissionsDone = true;
      if (mounted) {
        unawaited(LocationService.instance.startPositionStreamIfPermitted());
      }
      await camFuture;
      return;
    }

    // First-time user: let the branded launch intro finish before showing OS
    // permission dialogs so system popups never slam over the intro video.
    await _waitForIntroOverlayToFinish();
    if (!mounted) return;
    try {
      await PermissionCoordinator.instance.requestStartupPermissions(context);
    } catch (_) {}
    _startupPermissionsDone = true;
    if (!mounted) return;
    _initServices();
    await _initCameras();
  }

  Future<void> _initCameras() async {
    if (_isFindingCameras || _isAppPaused) return;
    _isFindingCameras = true;
    try {
      final camStatus = await Permission.camera.request();
      if (!camStatus.isGranted) {
        if (mounted) {
          setState(() {
            _isCameraPermissionDenied = true;
            _cameraErrorMessage = AppStrings.t(
              'Cần quyền máy ảnh để xem trước và chụp ảnh.',
              'Camera permission is required to preview and take photos.',
            );
          });
        }
        return;
      }
      _isCameraPermissionDenied = false;
      final cameras =
          await availableCameras().timeout(const Duration(seconds: 6));
      if (!mounted) return;
      if (cameras.isEmpty) {
        setState(() => _cameraErrorMessage = AppStrings.t('Không tìm thấy máy ảnh.', 'No camera found.'));
        return;
      }
      _cameras = List<CameraDescription>.from(cameras);
      await Future.wait([
        _detectBackCameraLenses(_cameras)
            .timeout(const Duration(seconds: 4))
            .catchError((_) {}),
        SettingsController.instance.probeHardwareVideoCapabilitiesIfNeeded(),
        SettingsController.instance
            .getHardwareFlashCapabilities()
            .then((caps) => _flashCapabilities = caps)
            .catchError((_) => <String, bool>{}),
      ]);
      if (!mounted || _isAppPaused) return;
      final backIdx = _mainBackCameraIndex ??
          _cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.back);
      _selectedCameraIndex = backIdx != -1 ? backIdx : 0;
      await _setupCameraController(_cameras[_selectedCameraIndex]);
    } catch (e) {
      if (mounted) {
        setState(
          () => _cameraErrorMessage = FulookFeedback.friendlyError(
            e,
            fallback: AppStrings.t('Không thể truy cập máy ảnh. Vui lòng kiểm tra quyền trong Cài đặt.', 'Unable to access camera. Please check permissions in Settings.'),
          ),
        );
      }
    } finally {
      _isFindingCameras = false;
    }
  }

  Future<void> _detectBackCameraLenses(List<CameraDescription> cameras) async {
    final backIndices = <int>[
      for (int i = 0; i < cameras.length; i++)
        if (cameras[i].lensDirection == CameraLensDirection.back) i,
    ];
    final frontIdx =
        cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.front);
    _frontCameraIndex = frontIdx != -1 ? frontIdx : null;
    _mainBackCameraIndex = backIndices.isNotEmpty ? backIndices.first : null;
    _ultrawideBackCameraIndex = null;
    _ultrawideZoomRatio = 0.5;

    if (backIndices.isEmpty) return;

    // iOS / AVFoundation exposes lensType directly on CameraDescription
    // (CameraLensType.wide / CameraLensType.ultraWide / CameraLensType.telephoto).
    if (!_isAndroid) {
      final wideIdx = backIndices.cast<int?>().firstWhere(
            (i) => cameras[i!].lensType == CameraLensType.wide,
            orElse: () => null,
          );
      if (wideIdx != null) {
        _mainBackCameraIndex = wideIdx;
      }
      final uwIdx = backIndices.cast<int?>().firstWhere(
            (i) =>
                i != _mainBackCameraIndex &&
                (cameras[i!].lensType == CameraLensType.ultraWide ||
                    cameras[i].name.toLowerCase().contains('ultrawide') ||
                    cameras[i].name.toLowerCase().contains('ultra_wide')),
            orElse: () => null,
          );
      if (uwIdx != null) {
        _ultrawideBackCameraIndex = uwIdx;
        _ultrawideZoomRatio = 0.5;
      }
      return;
    }

    final signature = cameras.map((c) => c.name).join(',');
    try {
      final prefs = await SharedPreferences.getInstance();
      // Purge legacy v1/v2/v3 cache keys that could lock in a stale missing-0.5x probe.
      if (prefs.containsKey('fulook_uw_blocked_sig_v1') ||
          prefs.containsKey('fulook_lens_sig_v2') ||
          prefs.containsKey('fulook_lens_sig_v3')) {
        await prefs.remove('fulook_uw_blocked_sig_v1');
        await prefs.remove('fulook_uw_blocked_fp_v1');
        await prefs.remove('fulook_lens_sig_v2');
        await prefs.remove('fulook_lens_fp_v2');
        await prefs.remove('fulook_lens_main_v2');
        await prefs.remove('fulook_lens_uw_v2');
        await prefs.remove('fulook_lens_uw_ratio_v2');
        await prefs.remove('fulook_lens_native_min_v2');
        await prefs.remove('fulook_lens_sig_v3');
        await prefs.remove('fulook_lens_fp_v3');
        await prefs.remove('fulook_lens_main_id_v3');
        await prefs.remove('fulook_lens_uw_id_v3');
        await prefs.remove('fulook_lens_uw_orient_v3');
        await prefs.remove('fulook_lens_uw_ratio_v3');
        await prefs.remove('fulook_lens_native_min_v3');
      }
      final cachedSig = prefs.getString('fulook_lens_sig_v4');
      final cachedFp = prefs.getString('fulook_lens_fp_v4');
      if (cachedSig == signature && cachedFp != null && cachedFp.isNotEmpty) {
        final cachedMainId = prefs.getString('fulook_lens_main_id_v4');
        final cachedMainOrient = prefs.getInt('fulook_lens_main_orient_v4') ?? 90;
        final cachedUwId = prefs.getString('fulook_lens_uw_id_v4');
        final cachedUwOrient = prefs.getInt('fulook_lens_uw_orient_v4') ?? 90;
        final cachedUwRatio = prefs.getDouble('fulook_lens_uw_ratio_v4');
        final cachedNativeMin = prefs.getDouble('fulook_lens_native_min_v4');
        final hasCachedUltrawide =
            (cachedUwId != null && cachedUwId.isNotEmpty) ||
            (cachedNativeMin != null &&
                cachedNativeMin.isFinite &&
                cachedNativeMin > 0.1 &&
                cachedNativeMin < 0.98);
        // Only fast-path from cache when ultrawide was already discovered;
        // never permanently lock a device into "no 0.5x" from an old cache entry.
        if (hasCachedUltrawide && cachedMainId != null && cachedMainId.isNotEmpty) {
          var cachedMain = cameras.indexWhere((c) => c.name == cachedMainId);
          if (cachedMain == -1 && _useNativeAndroidCamera) {
            cameras.add(
              CameraDescription(
                name: cachedMainId,
                lensDirection: CameraLensDirection.back,
                sensorOrientation: cachedMainOrient,
                lensType: CameraLensType.wide,
              ),
            );
            cachedMain = cameras.length - 1;
          }
          if (cachedMain >= 0 && cachedMain < cameras.length) {
            _mainBackCameraIndex = cachedMain;
            if (cachedUwId != null &&
                cachedUwId.isNotEmpty &&
                cachedUwId != cachedMainId) {
              var uwIdx = cameras.indexWhere((c) => c.name == cachedUwId);
              if (uwIdx == -1 && _useNativeAndroidCamera) {
                cameras.add(
                  CameraDescription(
                    name: cachedUwId,
                    lensDirection: CameraLensDirection.back,
                    sensorOrientation: cachedUwOrient,
                    lensType: CameraLensType.ultraWide,
                  ),
                );
                uwIdx = cameras.length - 1;
              }
              if (uwIdx >= 0 && uwIdx != cachedMain) {
                _ultrawideBackCameraIndex = uwIdx;
                if (cachedUwRatio != null && cachedUwRatio > 0) {
                  _ultrawideZoomRatio = cachedUwRatio;
                }
              }
            }
            if (cachedNativeMin != null &&
                cachedNativeMin.isFinite &&
                cachedNativeMin > 0.1 &&
                cachedNativeMin < 0.98) {
              _mainBackMinZoom = math.min(_mainBackMinZoom, cachedNativeMin);
              _ultrawideZoomRatio = cachedNativeMin <= 0.65 ? 0.5 : 0.6;
            }
            return;
          }
        }
      }
    } catch (_) {}

    try {
      final raw = await _cameraLensCh
          .invokeMapMethod<String, dynamic>('getBackCameraFocalSpecs')
          .timeout(const Duration(milliseconds: 3500));
      if (raw == null || raw.isEmpty) return;

      final currentFp = (raw['__buildFingerprint'] as String?) ?? '';
      final recommendedMainId =
          (raw['__recommendedMainId'] as String?)?.trim() ?? '';
      final recommendedUwId =
          (raw['__recommendedUltrawideId'] as String?)?.trim() ?? '';
      final bindableSet = <String>{};
      final rawBindable = raw['__cameraXBindableIds'];
      if (rawBindable is List) {
        for (final item in rawBindable) {
          final idStr = item?.toString().trim() ?? '';
          if (idStr.isNotEmpty) bindableSet.add(idStr);
        }
      }
      bool isBindableId(String id) =>
          bindableSet.isEmpty || bindableSet.contains(id);

      final backOrientations = <String, int>{};
      final rawOrient = raw['__backOrientations'];
      if (rawOrient is Map) {
        rawOrient.forEach((k, v) {
          if (k is String && v is num) {
            backOrientations[k] = v.toInt();
          }
        });
      }

      // If Android native selected a bindable Logical Multi-Camera (e.g. ID "2" or "4"
      // with minZoom 0.5x) that Flutter's availableCameras() omitted, append it so our
      // native CameraX view binds that exact logical camera as main.
      if (_useNativeAndroidCamera &&
          recommendedMainId.isNotEmpty &&
          isBindableId(recommendedMainId) &&
          !cameras.any((c) => c.name == recommendedMainId)) {
        cameras.add(
          CameraDescription(
            name: recommendedMainId,
            lensDirection: CameraLensDirection.back,
            sensorOrientation: backOrientations[recommendedMainId] ?? 90,
            lensType: CameraLensType.wide,
          ),
        );
        backIndices.add(cameras.length - 1);
      }

      // Collect specs for cameras now in the cameras list
      final specs = <(int idx, double eqMm)>[];
      final seenCameraIds = <String>{};
      for (final idx in backIndices) {
        final camId = cameras[idx].name;
        seenCameraIds.add(camId);
        final v = raw[camId];
        if (v is num && v.toDouble().isFinite && v.toDouble() > 0) {
          specs.add((idx, v.toDouble()));
        }
      }

      // Also inspect usable back cameras returned by Android CameraManager.cameraIdList
      // that Flutter's availableCameras() may have omitted; our native CameraX view can bind them directly.
      final extraBackSpecs = <(String id, double eqMm)>[];
      if (_useNativeAndroidCamera) {
        raw.forEach((key, value) {
          if (key.startsWith('__') || seenCameraIds.contains(key)) return;
          if (!isBindableId(key)) return;
          if (value is num && value.toDouble().isFinite && value.toDouble() > 0) {
            extraBackSpecs.add((key, value.toDouble()));
          }
        });
      }

      final nativeMin = (raw['__nativeMinZoom'] as num?)?.toDouble();
      if (nativeMin != null &&
          nativeMin.isFinite &&
          nativeMin > 0.1 &&
          nativeMin < 0.98) {
        _mainBackMinZoom = math.min(_mainBackMinZoom, nativeMin);
        _ultrawideZoomRatio = nativeMin <= 0.65 ? 0.5 : 0.6;
      }

      if (specs.isNotEmpty) {
        var mainEntry = specs.first;
        final recIdx = recommendedMainId.isEmpty
            ? -1
            : specs.indexWhere((e) => cameras[e.$1].name == recommendedMainId);
        if (recIdx >= 0) {
          mainEntry = specs[recIdx];
        } else {
          double bestMainDist = (mainEntry.$2 - 25.0).abs();
          for (final entry in specs) {
            final d = (entry.$2 - 25.0).abs();
            if (entry.$2 >= 20.0 &&
                entry.$2 <= 35.0 &&
                (mainEntry.$2 < 20.0 || d < bestMainDist)) {
              mainEntry = entry;
              bestMainDist = d;
            }
          }
        }
        _mainBackCameraIndex = mainEntry.$1;
        final mainCamId = cameras[mainEntry.$1].name;

        (int, double)? widestEntry;
        // 1. Prefer the native-verified, non-macro, CameraX-bindable ultrawide ID when available.
        if (recommendedUwId.isNotEmpty &&
            recommendedUwId != mainCamId &&
            isBindableId(recommendedUwId)) {
          final existingIdx = cameras.indexWhere((c) => c.name == recommendedUwId);
          final recEq = (raw[recommendedUwId] as num?)?.toDouble() ??
              (mainEntry.$2 * 0.55);
          if (existingIdx >= 0 && existingIdx != mainEntry.$1) {
            widestEntry = (existingIdx, recEq);
          } else if (_useNativeAndroidCamera) {
            cameras.add(
              CameraDescription(
                name: recommendedUwId,
                lensDirection: CameraLensDirection.back,
                sensorOrientation: backOrientations[recommendedUwId] ?? 90,
                lensType: CameraLensType.ultraWide,
              ),
            );
            widestEntry = (cameras.length - 1, recEq);
          }
        }

        // 2. Fallback to widest focal-length candidate across specs & extraBackSpecs.
        if (widestEntry == null) {
          for (final entry in specs) {
            if (entry.$1 == mainEntry.$1) continue;
            if (!isBindableId(cameras[entry.$1].name)) continue;
            if (entry.$2 >= 4.0 && entry.$2 < mainEntry.$2 * 0.88) {
              if (widestEntry == null || entry.$2 < widestEntry.$2) {
                widestEntry = entry;
              }
            }
          }

          (String, double)? widestExtra;
          for (final extra in extraBackSpecs) {
            if (extra.$1 == mainCamId) continue;
            if (extra.$2 >= 4.0 && extra.$2 < mainEntry.$2 * 0.88) {
              if (widestExtra == null || extra.$2 < widestExtra.$2) {
                widestExtra = extra;
              }
            }
          }
          if (widestExtra != null &&
              (widestEntry == null || widestExtra.$2 < widestEntry.$2)) {
            final orient = backOrientations[widestExtra.$1] ?? 90;
            cameras.add(
              CameraDescription(
                name: widestExtra.$1,
                lensDirection: CameraLensDirection.back,
                sensorOrientation: orient,
                lensType: CameraLensType.ultraWide,
              ),
            );
            widestEntry = (cameras.length - 1, widestExtra.$2);
          }
        }

        if (widestEntry != null) {
          _ultrawideBackCameraIndex = widestEntry.$1;
          final rawRatio = (widestEntry.$2 / mainEntry.$2).clamp(0.4, 0.7);
          if (nativeMin == null || nativeMin >= 0.98) {
            _ultrawideZoomRatio = rawRatio <= 0.65 ? 0.5 : 0.6;
          }
        }

        // Only persist v4 cache when probe actually succeeded with valid specs.
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('fulook_lens_sig_v4', signature);
          if (currentFp.isNotEmpty) {
            await prefs.setString('fulook_lens_fp_v4', currentFp);
          }
          await prefs.setString(
            'fulook_lens_main_id_v4',
            cameras[mainEntry.$1].name,
          );
          await prefs.setInt(
            'fulook_lens_main_orient_v4',
            cameras[mainEntry.$1].sensorOrientation,
          );
          if (_ultrawideBackCameraIndex != null &&
              _ultrawideBackCameraIndex! < cameras.length) {
            final uwCam = cameras[_ultrawideBackCameraIndex!];
            await prefs.setString('fulook_lens_uw_id_v4', uwCam.name);
            await prefs.setInt(
              'fulook_lens_uw_orient_v4',
              uwCam.sensorOrientation,
            );
          } else {
            await prefs.remove('fulook_lens_uw_id_v4');
            await prefs.remove('fulook_lens_uw_orient_v4');
          }
          await prefs.setDouble('fulook_lens_uw_ratio_v4', _ultrawideZoomRatio);
          if (nativeMin != null &&
              nativeMin.isFinite &&
              nativeMin > 0.1 &&
              nativeMin < 0.98) {
            await prefs.setDouble('fulook_lens_native_min_v4', nativeMin);
          } else {
            await prefs.remove('fulook_lens_native_min_v4');
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  List<ResolutionPreset> _photoResolutionFallbacks() {
    return const [
      ResolutionPreset.max,
      ResolutionPreset.veryHigh,
      ResolutionPreset.high,
    ];
  }

  List<ResolutionPreset> _resolutionFallbacks(VideoQualityPreset q) {
    return switch (q) {
      VideoQualityPreset.uhd4k => const [
          ResolutionPreset.ultraHigh,
          ResolutionPreset.veryHigh,
          ResolutionPreset.high,
          ResolutionPreset.medium,
        ],
      VideoQualityPreset.fhd1080 => const [
          ResolutionPreset.veryHigh,
          ResolutionPreset.high,
          ResolutionPreset.medium,
        ],
      VideoQualityPreset.hd720 => const [
          ResolutionPreset.high,
          ResolutionPreset.medium,
        ],
    };
  }

  Future<void> _setupCameraController(
    CameraDescription desc, {
    bool? forceEnableAudio,
    bool isLensSwitch = false,
    bool softReinit = false,
  }) async {
    if (_isAppPaused) return;
    if (_isInitializingCamera) {
      // Never silently drop a request: replay it once the in-flight init ends.
      _reinitRequested = true;
      return;
    }
    _isInitializingCamera = true;
    _isSwitchingLens = isLensSwitch;
    _pendingZoomTarget = null;
    _isSettingZoom = false;
    _cancelNativeZoomAnimation(notifyNative: false);
    _pendingExposureOffset = null;
    _isApplyingExposure = false;
    _lastLockedCaptureOrientation = null;
    _hasCustomTapFocusPoint = false;

    if (isLensSwitch) {
      unawaited(SettingsController.instance.setActiveCameraId(desc.name));
    } else {
      await SettingsController.instance.setActiveCameraId(desc.name);
    }
    final isVideoMode = _cameraMode == CameraMode.video;
    final initSettings = SettingsController.instance.settings;
    var targetQuality =
        SettingsController.instance.clampVideoQuality(initSettings.videoQuality);
    if (_isUltrawideLensActive && targetQuality == VideoQualityPreset.uhd4k) {
      targetQuality = VideoQualityPreset.fhd1080;
    }
    _activeVideoQuality = targetQuality;
    _activeVideoFps = initSettings.videoFps;
    _activeVideoStabilization = initSettings.videoStabilization;

    _deferredPauseDisposeTimer?.cancel();
    _deferredPauseDisposeTimer = null;
    _deferredUpdateTimer?.cancel();
    _deferredUpdateTimer = null;
    final deferred = _pausedDeferredController;
    _pausedDeferredController = null;
    if (deferred != null) {
      deferred.removeListener(_onCameraControllerChanged);
      unawaited(_quietly(() => deferred.dispose()));
    }
    try {
      final prev = _controller;
      final bool wasInitialized = _isCameraInitialized;
      final bool useSoft =
          softReinit || isLensSwitch || !_isInitialColdBoot || prev != null;
      _isSoftReinitializing = useSoft;
      if (useSoft && prev != null && wasInitialized && mounted) {
        try {
          final boundary = _previewFreezeKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
          if (boundary != null && boundary.attached) {
            final snap = await boundary
                .toImage(pixelRatio: 0.35)
                .timeout(const Duration(milliseconds: 80));
            _lensSwitchFreezeImage?.dispose();
            _lensSwitchFreezeImage = snap;
          }
        } catch (_) {}
      }
      _controller = null;
      if (!(_useNativeAndroidCamera && isLensSwitch)) {
        if (mounted) {
          setState(() {
            _isCameraInitialized = false;
            _isCameraBusy = true;
          });
        }
      }
      prev?.removeListener(_onCameraControllerChanged);
      if (prev != null && _currentFlashMode == FlashMode.torch) {
        await _quietly(() => prev.setFlashMode(FlashMode.off));
      }
      bool enableAudio = isVideoMode
          ? (!_isVideoAudioMuted &&
              (forceEnableAudio ?? (_cachedMicGranted ?? false)))
          : (_isAndroid ? (forceEnableAudio ?? (_cachedMicGranted ?? false)) : false);
      Future<bool>? micCheckFuture;
      if (isVideoMode &&
          !_isVideoAudioMuted &&
          forceEnableAudio == null &&
          _cachedMicGranted == null) {
        micCheckFuture = Permission.microphone.isGranted.catchError((_) => false);
      }
      await prev?.dispose();
      if (micCheckFuture != null) {
        final granted = await micCheckFuture;
        _cachedMicGranted = granted;
        enableAudio = granted && !_isVideoAudioMuted;
      }
      if (prev != null && _isAndroid) {
        await Future<void>.delayed(
          Duration(milliseconds: isLensSwitch ? 20 : 80),
        );
      }
      if (!mounted || _isAppPaused) return;

      if (_useNativeAndroidCamera) {
        if (!_nativeViewCreatedCompleter.isCompleted) {
          await _nativeViewCreatedCompleter.future
              .timeout(const Duration(seconds: 4));
        }
        final curSettings = SettingsController.instance.settings;
        _activeVideoFps = curSettings.videoFps;
        _activeVideoStabilization = curSettings.videoStabilization;
        final initialBindZoom = _isUltrawideLensActive
            ? ((_pendingLensSwitchZoom ?? _ultrawideZoomRatio) /
                    math.max(0.2, _ultrawideZoomRatio))
                .clamp(1.0, 4.0)
            : (_pendingLensSwitchZoom ?? 1.0);
        final bind = await NativeCameraService.instance.bindCamera(
          cameraId: desc.name,
          isVideoMode: isVideoMode,
          quality: targetQuality.name,
          photoQuality: curSettings.photoQuality.name,
          videoFps: curSettings.videoFps,
          videoStabilization: curSettings.videoStabilization,
          initialZoom: initialBindZoom,
        );
        if (bind == null) {
          throw StateError('Native camera bind returned null');
        }
        if (!mounted || _isAppPaused) {
          unawaited(NativeCameraService.instance.unbindAll());
          return;
        }
        _nativePreviewSize = Size(
          bind.previewWidth.toDouble(),
          bind.previewHeight.toDouble(),
        );
        _nativeMinEvIndex = bind.minEvIndex;
        _nativeMaxEvIndex = bind.maxEvIndex;
        _nativeEvStep = bind.evStep > 0 ? bind.evStep : 0.33;
        _minExposureOffset = _nativeMinEvIndex * _nativeEvStep;
        _maxExposureOffset = _nativeMaxEvIndex * _nativeEvStep;
        _evValue = 0.0;
        _minZoomLevel = bind.minZoom.isFinite && bind.minZoom > 0 ? bind.minZoom : 1.0;
        _maxZoomLevel = bind.maxZoom.isFinite && bind.maxZoom > _minZoomLevel
            ? bind.maxZoom
            : _minZoomLevel;
        if (_selectedCameraIndex == _mainBackCameraIndex) {
          if (!isVideoMode) {
            _mainBackMinZoom = _minZoomLevel;
          } else if (_minZoomLevel < _mainBackMinZoom) {
            _mainBackMinZoom = _minZoomLevel;
          }
          _mainBackMaxZoom = _maxZoomLevel;
        }
        final desiredLogical = _pendingLensSwitchZoom;
        _pendingLensSwitchZoom = null;
        if (desiredLogical != null) {
          _currentZoomLevel = desiredLogical.clamp(_dialMinZoom, _dialMaxZoom);
        } else {
          _currentZoomLevel = 1.0.clamp(_minZoomLevel, _maxZoomLevel);
        }
        _zoomNotifier.value = _currentZoomLevel;
        final initHw = _hardwareZoomFor(_currentZoomLevel);
        _lastSentHwZoom = initHw;
        _committedHwZoomNotifier.value = initHw;
        if ((bind.appliedZoom - initHw).abs() > 0.002) {
          NativeCameraService.instance.setZoomRatio(initHw, force: true);
        }
        await NativeCameraService.instance.setFlashMode(_currentFlashMode.name);
        if (!mounted || _isAppPaused) return;
        NativeCameraService.instance.onNativeZoomChanged = _onNativeZoomChanged;
        NativeCameraService.instance.onZoomRangeChanged =
            _onNativeZoomRangeChanged;
        NativeCameraService.instance.onVideoRecordingError =
            _onNativeVideoRecordingError;

        final staleFreeze = _lensSwitchFreezeImage;
        _lensSwitchFreezeImage = null;
        setState(() {
          _controller = null;
          _cameraInitializedAt = DateTime.now();
          _isCameraInitialized = true;
          _isInitialColdBoot = false;
          _isSoftReinitializing = false;
          _isCameraBusy = false;
          _cameraErrorMessage = null;
        });
        if (staleFreeze != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            staleFreeze.dispose();
          });
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          AdService.instance.markCameraReadyForAds();
        });
        return;
      }

      CameraController? initialized;
      ResolutionPreset? appliedPreset;
      Object? lastErr;
      final curVidSettings = SettingsController.instance.settings;
      _activeVideoFps = curVidSettings.videoFps;
      _activeVideoStabilization = curVidSettings.videoStabilization;
      final bool wants60Fps = isVideoMode && curVidSettings.videoFps == 60;
      final int? explicitBitrate = wants60Fps
          ? (targetQuality == VideoQualityPreset.uhd4k ? 35000000 : 16000000)
          : null;
      final presets = isVideoMode
          ? ((_isUltrawideLensActive && !Platform.isIOS)
              ? const [ResolutionPreset.high, ResolutionPreset.medium]
              : _resolutionFallbacks(targetQuality))
          : _photoResolutionFallbacks();
      for (final preset in presets) {
        final fpsAttempts = wants60Fps ? const <int?>[60, null] : const <int?>[null];
        for (final fpsArg in fpsAttempts) {
          final candidate = CameraController(
            desc,
            preset,
            enableAudio: enableAudio,
            fps: fpsArg,
            videoBitrate: fpsArg == 60 ? explicitBitrate : null,
          );
          try {
            await candidate.initialize().timeout(const Duration(seconds: 4));
            initialized = candidate;
            appliedPreset = preset;
            break;
          } catch (e) {
            lastErr = e;
            await _quietly(() => candidate.dispose());
          }
        }
        if (initialized != null) break;
      }

      if (initialized == null && enableAudio) {
        final fallback = CameraController(
          desc,
          ResolutionPreset.medium,
          enableAudio: false,
        );
        try {
          await fallback.initialize();
          initialized = fallback;
          appliedPreset = ResolutionPreset.medium;
        } catch (e) {
          lastErr = e;
          await _quietly(() => fallback.dispose());
        }
      }

      if (initialized == null) {
        throw lastErr ?? StateError('Camera initialization failed');
      }
      _activeAppliedPreset = appliedPreset;

      // Enforce actual hardware resolution ceiling only when probing in Video mode
      // so high-res Photo preset fallbacks never falsely downgrade videoQuality.
      if (isVideoMode) {
        int? ceilingShortPx;
        if (appliedPreset != null && appliedPreset != presets.first) {
          ceilingShortPx = switch (appliedPreset) {
            ResolutionPreset.veryHigh => 1080,
            _ => 720,
          };
        }
        if (ceilingShortPx != null && ceilingShortPx > 0) {
          final clamped = await SettingsController.instance
              .recordObservedVideoCeiling(
            cameraId: desc.name,
            attemptedQuality: targetQuality,
            actualShortPx: ceilingShortPx,
          );
          if (clamped != null && clamped != targetQuality) {
            _activeVideoQuality = clamped;
            if (mounted) {
              _showMicroToast(
                AppStrings.t('Camera chỉ hỗ trợ tối đa ${clamped.displayName}', 'Camera supports up to ${clamped.displayName}'),
              );
            }
          }
        }
      }

      if (!mounted || _isAppPaused) {
        await initialized.dispose();
        return;
      }

      initialized.addListener(_onCameraControllerChanged);
      final isBack = desc.lensDirection == CameraLensDirection.back;
      final hwFlash = _flashCapabilities[desc.name] ?? isBack;
      final targetFlash = hwFlash ? _currentFlashMode : FlashMode.off;

      double minExp = 0.0;
      double maxExp = 0.0;
      double minZ = 1.0;
      double maxZ = 1.0;

      await Future.wait<void>([
        _quietly(() => initialized!.setFocusMode(FocusMode.auto)),
        _quietly(() => initialized!.setFocusPoint(null)),
        _quietly(() => initialized!.setExposureMode(ExposureMode.auto)),
        initialized.getMinExposureOffset().then((v) {
          minExp = v;
        }).catchError((_) {}),
        initialized.getMaxExposureOffset().then((v) {
          maxExp = v;
        }).catchError((_) {}),
        initialized.setFlashMode(targetFlash).catchError((_) async {
          _currentFlashMode = FlashMode.off;
          await _quietly(() => initialized!.setFlashMode(FlashMode.off));
        }),
        initialized.getMinZoomLevel().then((v) {
          minZ = v;
        }).catchError((_) {}),
        initialized.getMaxZoomLevel().then((v) {
          maxZ = v;
        }).catchError((_) {}),
        if (!_isAndroid)
          _quietly(() async {
            await initialized!.lockCaptureOrientation(
              DeviceOrientation.portraitUp,
            );
            _lastLockedCaptureOrientation = DeviceOrientation.portraitUp;
          }),
        if (isVideoMode)
          _quietly(
            () => initialized!.setVideoStabilizationMode(
              SettingsController.instance.settings.videoStabilization
                  ? VideoStabilizationMode.level1
                  : VideoStabilizationMode.off,
              allowFallback: true,
            ),
          ),
        if (isVideoMode && enableAudio && !_isAndroid)
          _quietly(() => initialized!.prepareForVideoRecording()),
      ]);

      _minExposureOffset = minExp.isFinite ? minExp : 0.0;
      _maxExposureOffset = (maxExp.isFinite && maxExp >= _minExposureOffset)
          ? maxExp
          : _minExposureOffset;
      _evValue = 0.0;

      _minZoomLevel = minZ.isFinite && minZ > 0 ? minZ : 1.0;
      final double rawMaxZoom =
          (maxZ.isFinite && maxZ > _minZoomLevel) ? maxZ : _minZoomLevel;
      // iOS maxAvailableVideoZoomFactor can report 135x-189x raw digital zoom;
      // cap to practical field range so pinch sensitivity & zoom pills stay crisp.
      _maxZoomLevel = !_isAndroid
          ? math.min(rawMaxZoom, _isFrontCameraActive ? 4.0 : 10.0)
          : rawMaxZoom;
      if (_selectedCameraIndex == _mainBackCameraIndex) {
        _mainBackMinZoom = _minZoomLevel;
        _mainBackMaxZoom = _maxZoomLevel;
      }
      final desiredLogical = _pendingLensSwitchZoom;
      _pendingLensSwitchZoom = null;
      if (desiredLogical != null) {
        _currentZoomLevel = desiredLogical.clamp(_dialMinZoom, _dialMaxZoom);
      } else {
        _currentZoomLevel = 1.0.clamp(_minZoomLevel, _maxZoomLevel);
      }
      _zoomNotifier.value = _currentZoomLevel;
      final initHw = _hardwareZoomFor(_currentZoomLevel);
      _lastSentHwZoom = initHw;
      _committedHwZoomNotifier.value = initHw;

      await Future.wait<void>([
        if (_maxExposureOffset > _minExposureOffset)
          _quietly(() => initialized!.setExposureOffset(0.0)),
        _quietly(() => initialized!.setZoomLevel(initHw)),
      ]);

      if (!mounted || _isAppPaused) {
        initialized.removeListener(_onCameraControllerChanged);
        await initialized.dispose();
        return;
      }
      final staleFreeze = _lensSwitchFreezeImage;
      _lensSwitchFreezeImage = null;
      setState(() {
        _controller = initialized;
        _cameraInitializedAt = DateTime.now();
        _isCameraInitialized = true;
        _isInitialColdBoot = false;
        _isSoftReinitializing = false;
        _isCameraBusy = false;
        _cameraErrorMessage = null;
      });
      if (staleFreeze != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          staleFreeze.dispose();
        });
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        AdService.instance.markCameraReadyForAds();
        if (mounted && !_isAppPaused) {
          unawaited(_syncVolumeShutter(keepScreenOn: true));
        }
      });
    } catch (e) {
      if (e is PlatformException && e.code == 'SUPERSEDED') {
        return;
      }
      if (isLensSwitch &&
          _selectedCameraIndex == _ultrawideBackCameraIndex &&
          _mainBackCameraIndex != null) {
        final mainIdx = _mainBackCameraIndex!;
        // Session-only fallback: never permanently ban ultrawide in SharedPreferences
        // on a single transient HAL error.
        if (mounted) {
          setState(() {
            _ultrawideBackCameraIndex = null;
            _selectedCameraIndex = mainIdx;
            _currentZoomLevel = 1.0;
            _pendingLensSwitchZoom = null;
            _zoomNotifier.value = 1.0;
            _committedHwZoomNotifier.value = 1.0;
            _controller = null;
            _isCameraInitialized = false;
            _isInitialColdBoot = false;
            _isSoftReinitializing = false;
            _isCameraBusy = false;
            _cameraErrorMessage = null;
          });
          _showMicroToast(
            AppStrings.t('Máy không hỗ trợ mở camera góc rộng cho ứng dụng ngoài', 'Device does not expose ultra-wide camera to third-party apps'),
          );
          Future<void>.microtask(() {
            if (mounted && !_isAppPaused) {
              unawaited(_ensureCameraReady());
            }
          });
        }
      } else if (mounted) {
        if (_nativeViewCreatedCompleter.isCompleted) {
          _nativeViewCreatedCompleter = Completer<void>();
        }
        setState(() {
          _controller = null;
          _isCameraInitialized = false;
          _isInitialColdBoot = false;
          _isSoftReinitializing = false;
          _isCameraBusy = false;
          _cameraErrorMessage = FulookFeedback.friendlyError(
            e,
            fallback: AppStrings.t('Không thể khởi tạo máy ảnh. Vui lòng thử lại.', 'Unable to initialize camera. Please try again.'),
          );
        });
      }
    } finally {
      _isInitializingCamera = false;
      _isSwitchingLens = false;
      _isSoftReinitializing = false;
      _isCameraBusy = false;
      if (mounted &&
          !_isAppPaused &&
          !_isDemoMode &&
          !_isRecordingVideo &&
          _cameras.isNotEmpty) {
        final latestSettings = SettingsController.instance.settings;
        final desiredQuality = SettingsController.instance
            .clampVideoQuality(latestSettings.videoQuality);
        final needsAudioReinit = _pendingAudioEnableAfterInit &&
            _cameraMode == CameraMode.video &&
            _controller != null &&
            !_controller!.enableAudio;
        final needsVideoQualityReinit = _cameraMode == CameraMode.video &&
            _activeVideoQuality != null &&
            desiredQuality != _activeVideoQuality;
        final needsNativeVideoConfigReinit = _cameraMode == CameraMode.video &&
            ((_activeVideoFps != null &&
                    latestSettings.videoFps != _activeVideoFps) ||
                (_useNativeAndroidCamera &&
                    _activeVideoStabilization != null &&
                    latestSettings.videoStabilization !=
                        _activeVideoStabilization));
        _pendingAudioEnableAfterInit = false;
        if (needsAudioReinit ||
            needsVideoQualityReinit ||
            needsNativeVideoConfigReinit) {
          if (_useNativeAndroidCamera) {
            _pendingLensSwitchZoom = _currentZoomLevel;
          }
          unawaited(_setupCameraController(
            _cameras[_selectedCameraIndex],
            forceEnableAudio: needsAudioReinit ? true : null,
            softReinit: true,
          ));
        }
      } else {
        _pendingAudioEnableAfterInit = false;
      }
      if (_reinitRequested) {
        _reinitRequested = false;
        if (mounted &&
            !_isAppPaused &&
            !_isDemoMode &&
            !_isRecordingVideo &&
            _cameras.isNotEmpty) {
          unawaited(
            _setupCameraController(
              _cameras[_selectedCameraIndex],
              softReinit: true,
            ),
          );
        }
      }
    }
  }

  bool _reinitRequested = false;
  bool _isEnsuringCamera = false;
  Timer? _previewWatchdog;
  int _watchdogDeferrals = 0;

  bool get _isPreviewHealthy {
    if (_useNativeAndroidCamera) {
      return _isCameraInitialized && _cameraErrorMessage == null;
    }
    final c = _controller;
    return c != null &&
        _isCameraInitialized &&
        c.value.isInitialized &&
        !c.value.hasError;
  }

  void _schedulePreviewWatchdog({
    Duration delay = const Duration(seconds: 2),
  }) {
    _previewWatchdog?.cancel();
    _previewWatchdog = Timer(delay, () {
      if (!mounted ||
          _isAppPaused ||
          _isRoutePaused ||
          _isDemoMode ||
          _isRecordingVideo) {
        return;
      }
      if (_isPreviewHealthy) {
        _watchdogDeferrals = 0;
        return;
      }
      if ((_isInitializingCamera || _isFindingCameras || _isEnsuringCamera) &&
          _watchdogDeferrals < 3) {
        _watchdogDeferrals++;
        _schedulePreviewWatchdog(delay: const Duration(seconds: 1));
        return;
      }
      _watchdogDeferrals = 0;
      // A guard stuck for several seconds is treated as dead.
      _isInitializingCamera = false;
      _isFindingCameras = false;
      unawaited(_ensureCameraReady());
    });
  }

  /// Robust (re)initialisation with up to 3 attempts and linear backoff.
  Future<void> _ensureCameraReady() async {
    if (_isEnsuringCamera) return;
    _isEnsuringCamera = true;
    try {
      for (var attempt = 0; attempt < 3; attempt++) {
        if (!mounted || _isAppPaused || _isDemoMode) return;
        try {
          if (!(await Permission.camera.status).isGranted) {
            if (mounted) {
              if (_nativeViewCreatedCompleter.isCompleted) {
                _nativeViewCreatedCompleter = Completer<void>();
              }
              setState(() {
                _isCameraInitialized = false;
                _isCameraBusy = false;
                _cameraErrorMessage = AppStrings.t(
                  'Quyền máy ảnh chưa được cấp. Vui lòng bật lại quyền máy ảnh.',
                  'Camera permission is disabled. Please grant camera access.',
                );
              });
            }
            return;
          }
        } catch (_) {}
        var waited = 0;
        while ((_isInitializingCamera || _isFindingCameras) && waited < 4000) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          waited += 100;
          if (!mounted) return;
        }
        if (_isInitializingCamera || _isFindingCameras) {
          _isInitializingCamera = false;
          _isFindingCameras = false;
        }
        if (!mounted || _isAppPaused) return;
        if (_isPreviewHealthy) return;
        if (_isAndroid && attempt == 0) {
          // Let the Activity surface attach after returning from background.
          await Future<void>.delayed(const Duration(milliseconds: 150));
          if (!mounted || _isAppPaused) return;
        }
        setState(() => _cameraErrorMessage = null);
        try {
          if (_cameras.isNotEmpty) {
            final idx = _selectedCameraIndex.clamp(0, _cameras.length - 1);
            await _setupCameraController(_cameras[idx]);
          } else {
            await _initCameras();
          }
        } catch (_) {}
        if (_isPreviewHealthy) return;
        await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
      }
    } finally {
      _isEnsuringCamera = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (!_isAppPaused) {
        _handleAppPaused();
      } else {
        unawaited(_syncVolumeShutter(forceEnabled: false, keepScreenOn: false));
      }
    } else if (state == AppLifecycleState.inactive) {
      unawaited(_syncVolumeShutter(forceEnabled: false, keepScreenOn: false));
      if (_externalCoordinator.isDualPreviewActive) {
        unawaited(
          _externalCoordinator.updateDualPreviewState(privacyBlanked: true),
        );
      }
    } else if (state == AppLifecycleState.resumed) {
      _handleAppResumed();
    }
  }

  Future<void> _handleAppPaused() {
    final op = _performAppPaused();
    _pauseFuture = op;
    return op.whenComplete(() {
      if (identical(_pauseFuture, op)) {
        _pauseFuture = null;
      }
    });
  }

  Future<void> _performAppPaused() async {
    _isAppPaused = true;
    _previewWatchdog?.cancel();
    _pendingZoomTarget = null;
    _pendingExposureOffset = null;
    _lastLockedCaptureOrientation = null;
    _isQuickToolsOpen = false;
    _isFilterBarOpen = false;
    _isRatioBarOpen = false;
    _isFlashBarOpen = false;
    _isFoldOuterModeBarOpen = false;
    _isZoomDialExpanded = false;
    _isDraggingZoomDial = false;
    _isPinchZooming = false;
    _cancelNativeZoomAnimation(notifyNative: false);
    _syncZoomActiveNotifier();
    _isDraggingEv = false;
    _isHoldBurstActive = false;
    _zoomCollapseTimer?.cancel();
    _quickToolsDrawerAnim.value = 0.0;
    unawaited(_syncVolumeShutter(forceEnabled: false, keepScreenOn: false));
    unawaited(_setCameraScreenSecure(false));
    unawaited(_externalCoordinator.enterPrivacyCurtain());
    if (_countdownRemaining > 0) _cancelCountdown();
    if (_isRecordingVideo) await _quietly(_stopVideoRecording);
    LocationService.instance.approximateLocationNotifier
        .removeListener(_onApproxLocationChanged);
    LocationService.instance.stopLevelMonitoring();
    _wasSensorDataEnabled = false;
    LocationService.instance.stopEnvironmentMonitoring();
    if (_isFrontScreenFlashing) {
      _isFrontScreenFlashing = false;
      unawaited(_setScreenBrightness(-1.0));
    }
    if (_useNativeAndroidCamera) {
      NativeCameraService.instance.onNativeZoomChanged = null;
      NativeCameraService.instance.onZoomRangeChanged = null;
      NativeCameraService.instance.onVideoRecordingError = null;
      await NativeCameraService.instance.unbindAll();
    }
    // Always stop compass & GNSS when the whole app is backgrounded,
    // even if Gallery/Settings was open on top of CameraScreen.
    LocationService.instance.stopCompass();
    LocationService.instance.stopGnssMonitoring();

    _deferredPauseDisposeTimer?.cancel();
    _deferredPauseDisposeTimer = null;
    _deferredUpdateTimer?.cancel();
    _deferredUpdateTimer = null;
    final deferredPrev = _pausedDeferredController;
    _pausedDeferredController = null;
    if (deferredPrev != null && deferredPrev != _controller) {
      deferredPrev.removeListener(_onCameraControllerChanged);
      unawaited(_quietly(() => deferredPrev.dispose()));
    }

    final prev = _controller;
    final bool wasInitialized = _isCameraInitialized;
    if (prev != null && wasInitialized && mounted) {
      try {
        final boundary = _previewFreezeKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
        if (boundary != null && boundary.attached) {
          final snap = await boundary
              .toImage(pixelRatio: 0.35)
              .timeout(const Duration(milliseconds: 80));
          _lensSwitchFreezeImage?.dispose();
          _lensSwitchFreezeImage = snap;
        }
      } catch (_) {}
    }
    _controller = null;
    if (mounted) {
      setState(() => _isCameraInitialized = false);
    } else {
      _isCameraInitialized = false;
    }
    if (prev != null && _isAndroid && !_isRecordingVideo) {
      await _quietly(() => prev.pausePreview());
      if (!_isAppPaused) {
        await _quietly(() => prev.resumePreview());
        _controller = prev;
        if (mounted) setState(() => _isCameraInitialized = true);
        return;
      }
      _pausedDeferredController = prev;
      _deferredPauseDisposeTimer = Timer(const Duration(seconds: 2), () {
        _deferredPauseDisposeTimer = null;
        if (!_isAppPaused) return;
        final toDispose = _pausedDeferredController;
        _pausedDeferredController = null;
        if (toDispose != null) {
          toDispose.removeListener(_onCameraControllerChanged);
          unawaited(_quietly(() => toDispose.dispose()));
        }
        try {
          PaintingBinding.instance.imageCache.clear();
        } catch (_) {}
      });
    } else {
      prev?.removeListener(_onCameraControllerChanged);
      await prev?.dispose();
    }
  }

  Future<void> _handleAppResumed() async {
    _isAppPaused = false;
    _deferredPauseDisposeTimer?.cancel();
    _deferredPauseDisposeTimer = null;
    _deferredUpdateTimer?.cancel();
    _deferredUpdateTimer = null;
    final pendingPause = _pauseFuture;
    if (pendingPause != null) {
      await _quietly(() => pendingPause);
      if (!mounted || _isAppPaused) return;
    }
    if (!mounted) return;
    unawaited(
      Permission.microphone.isGranted
          .then((g) => _cachedMicGranted = g)
          .catchError((_) => false),
    );
    if (_subscribedRoute?.isCurrent ?? true) _lockPortrait();
    _syncHardwareSensors();
    unawaited(_syncVolumeShutter(keepScreenOn: true));
    if (!_isRoutePaused && _externalCoordinator.isDualPreviewActive) {
      unawaited(
        _externalCoordinator.updateDualPreviewState(privacyBlanked: false),
      );
    }
    if (_currentAddress == null || _currentPosition == null) {
      final loc = LocationService.instance;
      _currentPosition ??= loc.currentPosition;
      _currentAddress ??= loc.currentAddress;
    }
    unawaited(LocationService.instance.startPositionStreamIfPermitted());
    if (_isMobile) {
      unawaited(_consumeLaunchShortcutMode());
    }
    unawaited(_verifyAndEnforceDeviceSecurity());

    final deferred = _pausedDeferredController;
    _pausedDeferredController = null;
    if (deferred != null && deferred.value.isInitialized && !_isDemoMode) {
      await _quietly(() => deferred.resumePreview());
      if (mounted && !_isAppPaused && deferred.value.isInitialized) {
        final staleFreeze = _lensSwitchFreezeImage;
        _lensSwitchFreezeImage = null;
        setState(() {
          _controller = deferred;
          _isCameraInitialized = true;
          _isCameraBusy = false;
          _cameraErrorMessage = null;
        });
        if (staleFreeze != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            staleFreeze.dispose();
          });
        }
        _schedulePreviewWatchdog();
        return;
      } else {
        deferred.removeListener(_onCameraControllerChanged);
        unawaited(_quietly(() => deferred.dispose()));
      }
    }

    _schedulePreviewWatchdog();
    if (!_isPreviewHealthy && !_isDemoMode) {
      await _quietly(_ensureCameraReady);
    }
  }

  void _handleFoldV2SessionStoreChanged() => _onFoldV2SessionStoreChanged();
  void _handleFoldV2ExternalStateChanged() => _onFoldV2ExternalStateChanged();

  @override
  void dispose() {
    _sessionReviewStore.removeListener(_handleFoldV2SessionStoreChanged);
    if (_ownsSessionReviewStore) {
      _sessionReviewStore.dispose();
    }
    _externalCoordinator.removeListener(_handleFoldV2ExternalStateChanged);
    _externalCoordinator.dispose();
    _deferredPauseDisposeTimer?.cancel();
    _deferredPauseDisposeTimer = null;
    _deferredUpdateTimer?.cancel();
    _deferredUpdateTimer = null;
    _onboardingTimer?.cancel();
    _onboardingTimer = null;
    _coachMarksEntry?.remove();
    _coachMarksEntry = null;
    if (_isFrontScreenFlashing) {
      _isFrontScreenFlashing = false;
      unawaited(_setScreenBrightness(-1.0));
    }
    _pausedDeferredController?.removeListener(_onCameraControllerChanged);
    if (_useNativeAndroidCamera) {
      NativeCameraService.instance.onNativeZoomChanged = null;
      NativeCameraService.instance.onZoomRangeChanged = null;
      NativeCameraService.instance.onVideoRecordingError = null;
      unawaited(NativeCameraService.instance.unbindAll());
    }
    _pausedDeferredController?.dispose();
    _pausedDeferredController = null;
    fulookRouteObserver.unsubscribe(this);
    _subscribedRoute = null;
    _previewWatchdog?.cancel();
    unawaited(_syncVolumeShutter(forceEnabled: false, keepScreenOn: false));
    unawaited(_setCameraScreenSecure(false));
    WidgetsBinding.instance.removeObserver(this);
    _unlockOrientations();
    for (final s in _subs) {
      s.cancel();
    }
    for (final t in [
      _recordingTimer,
      _clockTimer,
      _focusHideTimer,
      _zoomCollapseTimer,
      _nativeZoomAnimSafetyTimer,
      _countdownTimer,
      _toastTimer,
    ]) {
      t?.cancel();
    }
    LocationService.instance.approximateLocationNotifier
        .removeListener(_onApproxLocationChanged);
    LocationService.instance.stopLevelMonitoring();
    _wasSensorDataEnabled = false;
    LocationService.instance.stopEnvironmentMonitoring();
    LocationService.instance.stopCompass();
    LocationService.instance.stopGnssMonitoring();
    _zoomGlideAnim.removeListener(_onZoomGlideTick);
    _zoomGlideAnim.removeStatusListener(_onZoomGlideStatus);
    _zoomFlingAnim.removeListener(_onZoomFlingTick);
    _zoomFlingAnim.removeStatusListener(_onZoomFlingStatus);
    for (final flight in _flyingThumbs) {
      flight.controller.dispose();
    }
    _flyingThumbs.clear();
    _focusFadeOpacity.dispose();
    _toastOpacity.dispose();
    _aspectCurve.dispose();
    _quickToolsDrawerCurve.dispose();
    _bottomQuickMenuCurve.dispose();
    _focusAnim.dispose();
    _focusFadeAnim.dispose();
    _shutterFlashAnim.dispose();
    _recPulseAnim.dispose();
    _thumbPopAnim.dispose();
    _toastAnim.dispose();
    _aspectAnim.dispose();
    _zoomGlideAnim.dispose();
    _zoomFlingAnim.dispose();
    _modeSwitchAnim.dispose();
    _quickToolsDrawerAnim.dispose();
    _bottomQuickMenuAnim.dispose();
    _recordingSecondsNotifier.dispose();
    _timestampNotifier.dispose();
    _compassHeadingNotifier.dispose();
    _levelReadingNotifier.dispose();
    _zoomNotifier.dispose();
    _committedHwZoomNotifier.dispose();
    _isPinchZoomingNotifier.dispose();
    _zoomDialExpandedNotifier.dispose();
    _lensSwitchFreezeImage?.dispose();
    _lensSwitchFreezeImage = null;
    _securityNotifier.dispose();
    _securityCheckingNotifier.dispose();
    _controller?.removeListener(_onCameraControllerChanged);
    _controller?.dispose();
    SettingsController.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  Future<void> _applyCaptureOrientationLock() async {
    if (!mounted || _controller == null || !_isCameraInitialized) {
      return;
    }
    // On iOS, keep capture orientation strictly locked to portraitUp so
    // camera_avfoundation's texture never flips 90° sideways or stretches 3x
    // when tilting the iPhone; WatermarkService rotates saved output cleanly.
    if (!_isAndroid) {
      if (_lastLockedCaptureOrientation != DeviceOrientation.portraitUp) {
        _lastLockedCaptureOrientation = DeviceOrientation.portraitUp;
        await _quietly(
          () => _controller!.lockCaptureOrientation(DeviceOrientation.portraitUp),
        );
      }
      return;
    }
    // On Android Flutter fallback, keep capture orientation unlocked so
    // OrientationEventListener writes EXIF orientation automatically.
    if (_lastLockedCaptureOrientation != null) {
      _lastLockedCaptureOrientation = null;
      await _quietly(() => _controller!.unlockCaptureOrientation());
    }
  }

  Future<void> _restorePreviewOrientationAfterCapture() async {
    if (!mounted || _controller == null || !_isCameraInitialized) {
      return;
    }
    if (!_isAndroid) {
      if (_lastLockedCaptureOrientation != DeviceOrientation.portraitUp) {
        _lastLockedCaptureOrientation = DeviceOrientation.portraitUp;
        await _quietly(
          () => _controller!.lockCaptureOrientation(DeviceOrientation.portraitUp),
        );
      }
      return;
    }
    if (_lastLockedCaptureOrientation != null &&
        _lastLockedCaptureOrientation != DeviceOrientation.portraitUp) {
      _lastLockedCaptureOrientation = null;
      await _quietly(() => _controller!.unlockCaptureOrientation());
    }
  }

  void _closeQuickTools() {
    if (!mounted) return;
    if (_isQuickToolsOpen) {
      setState(() => _isQuickToolsOpen = false);
      _quickToolsDrawerAnim.reverse();
    }
  }

  void _closeFilterBar() {
    if (_isFilterBarOpen && mounted) {
      setState(() => _isFilterBarOpen = false);
    }
  }

  void _closeRatioBar() {
    if (_isRatioBarOpen && mounted) {
      setState(() => _isRatioBarOpen = false);
    }
  }

  void _closeFlashBar() {
    if (_isFlashBarOpen && mounted) {
      setState(() => _isFlashBarOpen = false);
    }
  }

  void _toggleRatioBar() {
    if (_isRecordingVideo) return;
    HapticFeedback.selectionClick();
    setState(() {
      _isRatioBarOpen = !_isRatioBarOpen;
      if (_isRatioBarOpen) {
        _isFilterBarOpen = false;
        _isFlashBarOpen = false;
        _isFoldOuterModeBarOpen = false;
        _isBottomQuickMenuOpen = false;
        _bottomQuickMenuAnim.reverse();
        _isQuickToolsOpen = false;
        _isZoomDialExpanded = false;
        _quickToolsDrawerAnim.reverse();
      }
    });
  }

  Future<void> _selectAspectRatio(CameraAspectRatio ratio) async {
    if (_isRecordingVideo || _isCapturing || _isBurstRunning) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.selectionClick();
    setState(() => _isRatioBarOpen = false);
    if (SettingsController.instance.settings.aspectRatio != ratio) {
      await SettingsController.instance.updateSettings(aspectRatio: ratio);
      _showMicroToast(AppStrings.t('Tỷ lệ: ${ratio.displayName}', 'Ratio: ${ratio.displayName}'));
    }
  }

  void _closeBottomQuickMenu() {
    if (_isBottomQuickMenuOpen && mounted) {
      setState(() => _isBottomQuickMenuOpen = false);
      _bottomQuickMenuAnim.reverse();
    }
  }

  void _toggleBottomQuickMenu() {
    if (_isRecordingVideo) return;
    HapticFeedback.selectionClick();
    setState(() {
      _isBottomQuickMenuOpen = !_isBottomQuickMenuOpen;
      if (_isBottomQuickMenuOpen) {
        _isFilterBarOpen = false;
        _isRatioBarOpen = false;
        _isQuickToolsOpen = false;
        _isZoomDialExpanded = false;
        _quickToolsDrawerAnim.reverse();
        _bottomQuickMenuAnim.forward();
      } else {
        _bottomQuickMenuAnim.reverse();
      }
    });
  }

  void _toggleQuickTools() {
    if (_isRecordingVideo) return;
    HapticFeedback.selectionClick();
    setState(() {
      _isQuickToolsOpen = !_isQuickToolsOpen;
      if (_isQuickToolsOpen) {
        _isFilterBarOpen = false;
        _isRatioBarOpen = false;
        _isBottomQuickMenuOpen = false;
        _bottomQuickMenuAnim.reverse();
        _isZoomDialExpanded = false;
        _quickToolsDrawerAnim.forward();
      } else {
        _quickToolsDrawerAnim.reverse();
      }
    });
  }

  void _toggleFilterBar() {
    if (_isRecordingVideo) return;
    HapticFeedback.selectionClick();
    setState(() {
      _isFilterBarOpen = !_isFilterBarOpen;
      if (_isFilterBarOpen) {
        _isRatioBarOpen = false;
        _isFlashBarOpen = false;
        _isFoldOuterModeBarOpen = false;
        _isBottomQuickMenuOpen = false;
        _bottomQuickMenuAnim.reverse();
        _isQuickToolsOpen = false;
        _isZoomDialExpanded = false;
        _quickToolsDrawerAnim.reverse();
      }
    });
  }

  Future<void> _selectFlashMode(FlashMode targetMode) async {
    if (_isCapturing || _isBurstRunning) return;
    HapticFeedback.selectionClick();
    final label = switch (targetMode) {
      FlashMode.off => AppStrings.t('Flash: Tắt', 'Flash: Off'),
      FlashMode.auto => AppStrings.t('Flash: Tự động', 'Flash: Auto'),
      FlashMode.always => AppStrings.t('Flash: Bật', 'Flash: On'),
      FlashMode.torch => AppStrings.t('Flash: Đèn sáng', 'Flash: Torch'),
    };
    if (_isDemoMode) {
      setState(() {
        _currentFlashMode = targetMode;
        _isFlashBarOpen = false;
      });
      _showMicroToast(label);
      return;
    }
    if (_useNativeAndroidCamera) {
      if (!_isCameraInitialized) {
        setState(() => _isFlashBarOpen = false);
        return;
      }
      await NativeCameraService.instance.setFlashMode(targetMode.name);
      if (mounted) {
        setState(() {
          _currentFlashMode = targetMode;
          _isFlashBarOpen = false;
        });
        _showMicroToast(label);
      }
      return;
    }
    if (_controller == null || !_isCameraInitialized) {
      setState(() => _isFlashBarOpen = false);
      return;
    }
    try {
      await _controller!.setFlashMode(targetMode);
      if (mounted) {
        setState(() {
          _currentFlashMode = targetMode;
          _isFlashBarOpen = false;
        });
        _showMicroToast(label);
      }
    } catch (e) {
      debugPrint('Flash error ($targetMode): $e');
      if (mounted) setState(() => _isFlashBarOpen = false);
      _showMicroToast(AppStrings.t('Thiết bị không hỗ trợ chế độ Flash này', 'Device does not support this Flash mode'));
    }
  }

  Future<void> _toggleFlash() async {
    if (_isRecordingVideo || _cameraMode == CameraMode.video) {
      if (_isFrontCameraActive && !_hasFlash) {
        if (_isVideoTorchOn && mounted) {
          setState(() => _isVideoTorchOn = false);
        }
        return;
      }
      await _toggleVideoTorch();
      return;
    }
    if (_isCapturing || _isBurstRunning) return;
    if (!_hasFlash && !_isDemoMode) {
      if (_isFrontCameraActive) {
        _toggleSelfieFillLight();
      } else {
        _showMicroToast(AppStrings.t('Camera không có đèn Flash', 'Camera has no Flash'));
      }
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _isFlashBarOpen = !_isFlashBarOpen;
      if (_isFlashBarOpen) {
        _isFilterBarOpen = false;
        _isRatioBarOpen = false;
        _isBottomQuickMenuOpen = false;
        _bottomQuickMenuAnim.reverse();
        _isQuickToolsOpen = false;
        _isZoomDialExpanded = false;
        _quickToolsDrawerAnim.reverse();
      }
    });
  }

  Future<void> _toggleVideoTorch() async {
    if (!_hasFlash) {
      if (_isFrontCameraActive) {
        if (_isVideoTorchOn && mounted) {
          setState(() => _isVideoTorchOn = false);
        }
      } else {
        _showMicroToast(AppStrings.t('Camera không có Đèn', 'Camera has no Torch'));
      }
      return;
    }
    if (_isDemoMode) {
      HapticFeedback.selectionClick();
      final nextTorch = !_isVideoTorchOn;
      setState(() {
        _isVideoTorchOn = nextTorch;
        _currentFlashMode = nextTorch ? FlashMode.torch : FlashMode.off;
      });
      _showMicroToast(nextTorch ? AppStrings.t('Đèn trợ sáng: Bật', 'Torch: On') : AppStrings.t('Đèn trợ sáng: Tắt', 'Torch: Off'));
      return;
    }
    if (_useNativeAndroidCamera) {
      if (!_isCameraInitialized) return;
      HapticFeedback.selectionClick();
      final nextTorch = !_isVideoTorchOn;
      final targetMode = nextTorch ? FlashMode.torch : FlashMode.off;
      await NativeCameraService.instance.setFlashMode(targetMode.name);
      if (mounted) {
        setState(() {
          _isVideoTorchOn = nextTorch;
          _currentFlashMode = targetMode;
        });
        _showMicroToast(nextTorch ? AppStrings.t('Đèn trợ sáng: Bật', 'Torch: On') : AppStrings.t('Đèn trợ sáng: Tắt', 'Torch: Off'));
      }
      return;
    }
    if (_controller == null || !_isCameraInitialized) return;
    HapticFeedback.selectionClick();
    final nextTorch = !_isVideoTorchOn;
    final targetMode = nextTorch ? FlashMode.torch : FlashMode.off;
    try {
      await _controller!.setFlashMode(targetMode);
      if (mounted) {
        setState(() {
          _isVideoTorchOn = nextTorch;
          _currentFlashMode = targetMode;
        });
        _showMicroToast(nextTorch ? AppStrings.t('Đèn trợ sáng: Bật', 'Torch: On') : AppStrings.t('Đèn trợ sáng: Tắt', 'Torch: Off'));
      }
    } catch (e) {
      debugPrint('Torch toggle error: $e');
      if (mounted) {
        setState(() {
          _isVideoTorchOn = false;
          _currentFlashMode = FlashMode.off;
        });
        _showMicroToast(AppStrings.t('Không thể bật đèn trợ sáng trên thiết bị này', 'Unable to turn on torch on this device'));
      }
    }
  }

  Future<void> _setTimerSeconds(int seconds) async {
    if (_isRecordingVideo) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.selectionClick();
    await SettingsController.instance.updateSettings(timerSeconds: seconds);
    _showMicroToast(seconds == 0 ? AppStrings.t('Hẹn giờ: Tắt', 'Timer: Off') : AppStrings.t('Hẹn giờ: ${seconds}s', 'Timer: ${seconds}s'));
  }

  Future<void> _setGridType(GridOverlayType type) async {
    HapticFeedback.selectionClick();
    await SettingsController.instance.updateSettings(gridType: type);
    _showMicroToast(AppStrings.t('Lưới: ${type.displayName}', 'Grid: ${type.displayName}'));
  }

  Future<void> _setColorFilter(CameraFilterPreset preset) async {
    HapticFeedback.selectionClick();
    await SettingsController.instance.updateSettings(colorFilter: preset);
    if (mounted) _showMicroToast(AppStrings.t('Bộ lọc: ${preset.displayName}', 'Filter: ${preset.displayName}'));
  }

  Future<void> _handleSetDistanceAnchor() async {
    HapticFeedback.selectionClick();
    final loc = LocationService.instance;
    final pos = _currentPosition ?? loc.currentPosition;
    final addr = _currentAddress ?? loc.currentAddress;
    final ok = await loc.setDistanceAnchor(
      label: addr,
      latitude: pos?.latitude,
      longitude: pos?.longitude,
    );
    if (!mounted) return;
    setState(() {});
    _showMicroToast(
      ok
          ? AppStrings.t('Đã đặt mốc 0m tại vị trí hiện tại', '0m anchor set at current location')
          : AppStrings.t('Chưa có tọa độ GPS để đặt mốc 0m', 'No GPS coordinates to set 0m anchor'),
    );
  }

  void _toggleSelfieFillLight() {
    HapticFeedback.selectionClick();
    setState(() => _selfieFillLight = !_selfieFillLight);
    if (_selfieFillLight) {
      _showMicroToast(
        _isFrontCameraActive
            ? AppStrings.t('Đèn selfie: Bật', 'Selfie light: On')
            : AppStrings.t('Đèn selfie: Bật (khi dùng camera trước)', 'Selfie light: On (for front camera)'),
      );
    } else {
      _showMicroToast(AppStrings.t('Đèn selfie: Tắt', 'Selfie light: Off'));
    }
  }

  Future<void> _setVideoQuality(VideoQualityPreset preset) async {
    if (_isRecordingVideo) {
      _showMicroToast(AppStrings.t('Không thể đổi chất lượng khi đang quay', 'Cannot change quality while recording'));
      return;
    }
    if (!SettingsController.instance.isVideoQualitySupported(preset)) {
      HapticFeedback.selectionClick();
      final best = SettingsController.instance.maxSupportedVideoQuality;
      _showMicroToast(
        AppStrings.t('Camera này không hỗ trợ ${preset.displayName} (tối đa ${best.displayName})', 'This camera does not support ${preset.displayName} (max ${best.displayName})'),
      );
      return;
    }
    HapticFeedback.selectionClick();
    await SettingsController.instance.updateSettings(videoQuality: preset);
    _showMicroToast(AppStrings.t('Chất lượng Video: ${preset.displayName}', 'Video Quality: ${preset.displayName}'));
  }

  void _exitCompareMode() {
    if (_isRecordingVideo) return;
    HapticFeedback.selectionClick();
    setState(() {
      _ghostEnabled = false;
      _pendingCompareBeforeSnapshot = null;
      _comparePresetLoadEpoch++;
      if (_cameraMode == CameraMode.compare) {
        _cameraMode = CameraMode.photo;
      }
    });
    _showMicroToast(AppStrings.t('Đã tắt đối chiếu', 'Comparison disabled'));
  }

  Future<void> _selectCompareReferencePhoto(
    String path, {
    bool showLoadedToast = false,
  }) async {
    if (!mounted || path.trim().isEmpty) return;
    final epoch = ++_comparePresetLoadEpoch;
    final cachedMeta = StorageService.instance.peekCachedMetadata(path);
    Map<String, dynamic>? immediateSnap;
    final cachedSnap = cachedMeta?.stampSnapshot;
    if (cachedSnap != null &&
        cachedSnap.isNotEmpty &&
        SettingsController.instance.settings
            .differsFromStampAndMapSnapshot(cachedSnap)) {
      immediateSnap = Map<String, dynamic>.from(cachedSnap);
    }

    setState(() {
      _ghostPhotoPath = path;
      _ghostMeasuredPath = null;
      _ghostMeasuredSize = null;
      _ghostEnabled = true;
      _cameraMode = CameraMode.compare;
      _isComparePickerOpen = false;
      _pendingCompareBeforeSnapshot = immediateSnap;
    });
    if (showLoadedToast) {
      _showMicroToast(
        AppStrings.t('Đã nạp ảnh đối chiếu', 'Reference photo loaded'),
      );
    }

    if (cachedMeta != null) return;
    try {
      final meta = await StorageService.instance.loadMediaMetadata(File(path));
      if (!mounted ||
          epoch != _comparePresetLoadEpoch ||
          _ghostPhotoPath != path) {
        return;
      }
      final snap = meta?.stampSnapshot;
      if (snap != null &&
          snap.isNotEmpty &&
          SettingsController.instance.settings
              .differsFromStampAndMapSnapshot(snap)) {
        setState(() {
          _pendingCompareBeforeSnapshot = Map<String, dynamic>.from(snap);
        });
      }
    } catch (_) {}
  }

  Future<void> _applyPendingCompareBeforePreset() async {
    final snap = _pendingCompareBeforeSnapshot;
    if (snap == null || !mounted) return;
    HapticFeedback.selectionClick();
    final current = SettingsController.instance.settings;
    final candidate = current.applyStampAndMapSnapshot(snap);
    final isPreviewingPro = !ProService.instance.isPro &&
        ProService.hasProOnlyStampSettings(candidate);
    setState(() => _pendingCompareBeforeSnapshot = null);
    await SettingsController.instance.update(candidate, immediate: true);
    if (!mounted) return;
    _showMicroToast(
      isPreviewingPro
          ? AppStrings.t(
              'Đang xem thử tem Pro từ ảnh Trước (cần Pro để chụp)',
              'Previewing Pro stamp from Before photo (Pro required to capture)',
            )
          : AppStrings.t(
              'Đã đồng bộ tem & khung hình từ ảnh Trước',
              'Synced stamp & framing from Before photo',
            ),
    );
  }

  Widget _buildCompareBeforePresetPrompt(FulookColors colors) {
    return MediaQuery.withNoTextScaling(
      child: Container(
        key: const ValueKey('compare_before_preset_prompt'),
        padding: const EdgeInsets.fromLTRB(10, 5, 6, 5),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: colors.sky.withValues(alpha: 0.45),
            width: 0.9,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_fix_high_rounded, size: 13.5, color: colors.sky),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                AppStrings.t('Dùng tem ảnh Trước?', 'Use Before stamp?'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              key: const ValueKey('compare_apply_before_preset_btn'),
              behavior: HitTestBehavior.opaque,
              onTap: () => unawaited(_applyPendingCompareBeforePreset()),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: colors.sky,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  AppStrings.t('Áp dụng', 'Apply'),
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _pendingCompareBeforeSnapshot = null);
              },
              child: const Padding(
                padding: EdgeInsets.all(3),
                child: Icon(Icons.close_rounded, size: 14, color: Colors.white70),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _switchCamera() async {
    if (_isDemoMode) {
      HapticFeedback.lightImpact();
      setState(() => _flipIconTurns += 0.5);
      _showMicroToast(AppStrings.t('Đổi ống kính (Demo)', 'Switch lens (Demo)'));
      return;
    }
    if (_cameras.length < 2 ||
        _isCameraBusy ||
        _isInitializingCamera ||
        _isRecordingVideo ||
        _isCapturing ||
        _isBurstRunning) {
      return;
    }
    HapticFeedback.lightImpact();
    if (_countdownRemaining > 0) _cancelCountdown();
      setState(() {
        _flipIconTurns += 0.5;
        _showFocusEvOverlay = false;
        _isAeAfLocked = false;
        _isVideoTorchOn = false;
        if (_currentFlashMode == FlashMode.torch) {
          _currentFlashMode = FlashMode.off;
        }
        _isZoomDialExpanded = false;
        _isQuickToolsOpen = false;
        _quickToolsDrawerAnim.reverse();
      });
    _zoomCollapseTimer?.cancel();
    _cancelNativeZoomAnimation();
    _pendingLensSwitchZoom = null;
    if (_frontCameraIndex != null && _mainBackCameraIndex != null) {
      _selectedCameraIndex =
          _isFrontCameraActive ? _mainBackCameraIndex! : _frontCameraIndex!;
    } else {
      _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    }
    await _setupCameraController(_cameras[_selectedCameraIndex]);
  }

  Future<T?> _pushRoute<T>(
    Widget page, {
    Offset beginOffset = const Offset(0.0, 1.0),
    bool reloadSettings = false,
    bool reloadMedia = false,
  }) async {
    if (_isRecordingVideo || _isPushingRoute) return null;
    _isPushingRoute = true;
    if (_countdownRemaining > 0) _cancelCountdown();
    _closeQuickTools();
    await _externalCoordinator.enterPrivacyCurtain();
    HapticFeedback.lightImpact();

    _pauseCameraSensorsForRoute();
    await _unlockOrientations();
    try {
      if (!mounted) return null;
      final route = beginOffset.dy.abs() >= beginOffset.dx.abs()
          ? FulookTransitions.verticalSheetRoute<T>(page: page)
          : FulookTransitions.slideFadeRoute<T>(
              page: page,
              beginOffset: Offset(
                beginOffset.dx.sign * 0.10,
                0.0,
              ),
            );
      return await Navigator.of(context).push<T>(route);
    } finally {
      _isPushingRoute = false;
      if (mounted) {
        await _lockPortrait();
        if (reloadSettings) await SettingsController.instance.load();
        _resumeCameraSensorsForRoute();
        if (reloadMedia) await _loadMediaSummary();
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _openStampStudio({int initialTab = 0}) async {
    await _pushRoute<void>(
      StampStudioScreen(
        previewPhotoFile:
            _latestPhotoOnlyPath != null ? File(_latestPhotoOnlyPath!) : null,
        initialTab: initialTab,
        heroTag: FulookHeroTags.cameraToStudioCard,
      ),
      reloadSettings: true,
    );
    AdService.instance.maybeShowInterstitialOnReturn();
  }

  Future<void> _openSettings() => _pushRoute<void>(
        const SettingsScreen(),
        beginOffset: const Offset(1.0, 0.0),
        reloadSettings: true,
        reloadMedia: true,
      );

  Future<void> _openOfflineHub() => _pushRoute<void>(
        const OfflineHubScreen(),
        beginOffset: const Offset(1.0, 0.0),
        reloadSettings: true,
      );

  Future<void> _openGallery() async {
    if (_activeVideoProcessingCount > 0) {
      _showMicroToast(AppStrings.t('Đang hoàn tất lưu video, vui lòng đợi giây lát...', 'Finalizing video save, please wait...'));
      return;
    }
    final pendingPhoto = _pendingPhotoSaveFuture;
    if (pendingPhoto != null) {
      await _quietly(
        () => pendingPhoto.timeout(const Duration(seconds: 4)),
      );
      if (!mounted) return;
    }
    if (_sessionUnseenCaptures > 0 && mounted) {
      setState(() => _sessionUnseenCaptures = 0);
    } else {
      _sessionUnseenCaptures = 0;
    }
    final path =
        await _pushRoute<String>(const GalleryScreen(), reloadMedia: true);
    AdService.instance.maybeShowInterstitialOnReturn();
    if (path != null && path.trim().isNotEmpty && !StorageService.isVideo(path)) {
      final exists = await File(path).exists();
      if (exists && mounted) {
        await _selectCompareReferencePhoto(path, showLoadedToast: true);
      }
    }
  }

  // ===========================================================================
  // Tap-to-Focus, AE/AF Lock, EV Exposure & Zoom / Vernier Dial
  // ===========================================================================

  Size _resolvedPreviewSize(Size vfSize, bool isLandscape) {
    if (_useNativeAndroidCamera) {
      final np = _nativePreviewSize;
      if (np == null || np.width <= 0 || np.height <= 0) return vfSize;
      return isLandscape
          ? Size(math.max(np.width, np.height), math.min(np.width, np.height))
          : Size(math.min(np.width, np.height), math.max(np.width, np.height));
    }
    final p = _controller?.value.previewSize;
    if (_controller == null ||
        !_controller!.value.isInitialized ||
        p == null ||
        p.width <= 0 ||
        p.height <= 0) {
      return vfSize;
    }
    return isLandscape
        ? Size(math.max(p.width, p.height), math.min(p.width, p.height))
        : Size(math.min(p.width, p.height), math.max(p.width, p.height));
  }

  void _scheduleFocusAutoHide() {
    _focusHideTimer?.cancel();
    if (_isDraggingEv) return;
    _focusHideTimer = Timer(const Duration(milliseconds: 2600), () {
      if (!mounted || _isDraggingEv) return;
      _focusFadeAnim.reverse().then((_) {
        if (mounted &&
            !_isDraggingEv &&
            _focusFadeAnim.status == AnimationStatus.dismissed) {
          setState(() => _showFocusEvOverlay = false);
          if (_hasCustomTapFocusPoint && !_isAeAfLocked) {
            _hasCustomTapFocusPoint = false;
            final c = _controller;
            if (_useNativeAndroidCamera && _isCameraInitialized) {
              unawaited(NativeCameraService.instance.clearFocusPoint());
              if (_evValue.abs() < 0.05) {
                unawaited(NativeCameraService.instance.setExposureOffsetIndex(0));
              }
            } else if (c != null &&
                _isCameraInitialized &&
                !_isDemoMode &&
                c.value.isInitialized) {
              unawaited(_quietly(() => c.setFocusPoint(null)));
              unawaited(_quietly(() => c.setFocusMode(FocusMode.auto)));
              if (_evValue.abs() < 0.05) {
                unawaited(_quietly(() => c.setExposurePoint(null)));
                unawaited(_quietly(() => c.setExposureMode(ExposureMode.auto)));
              }
            }
          }
        }
      });
    });
  }

  void _resetEvToZero() {
    HapticFeedback.selectionClick();
    setState(() {
      _evValue = 0.0;
      _isDraggingEv = false;
      _showFocusEvOverlay = true;
    });
    _scheduleFocusAutoHide();
    unawaited(_applyExposureOffset(0.0));
  }

  Future<void> _setFocusPoint(
    Offset local,
    Size vfSize,
    bool isLandscape, {
    required bool lockAeAf,
    bool triggerTouchCapture = true,
    bool closeQuickToolsOnTap = true,
  }) async {
    _collapseZoomDialNow();
    if (_countdownRemaining > 0) {
      _cancelCountdown();
      return;
    }
    if (_isBottomQuickMenuOpen) {
      _closeBottomQuickMenu();
      return;
    }
    if (closeQuickToolsOnTap && _isQuickToolsOpen) {
      _closeQuickTools();
      return;
    }

    if (lockAeAf) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.selectionClick();
    }

    setState(() {
      _focusPoint = Offset(
        local.dx.clamp(38.0, math.max(38.0, vfSize.width - 38.0)).toDouble(),
        local.dy.clamp(58.0, math.max(58.0, vfSize.height - 58.0)).toDouble(),
      );
      _showFocusEvOverlay = true;
      _isDraggingEv = false;
      _hasCustomTapFocusPoint = true;
      _isAeAfLocked = lockAeAf;
      _evValue = 0.0;
    });
    _focusAnim.forward(from: 0.0);
    _focusFadeAnim.forward();
    _scheduleFocusAutoHide();

    if (lockAeAf) {
      _showMicroToast(AppStrings.t('Đã khóa nét & sáng (AE/AF Lock) — Chạm để mở khóa', 'AE/AF Locked — Tap to unlock'));
      if (!_aeAfHintShown) {
        _aeAfHintShown = true;
        unawaited(
          SharedPreferences.getInstance()
              .then((p) => p.setBool(_aeAfHintPrefKey, true))
              .catchError((_) => false),
        );
      }
    } else if (!_aeAfHintShown) {
      _aeAfHintShown = true;
      unawaited(
        SharedPreferences.getInstance()
            .then((p) {
              final already = p.getBool(_aeAfHintPrefKey) ?? false;
              if (!already) {
                unawaited(p.setBool(_aeAfHintPrefKey, true));
                if (mounted) {
                  _showMicroToast(AppStrings.t('Nhấn giữ để khóa nét/sáng', 'Long-press to lock focus/exposure'));
                }
              }
              return true;
            })
            .catchError((_) => false),
      );
    }

    if (_useNativeAndroidCamera && _isCameraInitialized) {
      final nx = (local.dx / math.max(1.0, vfSize.width)).clamp(0.0, 1.0);
      final ny = (local.dy / math.max(1.0, vfSize.height)).clamp(0.0, 1.0);
      await NativeCameraService.instance.setFocusPoint(
        nx,
        ny,
        lock: lockAeAf,
      );
      if (_supportsExposureOffset) {
        await _applyExposureOffset(0.0);
      }
    } else if (_controller != null && _isCameraInitialized && !_isDemoMode) {
      final c = _controller!;
      final dim = _resolvedPreviewSize(vfSize, isLandscape);
      final scale = math.max(
        vfSize.width / math.max(1.0, dim.width),
        vfSize.height / math.max(1.0, dim.height),
      );
      final rw = math.max(1.0, dim.width * scale);
      final rh = math.max(1.0, dim.height * scale);
      final rawPtX =
          ((local.dx + (rw - vfSize.width) / 2.0) / rw).clamp(0.0, 1.0);
      final rawPtY =
          ((local.dy + (rh - vfSize.height) / 2.0) / rh).clamp(0.0, 1.0);
      // iOS front camera preview is mirrored horizontally; flip X so tap-to-focus lands accurately.
      final pt = Offset(
        (!_isAndroid && _isFrontCameraActive) ? (1.0 - rawPtX) : rawPtX,
        rawPtY,
      );

      bool activeController() =>
          mounted && c == _controller && _isCameraInitialized && c.value.isInitialized;

      if (activeController()) {
        await _quietly(
          () => c.setFocusMode(lockAeAf ? FocusMode.locked : FocusMode.auto),
        );
      }
      if (activeController()) await _quietly(() => c.setFocusPoint(pt));
      if (activeController()) {
        await _quietly(
          () => c.setExposureMode(
            lockAeAf ? ExposureMode.locked : ExposureMode.auto,
          ),
        );
      }
      if (activeController()) await _quietly(() => c.setExposurePoint(pt));
      if (activeController() && _supportsExposureOffset) {
        await _applyExposureOffset(0.0);
      }
    }

    if (triggerTouchCapture &&
        mounted &&
        _cameraMode != CameraMode.video &&
        !_isRecordingVideo &&
        !_isCapturing &&
        !_isBurstRunning) {
      // Touch-to-capture is disabled; tap-to-focus only.
    }
  }

  void _updateEvByDelta(double dy) {
    if (!_supportsExposureOffset) return;
    final minEv = _effectiveEvMin;
    final maxEv = _effectiveEvMax;
    if (maxEv <= minEv + 0.01) return;
    final nextEv = (_evValue - dy * (math.max(0.5, maxEv - minEv) / 140.0))
        .clamp(minEv, maxEv);
    if ((nextEv - _evValue).abs() < 0.01 &&
        nextEv != minEv &&
        nextEv != maxEv) {
      return;
    }
    if ((_evValue * 10).round() != (nextEv * 10).round() ||
        (_evValue * nextEv <= 0.0 && _evValue != 0.0)) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _evValue = nextEv;
      _showFocusEvOverlay = true;
    });
    _scheduleFocusAutoHide();
    unawaited(_applyExposureOffset(nextEv));
  }

  Future<void> _applyExposureOffset(double ev) async {
    if (_useNativeAndroidCamera && _isCameraInitialized && _supportsExposureOffset) {
      final clamped = ev.clamp(_minExposureOffset, _maxExposureOffset);
      final idx = (_nativeEvStep > 0 ? (clamped / _nativeEvStep).round() : 0)
          .clamp(_nativeMinEvIndex, _nativeMaxEvIndex);
      await NativeCameraService.instance.setExposureOffsetIndex(idx);
      return;
    }
    final c = _controller;
    if (c == null ||
        !_isCameraInitialized ||
        _isDemoMode ||
        _isCameraBusy ||
        !_supportsExposureOffset ||
        !c.value.isInitialized) {
      return;
    }
    final clamped = ev.clamp(_minExposureOffset, _maxExposureOffset);
    if (_isApplyingExposure) {
      _pendingExposureOffset = clamped;
      return;
    }
    _isApplyingExposure = true;
    await _quietly(() => c.setExposureOffset(clamped));
    _isApplyingExposure = false;
    final pending = _pendingExposureOffset;
    _pendingExposureOffset = null;
    if (pending != null &&
        mounted &&
        _isCameraInitialized &&
        !_isCameraBusy &&
        _controller?.value.isInitialized == true) {
      unawaited(_applyExposureOffset(pending));
    }
  }

  void _syncZoomActiveNotifier() {
    final active = _isPinchZooming ||
        _isDraggingZoomDial ||
        _zoomGlideAnim.isAnimating ||
        _zoomFlingAnim.isAnimating ||
        _isNativeZoomAnimating;
    if (_isPinchZoomingNotifier.value != active) {
      _isPinchZoomingNotifier.value = active;
    }
  }

  void _cancelNativeZoomAnimation({bool notifyNative = true}) {
    _nativeZoomAnimSafetyTimer?.cancel();
    _nativeZoomAnimSafetyTimer = null;
    final wasAnimating = _isNativeZoomAnimating;
    _isNativeZoomAnimating = false;
    _nativeZoomAnimTargetLogical = null;
    if (wasAnimating) {
      _syncZoomActiveNotifier();
      if (notifyNative && _useNativeAndroidCamera) {
        NativeCameraService.instance.cancelZoomAnimation();
      }
    }
  }

  void _onNativeZoomRangeChanged(double minZoom, double maxZoom) {
    if (!mounted || !_useNativeAndroidCamera) return;
    bool changed = false;
    if (minZoom.isFinite &&
        minZoom > 0 &&
        (minZoom - _minZoomLevel).abs() > 0.01) {
      _minZoomLevel = minZoom;
      if (_selectedCameraIndex == _mainBackCameraIndex) {
        _mainBackMinZoom = minZoom;
      }
      changed = true;
    }
    if (maxZoom.isFinite &&
        maxZoom >= _minZoomLevel &&
        (maxZoom - _maxZoomLevel).abs() > 0.05) {
      _maxZoomLevel = maxZoom;
      if (_selectedCameraIndex == _mainBackCameraIndex) {
        _mainBackMaxZoom = maxZoom;
      }
      changed = true;
    }
    if (changed) {
      setState(() {});
    }
  }

  void _onNativeZoomChanged(double hwZoom) {
    if (!mounted || !hwZoom.isFinite) return;
    // Never let delayed native callbacks overwrite an active finger gesture.
    if (_isPinchZooming ||
        _isDraggingZoomDial ||
        _zoomFlingAnim.isAnimating) {
      return;
    }
    final logical = _isUltrawideLensActive
        ? (hwZoom * _ultrawideZoomRatio)
        : hwZoom;
    final clampedLogical = logical.clamp(_dialMinZoom, _dialMaxZoom);
    _currentZoomLevel = clampedLogical;
    _lastSentHwZoom = hwZoom.clamp(_minZoomLevel, _maxZoomLevel);
    _committedHwZoomNotifier.value = _lastSentHwZoom;
    _zoomNotifier.value = clampedLogical;
    if (_isNativeZoomAnimating && _nativeZoomAnimTargetLogical != null) {
      final target = _nativeZoomAnimTargetLogical!;
      if ((clampedLogical - target).abs() <= 0.004) {
        _currentZoomLevel = target;
        _zoomNotifier.value = target;
        _isNativeZoomAnimating = false;
        _nativeZoomAnimTargetLogical = null;
        _nativeZoomAnimSafetyTimer?.cancel();
        _nativeZoomAnimSafetyTimer = null;
        _syncZoomActiveNotifier();
        if (_isZoomDialExpanded && !_isDraggingZoomDial && !_isPinchZooming) {
          _scheduleZoomDialCollapse();
        }
      }
    }
  }

  List<double> _getQuickZoomStops() {
    if (!_canZoom) return const [1.0];
    final minZ = _dialMinZoom;
    final maxZ = _dialMaxZoom;
    final stops = <double>[];
    if (minZ < 0.95) {
      final uwStop = double.parse(minZ.toStringAsFixed(1)).clamp(minZ, maxZ);
      if (uwStop < 0.95) {
        stops.add(uwStop);
      }
    }
    if (minZ <= 1.0 && maxZ >= 1.0) {
      stops.add(1.0);
    } else if (stops.isEmpty) {
      stops.add(double.parse(minZ.toStringAsFixed(1)));
    }
    if (maxZ >= 2.0) stops.add(2.0);
    if (maxZ >= 5.0) stops.add(5.0);
    if (maxZ >= 10.0) stops.add(10.0);
    if (maxZ >= 29.0) stops.add(30.0);
    return stops;
  }

  int _nearestQuickStopIndex(List<double> stops, [double? zoom]) {
    int best = 0;
    double bestDist = double.infinity;
    final curLog = math.log(math.max(0.1, zoom ?? _currentZoomLevel));
    for (int i = 0; i < stops.length; i++) {
      final d = (math.log(math.max(0.1, stops[i])) - curLog).abs();
      if (d < bestDist) {
        bestDist = d;
        best = i;
      }
    }
    return best;
  }

  double? _findMagneticOpticalStop(double zoom, {double maxLogDist = 0.055}) {
    if (!_canZoom) return null;
    final stops = _getQuickZoomStops();
    if (stops.isEmpty) return null;
    final curLog = math.log(math.max(0.1, zoom));
    double? bestStop;
    double bestDist = double.infinity;
    for (final stop in stops) {
      final d = (math.log(math.max(0.1, stop)) - curLog).abs();
      if (d < bestDist && d <= maxLogDist) {
        bestDist = d;
        bestStop = stop;
      }
    }
    return bestStop;
  }

  /// Gentle continuous magnetic detent near optical stops so the zoom dial
  /// feels crisp at 0.5x / 1x / 2x / 5x / 10x without ever jumping.
  double _applyOpticalDetent(double rawZoom) {
    const detentRadius = 0.026;
    final stop = _findMagneticOpticalStop(rawZoom, maxLogDist: detentRadius);
    if (stop == null) return rawZoom;
    final rawLog = math.log(math.max(0.1, rawZoom));
    final stopLog = math.log(math.max(0.1, stop));
    final dist = (rawLog - stopLog).abs();
    final t = (dist / detentRadius).clamp(0.0, 1.0);
    // Cubic pull: strong near center (t -> 0), seamless exit at t == 1.
    final pull = (1.0 - t) * (1.0 - t) * 0.65;
    final blendedLog = rawLog + (stopLog - rawLog) * pull;
    return math.exp(blendedLog).clamp(_dialMinZoom, _dialMaxZoom);
  }

  void _emitZoomHaptic({required bool opticalStop}) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final minGap = opticalStop ? 32 : 28;
    if (nowMs - _lastHapticAtMs < minGap) return;
    _lastHapticAtMs = nowMs;
    if (opticalStop) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.selectionClick();
    }
  }

  double _zoomToLogNorm(double zoom) {
    if (_dialMaxZoom <= _dialMinZoom + 0.01) return 0.0;
    final denom = math.log(_dialMaxZoom / _dialMinZoom);
    return denom <= 0
        ? 0.0
        : (math.log(zoom.clamp(_dialMinZoom, _dialMaxZoom) / _dialMinZoom) /
                denom)
            .clamp(0.0, 1.0);
  }

  double _logNormToZoom(double u) => _dialMaxZoom <= _dialMinZoom + 0.01
      ? _dialMinZoom
      : (_dialMinZoom * math.pow(_dialMaxZoom / _dialMinZoom, u.clamp(0.0, 1.0)))
          .toDouble();

  void _collapseZoomDialNow() {
    _zoomCollapseTimer?.cancel();
    _zoomCollapseTimer = null;
    if (_zoomFlingAnim.isAnimating) {
      _zoomFlingAnim.stop();
      _syncZoomActiveNotifier();
    }
    if (_isZoomDialExpanded && mounted) {
      _isZoomDialExpanded = false;
    }
  }

  void _scheduleZoomDialCollapse() {
    _zoomCollapseTimer?.cancel();
    _zoomCollapseTimer = Timer(const Duration(milliseconds: 1300), () {
      if (mounted &&
          !_isDraggingZoomDial &&
          !_isPinchZooming &&
          !_zoomFlingAnim.isAnimating &&
          !_isNativeZoomAnimating) {
        _isZoomDialExpanded = false;
      }
    });
  }

  void _onZoomFlingTick() {
    if (!mounted || !_canZoom || !_zoomFlingAnim.isAnimating) return;
    final rawU = _zoomFlingAnim.value;
    final clampedU = rawU.clamp(0.0, 1.0);
    _vernierRawZoom = _logNormToZoom(clampedU);
    _setZoomLevelLive(
      _vernierRawZoom,
      expandDial: true,
      emitTick: true,
      cancelGlide: false,
    );
    if (rawU <= 0.0 || rawU >= 1.0) {
      _zoomFlingAnim.stop();
      _finishZoomDialDrag();
    }
  }

  void _onZoomFlingStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && _canZoom) {
      _finishZoomDialDrag();
    }
  }

  void _onZoomGlideTick() {
    if (!mounted || !_canZoom) return;
    final t = Curves.easeOutCubic.transform(_zoomGlideAnim.value);
    final safeFrom = math.max(0.1, _zoomGlideFrom);
    final safeTo = math.max(0.1, _zoomGlideTo);
    final interpolated = (safeFrom * math.pow(safeTo / safeFrom, t))
        .toDouble()
        .clamp(_dialMinZoom, _dialMaxZoom);
    _setZoomLevelLive(
      interpolated,
      expandDial: false,
      emitTick: false,
      cancelGlide: false,
      sendHardware: true,
    );
  }

  void _onZoomGlideStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && _canZoom) {
      final settled = _zoomGlideTo.clamp(_dialMinZoom, _dialMaxZoom);
      _setZoomLevelLive(
        settled,
        expandDial: false,
        emitTick: false,
        cancelGlide: false,
        forceHardware: true,
      );
      _syncZoomActiveNotifier();
      _maybeSwitchPhysicalBackLens(settled);
    } else if (status == AnimationStatus.dismissed) {
      _syncZoomActiveNotifier();
    }
  }

  bool _needsPhysicalLensSwitchFor(double targetZoom) {
    if (_isDemoMode ||
        _isFrontCameraActive ||
        _isRecordingVideo ||
        _isCapturing ||
        _isInitializingCamera ||
        _isCameraBusy) {
      return false;
    }
    // If the currently active main back camera genuinely supports live zoom-out
    // (< 0.99x), keep the single CameraX session running seamlessly across
    // 0.5x..maxZoom with ZERO unbind/rebind stalls. If Video EIS or HAL clamped
    // the active lens to >= 0.99x, allow clean switching to the dedicated ultrawide.
    final activeMainSupportsZoomOut =
        !_isUltrawideLensActive && _minZoomLevel < 0.99;
    if (activeMainSupportsZoomOut ||
        _ultrawideBackCameraIndex == null ||
        _mainBackCameraIndex == null) {
      return false;
    }
    return (targetZoom < 0.82 && !_isUltrawideLensActive) ||
        (targetZoom >= 0.95 && _isUltrawideLensActive);
  }

  void _animateZoomTo(
    double targetZoom, {
    bool expandDial = false,
    bool emitTick = true,
  }) {
    if (!_canZoom) return;
    _zoomFlingAnim.stop();
    _zoomGlideAnim.stop();
    final clamped = targetZoom.clamp(_dialMinZoom, _dialMaxZoom);
    if (emitTick) {
      HapticFeedback.selectionClick();
    }
    if (_needsPhysicalLensSwitchFor(clamped)) {
      _cancelNativeZoomAnimation();
      _currentZoomLevel = clamped;
      _zoomNotifier.value = clamped;
      _maybeSwitchPhysicalBackLens(clamped);
      return;
    }
    // Video logical zoom-out unlock: if Video EIS/60fps clamped minZoom to 1.0x
    // on a logical multi-camera (with no dedicated ultrawide lens), rebind Video
    // cleanly at the requested < 0.95x zoom so native 0.5x/0.6x unlocks.
    if (_useNativeAndroidCamera &&
        !_isDemoMode &&
        !_isRecordingVideo &&
        !_isInitializingCamera &&
        !_isCameraBusy &&
        _cameraMode == CameraMode.video &&
        !_isFrontCameraActive &&
        !_isUltrawideLensActive &&
        _mainBackCameraIndex != null &&
        clamped < 0.95 &&
        _minZoomLevel >= 0.99 &&
        _mainBackMinZoom < 0.99) {
      _cancelNativeZoomAnimation();
      _currentZoomLevel = clamped;
      _zoomNotifier.value = clamped;
      _pendingLensSwitchZoom = clamped;
      unawaited(
        _setupCameraController(
          _cameras[_mainBackCameraIndex!],
          isLensSwitch: true,
        ),
      );
      return;
    }
    if ((clamped - _currentZoomLevel).abs() < 0.008) {
      _cancelNativeZoomAnimation(notifyNative: false);
      _setZoomLevelLive(
        clamped,
        expandDial: expandDial,
        emitTick: false,
        cancelGlide: false,
        forceHardware: true,
      );
      return;
    }
    if (expandDial) {
      _isZoomDialExpanded = true;
      if (_isBottomQuickMenuOpen) _closeBottomQuickMenu();
      if (!_isDraggingZoomDial) _scheduleZoomDialCollapse();
    }
    if (_useNativeAndroidCamera &&
        _hasHardwareZoom &&
        _isCameraInitialized &&
        !_isInitializingCamera &&
        !_isCameraBusy) {
      final logDist = (math.log(math.max(0.1, clamped)) -
              math.log(math.max(0.1, _currentZoomLevel)))
          .abs();
      final durationMs = (160 + (logDist * 75).round()).clamp(170, 260);
      final targetHw = _hardwareZoomFor(clamped);
      _nativeZoomAnimSafetyTimer?.cancel();
      _isNativeZoomAnimating = true;
      _nativeZoomAnimTargetLogical = clamped;
      _syncZoomActiveNotifier();
      NativeCameraService.instance.animateZoomTo(
        targetHw,
        durationMs: durationMs,
      );
      _nativeZoomAnimSafetyTimer =
          Timer(Duration(milliseconds: durationMs + 140), () {
        if (!mounted || !_isNativeZoomAnimating) return;
        final settled = _nativeZoomAnimTargetLogical ?? clamped;
        _isNativeZoomAnimating = false;
        _nativeZoomAnimTargetLogical = null;
        _currentZoomLevel = settled;
        _zoomNotifier.value = settled;
        _lastSentHwZoom = _hardwareZoomFor(settled);
        _committedHwZoomNotifier.value = _lastSentHwZoom;
        _syncZoomActiveNotifier();
        if (_isZoomDialExpanded && !_isDraggingZoomDial && !_isPinchZooming) {
          _scheduleZoomDialCollapse();
        }
      });
      return;
    }
    _zoomGlideFrom = _currentZoomLevel;
    _zoomGlideTo = clamped;
    _zoomGlideAnim.forward(from: 0.0);
    _syncZoomActiveNotifier();
  }

  void _setZoomLevelLive(
    double targetZoom, {
    bool expandDial = false,
    bool emitTick = true,
    bool cancelGlide = true,
    bool forceHardware = false,
    bool sendHardware = true,
  }) {
    if (!_canZoom) return;
    if (cancelGlide) {
      if (_zoomGlideAnim.isAnimating) _zoomGlideAnim.stop();
      if (_zoomFlingAnim.isAnimating) _zoomFlingAnim.stop();
      if (_isNativeZoomAnimating) {
        // If we are about to send setZoomRatio, Kotlin cancels animateZoomTo
        // implicitly in that same call; otherwise cancel explicitly.
        _cancelNativeZoomAnimation(notifyNative: !sendHardware);
      }
    }
    final clamped = targetZoom.clamp(_dialMinZoom, _dialMaxZoom);
    final bool needsOverlayClose =
        expandDial && (_isFilterBarOpen || _isRatioBarOpen);
    final bool needsDialExpand = expandDial && !_isZoomDialExpanded;
    final bool atBound =
        clamped == _dialMinZoom || clamped == _dialMaxZoom;
    if (!forceHardware &&
        !needsDialExpand &&
        !needsOverlayClose &&
        !atBound &&
        ((clamped / math.max(0.1, _currentZoomLevel)) - 1.0).abs() < 0.001) {
      return;
    }
    final prevZoom = _currentZoomLevel;
    final octaves = math.log(_dialMaxZoom / _dialMinZoom) / math.ln2;
    final tickIdx =
        (_zoomToLogNorm(clamped) * math.max(20, (octaves * 20).round()))
            .round();
    if (emitTick) {
      final nearStop = _findMagneticOpticalStop(clamped, maxLogDist: 0.022);
      final crossedStop = nearStop != null &&
          (_lastOpticalStopHaptic == null ||
              (_lastOpticalStopHaptic! - nearStop).abs() > 0.05) &&
          (((prevZoom <= nearStop && clamped >= nearStop) ||
                  (prevZoom >= nearStop && clamped <= nearStop)) ||
              (nearStop - clamped).abs() <= 0.015);
      if (crossedStop) {
        _lastOpticalStopHaptic = nearStop;
        _lastVernierTickIndex = tickIdx;
        _emitZoomHaptic(opticalStop: true);
      } else {
        if (_lastOpticalStopHaptic != null &&
            (math.log(math.max(0.1, clamped)) -
                        math.log(math.max(0.1, _lastOpticalStopHaptic!)))
                    .abs() >
                0.045) {
          _lastOpticalStopHaptic = null;
        }
        if (!_isPinchZooming && tickIdx != _lastVernierTickIndex) {
          _lastVernierTickIndex = tickIdx;
          _emitZoomHaptic(opticalStop: false);
        }
      }
    }
    _currentZoomLevel = clamped;
    _zoomNotifier.value = clamped;
    if (needsDialExpand) {
      _isZoomDialExpanded = true;
    }
    if (needsOverlayClose && mounted) {
      setState(() {
        _isFilterBarOpen = false;
        _isRatioBarOpen = false;
      });
    }
    if (expandDial && !_isDraggingZoomDial && !_isPinchZooming) {
      _scheduleZoomDialCollapse();
    }
    if (_isInitializingCamera && _pendingLensSwitchZoom != null) {
      _pendingLensSwitchZoom = clamped;
    }
    // Never dispose/reopen CameraController mid-gesture; defer physical lens
    // switching until drag, pinch, or glide settles so preview stays live.
    if (!_isDraggingZoomDial &&
        !_isPinchZooming &&
        !_zoomGlideAnim.isAnimating &&
        !_isNativeZoomAnimating) {
      _maybeSwitchPhysicalBackLens(clamped);
    }
    if (sendHardware &&
        _hasHardwareZoom &&
        (_useNativeAndroidCamera || _controller != null) &&
        _isCameraInitialized &&
        !_isInitializingCamera) {
      _applyHardwareZoom(
        _hardwareZoomFor(clamped),
        force: forceHardware,
      );
    }
  }

  void _maybeSwitchPhysicalBackLens(double targetZoom) {
    if (!_needsPhysicalLensSwitchFor(targetZoom)) {
      return;
    }
    if (targetZoom < 0.82 && !_isUltrawideLensActive) {
      final uwIdx = _ultrawideBackCameraIndex!;
      if (uwIdx >= 0 && uwIdx < _cameras.length) {
        _selectedCameraIndex = uwIdx;
        _pendingLensSwitchZoom = targetZoom;
        unawaited(_setupCameraController(_cameras[uwIdx], isLensSwitch: true));
      }
    } else if (targetZoom >= 0.95 && _isUltrawideLensActive) {
      final mainIdx = _mainBackCameraIndex!;
      if (mainIdx >= 0 && mainIdx < _cameras.length) {
        _selectedCameraIndex = mainIdx;
        _pendingLensSwitchZoom = targetZoom;
        unawaited(_setupCameraController(_cameras[mainIdx], isLensSwitch: true));
      }
    }
  }

  Future<void> _applyHardwareZoom(
    double hwZoom, {
    bool force = false,
  }) async {
    if (_useNativeAndroidCamera) {
      if (!_isCameraInitialized || _isCameraBusy) return;
      final safeZoom = hwZoom.clamp(_minZoomLevel, _maxZoomLevel);
      if (!force && (safeZoom - _lastSentHwZoom).abs() < 0.0005) {
        return;
      }
      _lastSentHwZoom = safeZoom;
      _committedHwZoomNotifier.value = safeZoom;
      NativeCameraService.instance.setZoomRatio(safeZoom, force: force);
      return;
    }
    final c = _controller;
    if (c == null ||
        !_isCameraInitialized ||
        _isCameraBusy ||
        !c.value.isInitialized) {
      return;
    }
    final safeZoom = hwZoom.clamp(_minZoomLevel, _maxZoomLevel);
    if (!force && (safeZoom - _lastSentHwZoom).abs() < 0.002) {
      return;
    }
    if (_isSettingZoom) {
      _pendingZoomTarget = safeZoom;
      return;
    }
    _isSettingZoom = true;
    _lastSentHwZoom = safeZoom;
    await _quietly(() => c.setZoomLevel(safeZoom));
    if (mounted) {
      _committedHwZoomNotifier.value = safeZoom;
    }
    _isSettingZoom = false;
    final pending = _pendingZoomTarget;
    _pendingZoomTarget = null;
    if (pending != null &&
        mounted &&
        _isCameraInitialized &&
        !_isCameraBusy &&
        _controller?.value.isInitialized == true) {
      unawaited(_applyHardwareZoom(pending, force: true));
    }
  }

  void _handleViewfinderScaleStart(ScaleStartDetails details) {
    _zoomGlideAnim.stop();
    _zoomFlingAnim.stop();
    _activeGesturePointers = details.pointerCount;
    _pinchOccurredInGesture = details.pointerCount >= 2;
    _viewfinderSwipeAxis = 0;
    _viewfinderSwipeDx = 0.0;
    _viewfinderSwipeDy = 0.0;
    _viewfinderModeSwiped = false;
    if (details.pointerCount >= 2) {
      _cancelNativeZoomAnimation();
      _zoomCollapseTimer?.cancel();
      if (!_isPinchZooming) {
        _isPinchZooming = true;
        _syncZoomActiveNotifier();
      }
    }
    _baseScale = _currentZoomLevel;
    _pinchStartScale = 1.0;
  }

  void _handleViewfinderScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount >= 2) {
      if (_activeGesturePointers < 2) {
        _zoomGlideAnim.stop();
        _cancelNativeZoomAnimation();
        _baseScale = _currentZoomLevel;
        _pinchStartScale = details.scale > 0.01 ? details.scale : 1.0;
      }
      _activeGesturePointers = details.pointerCount;
      _pinchOccurredInGesture = true;
      if (!_canZoom) return;
      _zoomCollapseTimer?.cancel();
      if (!_isPinchZooming) {
        _isPinchZooming = true;
        _syncZoomActiveNotifier();
      }
      final rawRel =
          (details.scale / math.max(0.01, _pinchStartScale)).clamp(0.1, 10.0);
      // 0.70 damping exponent: smoother, less twitchy 2-finger pinch control.
      final dampedRel = math.pow(rawRel, 0.70).toDouble();
      final next = (_baseScale * dampedRel).clamp(_dialMinZoom, _dialMaxZoom);
      if (((next / math.max(0.1, _currentZoomLevel)) - 1.0).abs() > 0.0015 ||
          next == _dialMinZoom ||
          next == _dialMaxZoom) {
        _setZoomLevelLive(next, expandDial: true, emitTick: true);
      }
      return;
    }
    _activeGesturePointers = details.pointerCount;
    if (_pinchOccurredInGesture || details.pointerCount != 1) return;

    _viewfinderSwipeDx += details.focalPointDelta.dx;
    _viewfinderSwipeDy += details.focalPointDelta.dy;

    if (_viewfinderSwipeAxis == 0) {
      if (_viewfinderSwipeDy.abs() > 8.0 &&
          _viewfinderSwipeDy.abs() > _viewfinderSwipeDx.abs() * 1.15 &&
          _showFocusEvOverlay &&
          _supportsExposureOffset) {
        _viewfinderSwipeAxis = 1;
      } else if (_viewfinderSwipeDx.abs() > 14.0 &&
          _viewfinderSwipeDx.abs() > _viewfinderSwipeDy.abs() * 1.25 &&
          !_isRecordingVideo &&
          !_isCapturing &&
          !_isBurstRunning) {
        _viewfinderSwipeAxis = 2;
      }
    }

    if (_viewfinderSwipeAxis == 1 &&
        _showFocusEvOverlay &&
        _supportsExposureOffset &&
        details.focalPointDelta.dy.abs() > 0.2) {
      if (!_isDraggingEv) {
        _focusHideTimer?.cancel();
        setState(() => _isDraggingEv = true);
      }
      _updateEvByDelta(details.focalPointDelta.dy);
    } else if (_viewfinderSwipeAxis == 2 && !_viewfinderModeSwiped) {
      if (_viewfinderSwipeDx.abs() >= 44.0) {
        _viewfinderModeSwiped = true;
        unawaited(_stepCameraMode(_viewfinderSwipeDx < 0 ? 1 : -1));
      }
    }
  }

  void _handleViewfinderScaleEnd(ScaleEndDetails details) {
    final hadPinch = _pinchOccurredInGesture || _isPinchZooming;
    final swipeAxis = _viewfinderSwipeAxis;
    final modeSwiped = _viewfinderModeSwiped;
    _pinchOccurredInGesture = false;
    _activeGesturePointers = 0;
    _viewfinderSwipeAxis = 0;
    _viewfinderSwipeDx = 0.0;
    _viewfinderSwipeDy = 0.0;
    _viewfinderModeSwiped = false;
    if (_isPinchZooming) {
      _isPinchZooming = false;
      _syncZoomActiveNotifier();
    }
    if (hadPinch) {
      final snapStop =
          _findMagneticOpticalStop(_currentZoomLevel, maxLogDist: 0.055);
      if (snapStop != null &&
          (snapStop - _currentZoomLevel).abs() > 0.006 &&
          !_needsPhysicalLensSwitchFor(snapStop)) {
        _emitZoomHaptic(opticalStop: true);
        _animateZoomTo(snapStop, expandDial: true, emitTick: false);
      } else {
        if (_hasHardwareZoom) {
          _applyHardwareZoom(_hardwareZoomFor(_currentZoomLevel), force: true);
        }
        _maybeSwitchPhysicalBackLens(_currentZoomLevel);
        if (_isZoomDialExpanded) {
          _scheduleZoomDialCollapse();
        }
      }
    }
    if (_isDraggingEv) {
      setState(() => _isDraggingEv = false);
      _scheduleFocusAutoHide();
    }
    if (!hadPinch &&
        !modeSwiped &&
        swipeAxis != 1 &&
        !_isRecordingVideo &&
        !_isCapturing &&
        !_isBurstRunning) {
      final vx = details.velocity.pixelsPerSecond.dx;
      final vy = details.velocity.pixelsPerSecond.dy;
      if (vx.abs() >= 380.0 && vx.abs() > vy.abs() * 1.5) {
        unawaited(_stepCameraMode(vx < 0 ? 1 : -1));
      }
    }
  }

  Future<void> _stepCameraMode(int delta) async {
    const order = <CameraMode>[
      CameraMode.photo,
      CameraMode.video,
      CameraMode.compare,
      CameraMode.scan,
    ];
    final idx = order.indexOf(_cameraMode);
    if (idx < 0) return;
    final nextIdx = (idx + delta).clamp(0, order.length - 1);
    if (nextIdx == idx) return;
    await _switchCameraMode(order[nextIdx]);
  }

  void _handleZoomDialDragStart(DragStartDetails details) {
    if (!_canZoom) return;
    _zoomGlideAnim.stop();
    _zoomFlingAnim.stop();
    _cancelNativeZoomAnimation();
    _zoomCollapseTimer?.cancel();
    _isDraggingZoomDial = true;
    _syncZoomActiveNotifier();
    _vernierRawZoom = _currentZoomLevel;
    if (!_isZoomDialExpanded) {
      HapticFeedback.selectionClick();
      _isZoomDialExpanded = true;
    }
    if (_isBottomQuickMenuOpen) _closeBottomQuickMenu();
    if (_isFilterBarOpen && mounted) {
      setState(() => _isFilterBarOpen = false);
    }
  }

  void _handleZoomDialDragUpdate(DragUpdateDetails details) {
    if (!_canZoom) return;
    final dampedDelta = details.delta.dx * 0.62;
    final nextU =
        (_zoomToLogNorm(_vernierRawZoom) - dampedDelta / _vernierTrackWidth)
            .clamp(0.0, 1.0);
    _vernierRawZoom = _logNormToZoom(nextU);
    final displayZoom = _applyOpticalDetent(_vernierRawZoom);
    _setZoomLevelLive(displayZoom, expandDial: true, emitTick: true);
  }

  void _handleZoomDialDragEnd(DragEndDetails details) {
    final vx = details.velocity.pixelsPerSecond.dx;
    if (_canZoom && vx.abs() > 220.0 && mounted) {
      _isDraggingZoomDial = false;
      final startU = _zoomToLogNorm(_vernierRawZoom);
      final velU = (-vx * 0.72 / _vernierTrackWidth).clamp(-1.2, 1.2);
      final sim = FrictionSimulation(
        0.14,
        startU,
        velU,
        tolerance: const Tolerance(distance: 0.002, velocity: 0.02),
      );
      _zoomCollapseTimer?.cancel();
      _zoomFlingAnim.animateWith(sim);
      _syncZoomActiveNotifier();
      return;
    }
    _finishZoomDialDrag();
  }

  void _handleZoomDialDragCancel() {
    _finishZoomDialDrag();
  }

  void _finishZoomDialDrag() {
    if (!_isDraggingZoomDial && !_isZoomDialExpanded && !_zoomFlingAnim.isAnimating) {
      return;
    }
    _isDraggingZoomDial = false;
    _syncZoomActiveNotifier();
    final snapStop =
        _findMagneticOpticalStop(_currentZoomLevel, maxLogDist: 0.06);
    if (snapStop != null &&
        (snapStop - _currentZoomLevel).abs() > 0.005 &&
        !_needsPhysicalLensSwitchFor(snapStop)) {
      _vernierRawZoom = snapStop;
      _emitZoomHaptic(opticalStop: true);
      _animateZoomTo(snapStop, expandDial: true, emitTick: false);
      return;
    }
    _maybeSwitchPhysicalBackLens(_currentZoomLevel);
    if (_hasHardwareZoom) {
      _applyHardwareZoom(
        _hardwareZoomFor(_currentZoomLevel),
        force: true,
      );
    }
    if (_isZoomDialExpanded) {
      _scheduleZoomDialCollapse();
    }
  }

  // ===========================================================================
  // Instant Capture, Video Recording & Background Processing
  // ===========================================================================

  Future<void> _switchCameraMode(CameraMode mode) async {
    if (_countdownRemaining > 0) _cancelCountdown();
    if (_cameraMode == mode || _isRecordingVideo || _isCapturing || _isBurstRunning) {
      return;
    }
    final prevMode = _cameraMode;
    _closeQuickTools();
    _zoomCollapseTimer?.cancel();
    _cancelNativeZoomAnimation();
    HapticFeedback.selectionClick();
    setState(() {
      _cameraMode = mode;
      _ghostEnabled = mode == CameraMode.compare;
      if (prevMode == CameraMode.compare &&
          mode != CameraMode.compare &&
          _sessionReviewStore.ghostEnabled) {
        _sessionReviewStore.exitGhost();
      }
      if (prevMode == CameraMode.compare || mode == CameraMode.compare) {
        _ghostPhotoPath = null;
        _ghostMeasuredPath = null;
        _ghostMeasuredSize = null;
        _pendingCompareBeforeSnapshot = null;
        _comparePresetLoadEpoch++;
        _isComparePickerOpen = mode == CameraMode.compare;
      }
      _isFilterBarOpen = false;
      _isRatioBarOpen = false;
      _isZoomDialExpanded = false;
      if (prevMode == CameraMode.video &&
          (_isVideoTorchOn || _currentFlashMode == FlashMode.torch)) {
        _isVideoTorchOn = false;
        _currentFlashMode = FlashMode.off;
      }
      if (mode == CameraMode.video && _isFrontCameraActive && !_hasFlash) {
        _isVideoTorchOn = false;
        _isFlashBarOpen = false;
      }
    });
    if (mode == CameraMode.video && !_isDemoMode) {
      try {
        // Check silently without showing an OS prompt when merely swiping past
        // Video mode; Microphone permission is requested just-in-time on Record.
        _cachedMicGranted = await Permission.microphone.isGranted;
      } catch (_) {}
    }
    if (prevMode == CameraMode.video && _isCameraInitialized && !_isDemoMode) {
      if (_useNativeAndroidCamera) {
        unawaited(NativeCameraService.instance.setFlashMode('off'));
      } else if (_controller != null) {
        unawaited(_quietly(() => _controller!.setFlashMode(FlashMode.off)));
      }
    }
    _modeSwitchAnim.forward(from: 0.0);
    if (mode == CameraMode.compare) {
      _isComparePickerOpen = _ghostPhotoPath == null;
      unawaited(_loadCompareRecentPhotos());
      if (_ghostPhotoPath != null) {
        _showMicroToast(AppStrings.t('Chế độ đối chiếu', 'Comparison mode'));
      }
    } else if (mode == CameraMode.scan) {
      final n = _pendingScanPages.length;
      _showMicroToast(
        n == 0
            ? AppStrings.t('Căn tài liệu vào khung để quét', 'Align document in frame to scan')
            : AppStrings.t(
                'Đang quét: $n trang',
                n == 1 ? 'Scanning: 1 page' : 'Scanning: $n pages',
              ),
      );
    }
    if (_useNativeAndroidCamera && !_isDemoMode && _cameras.isNotEmpty) {
      final enteringVideo =
          mode == CameraMode.video && prevMode != CameraMode.video;
      final leavingVideo =
          prevMode == CameraMode.video && mode != CameraMode.video;
      if ((enteringVideo || leavingVideo) && !_isInitializingCamera) {
        _pendingLensSwitchZoom = _currentZoomLevel;
        unawaited(_setupCameraController(
          _cameras[_selectedCameraIndex],
          forceEnableAudio: enteringVideo ? (_cachedMicGranted ?? false) : null,
          softReinit: true,
        ));
      }
      return;
    }
    if (mode == CameraMode.video &&
        !_isDemoMode &&
        !_isRequestingMicPermission) {
      _isRequestingMicPermission = true;
      try {
        // Keep microphone permission strictly just-in-time on Record (never
        // slam an OS prompt when merely swiping past Video toward Compare/Scan).
        final bool hasAudio =
            (_cachedMicGranted ?? false) || (_controller?.enableAudio ?? false);
        final wantsAudio = hasAudio && !_isVideoAudioMuted;
        if (_cameraMode == CameraMode.video &&
            !_isRecordingVideo &&
            !_isAppPaused &&
            mounted) {
          final desiredQuality = SettingsController.instance.clampVideoQuality(
            SettingsController.instance.settings.videoQuality,
          );
          final targetPreset = desiredQuality.resolutionPreset;
          final needsAudioReinit =
              wantsAudio && _controller != null && !_controller!.enableAudio;
          final needsVideoQualityReinit = _controller != null &&
              ((!_isAndroid && _activeAppliedPreset != targetPreset) ||
                  (desiredQuality == VideoQualityPreset.hd720 &&
                      _activeAppliedPreset != ResolutionPreset.high &&
                      _activeAppliedPreset != ResolutionPreset.medium));
          if (_isInitializingCamera) {
            if (needsAudioReinit) _pendingAudioEnableAfterInit = true;
          } else if ((needsAudioReinit || needsVideoQualityReinit) &&
              _cameras.isNotEmpty) {
            await _setupCameraController(
              _cameras[_selectedCameraIndex],
              forceEnableAudio: wantsAudio ? true : null,
              softReinit: true,
            );
          } else {
            _activeVideoQuality = desiredQuality;
            if (_activeAppliedPreset != targetPreset &&
                desiredQuality == VideoQualityPreset.uhd4k &&
                _activeAppliedPreset != ResolutionPreset.max &&
                _activeAppliedPreset != ResolutionPreset.ultraHigh &&
                _cameras.isNotEmpty) {
              await _setupCameraController(
                _cameras[_selectedCameraIndex],
                forceEnableAudio: wantsAudio ? true : null,
                softReinit: true,
              );
            }
          }
        }
      } finally {
        _isRequestingMicPermission = false;
      }
    } else if (prevMode == CameraMode.video &&
        mode != CameraMode.video &&
        !_isDemoMode &&
        !_isInitializingCamera &&
        _cameras.isNotEmpty &&
        ((!_isAndroid && _activeAppliedPreset != ResolutionPreset.max) ||
            _activeAppliedPreset == ResolutionPreset.high ||
            _activeAppliedPreset == ResolutionPreset.medium)) {
      unawaited(
        _setupCameraController(
          _cameras[_selectedCameraIndex],
          softReinit: true,
        ).whenComplete(() {
          if (Platform.isIOS && _cameraMode != CameraMode.video) {
            unawaited(
              _quietly(() => _audioCh.invokeMethod<void>('resetAudioSession')),
            );
          }
        }),
      );
    } else if (prevMode == CameraMode.video &&
        mode != CameraMode.video &&
        Platform.isIOS &&
        !_isDemoMode) {
      unawaited(_quietly(() => _audioCh.invokeMethod<void>('resetAudioSession')));
    }
  }

  void _applyDeviceSecurityResult(DeviceSecurityCheckResult res) {
    if (!mounted) return;
    _securityNotifier.value = res;
    if (res.isMockLocationDetected) {
      if (_countdownRemaining > 0) _cancelCountdown();
      _showSecurityBlockDialog();
    } else if (res.isCompliant && _isSecurityDialogOpen) {
      final dlgCtx = _securityDialogContext;
      if (dlgCtx != null && dlgCtx.mounted) {
        Navigator.of(dlgCtx).pop(true);
      }
    }
  }

  Future<DeviceSecurityCheckResult> _verifyAndEnforceDeviceSecurity({
    bool notifyIfStillBlocked = false,
  }) async {
    _securityCheckingNotifier.value = true;
    try {
      final res = await LocationService.instance.checkDeviceSecurityNow();
      if (!mounted) return res;
      _applyDeviceSecurityResult(res);
      if (notifyIfStillBlocked && !res.isCompliant) {
        _showMicroToast(
          res.violationReasons.isNotEmpty
              ? res.violationReasons.first
              : AppStrings.t('Thiết bị chưa đạt chuẩn giờ/GPS tự động', 'Device time/GPS auto-sync not verified'),
        );
      }
      return res;
    } finally {
      if (mounted) {
        _securityCheckingNotifier.value = false;
      }
    }
  }

  Future<bool> _ensureCompliantBeforeCapture() async {
    final res = await _verifyAndEnforceDeviceSecurity();
    if (!mounted) return false;
    if (res.isMockLocationDetected) {
      _showSecurityBlockDialog();
      return false;
    }
    if (!res.isCompliant) {
      final bypass = await _showSecurityBlockDialog(allowUnverifiedBypass: true);
      return bypass == true;
    }
    return true;
  }

  Future<bool?> _showSecurityBlockDialog({bool allowUnverifiedBypass = false}) async {
    if (_isSecurityDialogOpen || !mounted) return false;
    _isSecurityDialogOpen = true;
    return await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (dialogCtx) {
        _securityDialogContext = dialogCtx;
        final c = dialogCtx.fulook;
        return PopScope(
          canPop: false,
          child: ValueListenableBuilder<DeviceSecurityCheckResult>(
            valueListenable: _securityNotifier,
            builder: (ctx, sec, _) {
              final isHardBlock = sec.isMockLocationDetected || !allowUnverifiedBypass;
              final reasons = sec.violationReasons;
              return AlertDialog(
                key: const ValueKey('security_gate_dialog'),
                backgroundColor: c.bgCard,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(color: c.danger.withValues(alpha: 0.45)),
                ),
                title: Row(
                  children: [
                    Icon(Icons.gpp_maybe_rounded, color: c.danger, size: 24),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        isHardBlock
                            ? AppStrings.t('Cảnh báo gian lận thời gian / GPS', 'Time / GPS Tampering Alert')
                            : AppStrings.t('Lưu ý xác thực thời gian / GPS', 'Time / GPS Verification Notice'),
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isHardBlock
                            ? AppStrings.t('Tắt ứng dụng giả lập GPS / Fake GPS và bật tự động Ngày & Giờ cùng Vị trí thật để tiếp tục chụp.', 'Disable Fake GPS / mock location apps and enable automatic Date & Time and real Location to continue.')
                            : AppStrings.t('Thời gian thiết bị có dấu hiệu lệch chuẩn. Bạn có thể bật Giờ tự động hoặc tiếp tục chụp không xác thực.', 'Device clock appears out of sync. Enable Automatic Time or continue capturing unverified.'),
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                        if (reasons.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          for (final reason in reasons)
                            Container(
                              width: double.infinity,
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: c.danger.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    Icons.error_outline_rounded,
                                    color: c.danger,
                                    size: 16,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      reason,
                                      style: TextStyle(
                                        color: c.ink,
                                        fontSize: 12.5,
                                        height: 1.35,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                  actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  actions: [
                    SizedBox(
                      width: double.infinity,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (sec.needsDateSettings) ...[
                            ElevatedButton.icon(
                              key: const ValueKey(
                                'security_open_date_settings_btn',
                              ),
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                unawaited(
                                  LocationService.instance
                                      .openSystemDateSettings(),
                                );
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: c.skyDeep,
                                foregroundColor: c.onAccent,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: const Icon(
                                Icons.schedule_rounded,
                                size: 18,
                              ),
                              label: Text(AppStrings.t('Mở Cài đặt Ngày & Giờ', 'Open Date & Time Settings')),
                            ),
                            const SizedBox(height: 8),
                          ],
                          if (sec.needsLocationSettings) ...[
                            ElevatedButton.icon(
                              key: const ValueKey(
                                'security_open_location_settings_btn',
                              ),
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                unawaited(
                                  LocationService.instance
                                      .openSystemLocationSettings(),
                                );
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: c.skyDeep,
                                foregroundColor: c.onAccent,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: const Icon(
                                Icons.location_on_outlined,
                                size: 18,
                              ),
                              label: Text(AppStrings.t('Mở Cài đặt GPS / Vị trí', 'Open GPS / Location Settings')),
                            ),
                            const SizedBox(height: 8),
                          ],
                          if (sec.needsDeveloperSettings) ...[
                            ElevatedButton.icon(
                              key: const ValueKey(
                                'security_open_developer_settings_btn',
                              ),
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                unawaited(
                                  LocationService.instance
                                      .openSystemDeveloperSettings(),
                                );
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: c.danger,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: const Icon(
                                Icons.developer_mode_rounded,
                                size: 18,
                              ),
                              label: Text(AppStrings.t('Mở Tùy chọn nhà phát triển', 'Open Developer Options')),
                            ),
                            const SizedBox(height: 8),
                          ],
                          ValueListenableBuilder<bool>(
                            valueListenable: _securityCheckingNotifier,
                            builder: (_, checking, _) => OutlinedButton.icon(
                              key: const ValueKey('security_recheck_btn'),
                              onPressed: checking
                                  ? null
                                  : () {
                                      HapticFeedback.selectionClick();
                                      unawaited(
                                        _verifyAndEnforceDeviceSecurity(
                                          notifyIfStillBlocked: true,
                                        ),
                                      );
                                    },
                              style: OutlinedButton.styleFrom(
                                foregroundColor: c.ink,
                                side: BorderSide(color: c.hairline),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: Icon(
                                checking
                                    ? Icons.hourglass_top_rounded
                                    : Icons.refresh_rounded,
                                size: 18,
                              ),
                              label: Text(
                                checking
                                    ? AppStrings.t('Đang kiểm tra...', 'Checking...')
                                    : AppStrings.t('Kiểm tra lại', 'Re-check'),
                              ),
                            ),
                          ),
                          if (!sec.isMockLocationDetected && allowUnverifiedBypass) ...[
                            const SizedBox(height: 8),
                            TextButton(
                              key: const ValueKey('security_continue_unverified_btn'),
                              onPressed: () => Navigator.of(dialogCtx).pop(true),
                              child: Text(
                                AppStrings.t('Tiếp tục chụp (không xác thực GPS/giờ)', 'Continue capture (unverified GPS/time)'),
                                style: TextStyle(
                                  color: c.ink2,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          );
        },
      ).whenComplete(() {
        _isSecurityDialogOpen = false;
        _securityDialogContext = null;
      });
  }

  void _onShutterPressed() {
    _closeQuickTools();
    _collapseZoomDialNow();
    if (_cameraMode == CameraMode.video) {
      if (_isRecordingVideo) {
        _toggleVideoRecording();
      } else {
        unawaited(_onShutterPressedGuarded());
      }
      return;
    }
    if (_countdownRemaining > 0) {
      _cancelCountdown();
      return;
    }
    if (_isBurstRunning) return;
    unawaited(_onShutterPressedGuarded());
  }

  Future<void> _revertProStampToFree() async {
    await ProService.revertProCaptureSettingsToFree();
    if (mounted) {
      _showMicroToast(AppStrings.t('Đã quay lại cài đặt Free — sẵn sàng chụp', 'Switched back to Free settings — ready to shoot'));
    }
  }

  void _showRevertToFreePrompt() {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF111827),
          elevation: 8,
          margin: const EdgeInsets.fromLTRB(14, 0, 14, 152),
          padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0x55FBBF24), width: 1),
          ),
          duration: const Duration(seconds: 4),
          content: Row(
            children: [
              const Icon(
                Icons.workspace_premium_rounded,
                color: Color(0xFFFBBF24),
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppStrings.t('Bạn đang xem thử chế độ Pro', 'You are previewing Pro mode'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      AppStrings.t('Chuyển về bản Tiêu chuẩn để chụp ngay', 'Switch to Standard to capture now'),
                      style: TextStyle(
                        color: Color(0xFFCBD5E1),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          action: SnackBarAction(
            label: AppStrings.t('Dùng miễn phí', 'Use Free'),
            textColor: const Color(0xFFFBBF24),
            onPressed: () => unawaited(_revertProStampToFree()),
          ),
        ),
      );
  }

  Future<void> _onShutterPressedGuarded() async {
    if (_isSecurityCheckPending) return;
    _isSecurityCheckPending = true;
    try {
      final sec = LocationService.instance.currentDeviceSecurity;
      final canFastPath = sec.isCompliant &&
          DateTime.now().difference(sec.checkedAt).inSeconds < 30;
      if (!canFastPath && !await _ensureCompliantBeforeCapture()) return;
      if (!mounted) return;
      final currentSettings = SettingsController.instance.settings;
      final requiresProToCapture = _cameraMode != CameraMode.scan &&
          !ProService.instance.isPro &&
          ProService.hasProOnlyStampSettings(currentSettings);
      if (requiresProToCapture) {
        if (!await ProService.requirePro(
          context,
          featureTitle: ProService.proStampFeatureSummary(currentSettings),
          onSwitchToFree: () => unawaited(_revertProStampToFree()),
        )) {
          if (mounted &&
              !ProService.instance.isPro &&
              ProService.hasProOnlyStampSettings(
                SettingsController.instance.settings,
              )) {
            _showRevertToFreePrompt();
          }
          return;
        }
        if (!mounted) return;
      }
      if (_cameraMode == CameraMode.video) {
        await _toggleVideoRecording();
        return;
      }
      final settings = SettingsController.instance.settings;
      final secs = settings.timerSeconds;
      if (secs > 0) {
        _startCountdown(secs);
      } else {
        await _executePhotoCapture(skipSecurityPreCheck: true);
      }
    } finally {
      _isSecurityCheckPending = false;
    }
  }

  void _startCountdown(int seconds) {
    _closeQuickTools();
    final total = seconds.clamp(1, 30);
    _countdownTotalSeconds = total;
    _countdownTicks = 0;
    _countdownStopwatch = Stopwatch()..start();
    setState(() => _countdownRemaining = total);
    _syncDualPreviewLiveState();
    _playTickAudio();
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(milliseconds: 100), (t) {
      if (!mounted) {
        t.cancel();
        _countdownStopwatch?.stop();
        _countdownStopwatch = null;
        return;
      }
      final sw = _countdownStopwatch;
      if (sw == null) {
        t.cancel();
        _countdownTimer = null;
        return;
      }
      _countdownTicks++;
      // Combine monotonic wall-clock elapsed time (zero drift across fold,
      // unfold, or rotation transitions) with timer ticks for test determinism.
      final elapsedMs = math.max(sw.elapsedMilliseconds, _countdownTicks * 100);
      final remaining = (_countdownTotalSeconds - (elapsedMs ~/ 1000))
          .clamp(0, _countdownTotalSeconds);
      if (remaining <= 0) {
        t.cancel();
        _countdownTimer = null;
        _countdownStopwatch?.stop();
        _countdownStopwatch = null;
        _countdownTotalSeconds = 0;
        _countdownTicks = 0;
        setState(() => _countdownRemaining = 0);
        _syncDualPreviewLiveState();
        if (!_isAppPaused &&
            !_isRoutePaused &&
            _cameraMode != CameraMode.video &&
            !_isRecordingVideo) {
          unawaited(_executePhotoCapture());
        }
      } else if (remaining != _countdownRemaining) {
        setState(() => _countdownRemaining = remaining);
        _syncDualPreviewLiveState();
        _playTickAudio();
      }
    });
  }

  Future<void> _executePhotoCapture({bool skipSecurityPreCheck = false}) async {
    if (_cameraMode == CameraMode.scan) {
      await _captureScanPhoto(skipSecurityCheck: skipSecurityPreCheck);
      return;
    }
    final currentSettings = SettingsController.instance.settings;
    if (!ProService.instance.isPro &&
        ProService.hasProOnlyStampSettings(currentSettings)) {
      if (!await ProService.requirePro(
        context,
        featureTitle: ProService.proStampFeatureSummary(currentSettings),
        onSwitchToFree: () => unawaited(_revertProStampToFree()),
      )) {
        if (mounted &&
            !ProService.instance.isPro &&
            ProService.hasProOnlyStampSettings(
              SettingsController.instance.settings,
            )) {
          _showRevertToFreePrompt();
        }
        return;
      }
      if (!mounted) return;
    }
    if (SettingsController.instance.settings.burstMode) {
      await _captureBurst(skipSecurityPreCheck: skipSecurityPreCheck);
    } else {
      await _captureSinglePhoto(skipSecurityCheck: skipSecurityPreCheck);
    }
  }

  Future<Uint8List> _buildDemoScanSampleBytes() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 320, 440),
      Paint()..color = const Color(0xFFF8FAFC),
    );
    canvas.drawRect(
      const Rect.fromLTWH(28, 36, 264, 368),
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill,
    );
    canvas.drawRect(
      const Rect.fromLTWH(28, 36, 264, 368),
      Paint()
        ..color = const Color(0xFF0F172A)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
    final linePaint = Paint()..color = const Color(0xFF334155);
    for (int i = 0; i < 6; i++) {
      canvas.drawRect(
        Rect.fromLTWH(48, 72.0 + i * 32.0, i == 0 ? 150.0 : 216.0, 10),
        linePaint,
      );
    }
    final picture = recorder.endRecording();
    ui.Image? imgObj;
    try {
      imgObj = await picture.toImage(320, 440);
      final data = await imgObj.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    } finally {
      imgObj?.dispose();
      picture.dispose();
    }
  }

  Future<void> _captureScanPhoto({bool skipSecurityCheck = false}) async {
    _closeQuickTools();
    if (!skipSecurityCheck && !await _ensureCompliantBeforeCapture()) {
      return;
    }
    if (_isDemoMode) {
      HapticFeedback.heavyImpact();
      unawaited(_playShutterAudio());
      _shutterFlashAnim.forward(from: 0.0);
      final demoBytes = await _buildDemoScanSampleBytes();
      await _openScanReviewWithBytes(demoBytes);
      return;
    }
    if ((!_useNativeAndroidCamera && _controller == null) ||
        !_isCameraInitialized ||
        _isCapturing ||
        _isCameraBusy) {
      return;
    }

    setState(() => _isCapturing = true);
    HapticFeedback.heavyImpact();
    unawaited(_playShutterAudio());
    _shutterFlashAnim.forward(from: 0.0);

    File? rawTemp;
    try {
      final scanQuarterTurns =
          _effectiveQuarterTurnsFor(_aspectTargetGeo?.isLandscape ?? false);
      await _applyCaptureOrientationLock();
      final XFile rawFile;
      if (_useNativeAndroidCamera) {
        if (!_showFocusEvOverlay && _hasCustomTapFocusPoint) {
          _hasCustomTapFocusPoint = false;
          await NativeCameraService.instance.clearFocusPoint();
        }
        if (_hasFlash) {
          await NativeCameraService.instance.setFlashMode(_currentFlashMode.name);
        }
        final path = await NativeCameraService.instance.takePicture();
        if (path == null || path.isEmpty) {
          throw StateError('Native capture failed');
        }
        rawFile = XFile(path);
      } else {
        if (!mounted || _isAppPaused) return;
        final c = _controller;
        if (c == null || !c.value.isInitialized) {
          throw StateError('Camera unavailable');
        }
        if (!_showFocusEvOverlay && _hasCustomTapFocusPoint) {
          _hasCustomTapFocusPoint = false;
          await _quietly(() => c.setFocusPoint(null));
          await _quietly(() => c.setFocusMode(FocusMode.auto));
        }
        if (_hasFlash) {
          await _quietly(() => c.setFlashMode(_currentFlashMode));
        }
        rawFile = await c.takePicture();
      }
      await _restorePreviewOrientationAfterCapture();
      rawTemp = File(rawFile.path);
      var bytes = await rawFile.readAsBytes();
      if (!_useNativeAndroidCamera && scanQuarterTurns != 0) {
        bytes = await WatermarkService.instance.rotateImageBytesQuarterTurns(
          bytes,
          scanQuarterTurns,
        );
      }
      if (mounted) {
        setState(() => _isCapturing = false);
      } else {
        _isCapturing = false;
      }
      await _openScanReviewWithBytes(bytes);
    } catch (e) {
      if (mounted) {
        setState(() => _isCapturing = false);
        _showMicroToast(
          FulookFeedback.friendlyError(
            e,
            fallback: AppStrings.t('Không thể quét tài liệu, vui lòng thử lại.', 'Unable to scan document, please try again.'),
          ),
        );
      } else {
        _isCapturing = false;
      }
    } finally {
      await _restorePreviewOrientationAfterCapture();
      await _deleteQuietly(rawTemp);
    }
  }

  Future<void> _openPendingScanBatchReview() async {
    if (!mounted || _pendingScanPages.isEmpty) return;
    final last = _pendingScanPages.last;
    final earlier = _pendingScanPages.length > 1
        ? List<Uint8List>.from(
            _pendingScanPages.sublist(0, _pendingScanPages.length - 1),
          )
        : <Uint8List>[];
    await _openScanReviewWithBytes(last, existingPagesOverride: earlier);
  }

  Future<void> _confirmClearScanBatch() async {
    if (!mounted || _pendingScanPages.isEmpty) return;
    final n = _pendingScanPages.length;
    final c = context.fulook;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          AppStrings.t('Xóa $n trang đang quét?', n == 1 ? 'Clear 1 scanned page?' : 'Clear $n scanned pages?'),
          style: TextStyle(color: c.ink, fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          AppStrings.t(
            'Các trang tạm chưa lưu sẽ bị bỏ đi.',
            'Unsaved pages in this scan batch will be discarded.',
          ),
          style: TextStyle(color: c.ink2, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(AppStrings.t('Hủy', 'Cancel'), style: TextStyle(color: c.ink2)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              AppStrings.t('Xóa', 'Clear'),
              style: TextStyle(color: c.danger, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      HapticFeedback.selectionClick();
      setState(() => _pendingScanPages.clear());
      _showMicroToast(AppStrings.t('Đã xóa trang quét tạm', 'Cleared temporary scan pages'));
    }
  }

  Future<void> _openScanReviewWithBytes(
    Uint8List imageBytes, {
    List<Uint8List>? existingPagesOverride,
  }) async {
    if (!mounted || imageBytes.isEmpty) return;
    final loc = LocationService.instance;
    final pos = _currentPosition ?? loc.currentPosition;
    final addr = _currentAddress ?? loc.currentAddress;
    final heading = _compassHeadingNotifier.value ?? loc.effectiveHeading(pos);

    _pauseCameraSensorsForRoute();
    await _unlockOrientations();
    ScanReviewResult? result;
    try {
      if (!mounted) return;
      result = await Navigator.of(context).push<ScanReviewResult>(
        FulookTransitions.verticalSheetRoute<ScanReviewResult>(
          page: ScanReviewScreen(
            initialImageBytes: imageBytes,
            existingPages: existingPagesOverride ?? List<Uint8List>.from(_pendingScanPages),
            initialEnhanceMode: _defaultScanEnhanceMode,
            position: pos,
            address: addr,
            compassHeading: heading,
            gnss: _currentGnss,
            env: _currentEnv,
          ),
        ),
      );
    } finally {
      if (mounted) {
        await _lockPortrait();
        _resumeCameraSensorsForRoute();
      }
    }
    if (!mounted || result == null) return;
    final scanResult = result;

    switch (scanResult.outcome) {
      case ScanReviewOutcome.addMorePages:
        final kept = scanResult.scannedPages.length;
        setState(() {
          _pendingScanPages
            ..clear()
            ..addAll(scanResult.scannedPages);
        });
        _showMicroToast(
          AppStrings.t(
            'Đã giữ $kept trang — chụp tiếp trang mới',
            kept == 1 ? 'Kept 1 page — capture next page' : 'Kept $kept pages — capture next page',
          ),
        );
        break;
      case ScanReviewOutcome.savedImages:
        final savedCount = scanResult.savedFiles.length;
        final scanSavedAt = DateTime.now();
        final scanAddr = _currentAddress ?? LocationService.instance.currentAddress;
        for (final savedScanFile in scanResult.savedFiles) {
          _sessionReviewStore.beginCapture(
            capturedAt: scanSavedAt,
            tempFilePath: savedScanFile.path,
            initialStatus: SessionMediaStatus.saved,
            locationTitle: _extractFoldLocationTitle(scanAddr),
            locationSubtitle: _extractFoldLocationSubtitle(scanAddr, scanSavedAt),
          );
        }
        setState(() {
          _pendingScanPages.clear();
          if (savedCount > 0) {
            final last = scanResult.savedFiles.last;
            _latestThumbnailPath = last.path;
            _latestPhotoOnlyPath = last.path;
            _hasValidThumbnail = true;
            _sessionUnseenCaptures += savedCount;
          }
        });
        unawaited(_loadMediaSummary());
        if (savedCount > 0) {
          _showMicroToast(
            AppStrings.t(
              'Đã lưu $savedCount trang quét vào thư viện',
              savedCount == 1 ? 'Saved 1 scanned page to gallery' : 'Saved $savedCount scanned pages to gallery',
            ),
          );
        }
        break;
      case ScanReviewOutcome.exportedPdf:
        setState(() => _pendingScanPages.clear());
        _showMicroToast(AppStrings.t('Đã xuất PDF tài liệu quét', 'Exported scanned PDF document'));
        break;
      case ScanReviewOutcome.cancelled:
        break;
    }
  }

  Future<void> _startHoldBurstCapture() async {
    if (_isBurstRunning ||
        _isHoldBurstActive ||
        _isCapturing ||
        _isCameraBusy ||
        _isRecordingVideo ||
        _countdownRemaining > 0 ||
        _cameraMode != CameraMode.photo) {
      return;
    }
    final sec = LocationService.instance.currentDeviceSecurity;
    final canFastPath = sec.isCompliant &&
        DateTime.now().difference(sec.checkedAt).inSeconds < 30;
    if (!canFastPath && !await _ensureCompliantBeforeCapture()) {
      return;
    }
    if (!mounted) return;
    final currentSettings = SettingsController.instance.settings;
    if (!ProService.instance.isPro &&
        ProService.hasProOnlyStampSettings(currentSettings)) {
      if (!await ProService.requirePro(
        context,
        featureTitle: ProService.proStampFeatureSummary(currentSettings),
        onSwitchToFree: () => unawaited(_revertProStampToFree()),
      )) {
        if (mounted &&
            !ProService.instance.isPro &&
            ProService.hasProOnlyStampSettings(
              SettingsController.instance.settings,
            )) {
          _showRevertToFreePrompt();
        }
        return;
      }
      if (!mounted) return;
    }
    _closeQuickTools();
    setState(() {
      _isHoldBurstActive = true;
      _isBurstRunning = true;
    });
    int captured = 0;
    const int maxHoldShots = 30;
    const int intervalMs = 220;
    try {
      while (_isHoldBurstActive &&
          mounted &&
          !_isAppPaused &&
          !_isRoutePaused &&
          _cameraMode == CameraMode.photo &&
          !_isRecordingVideo &&
          captured < maxHoldShots) {
        final ok = await _captureSinglePhoto(
          showDemoToast: false,
          skipSecurityCheck: true,
        );
        if (!ok) break;
        captured += 1;
        if (mounted && _isHoldBurstActive) {
          _showMicroToast(
            AppStrings.t(
              'Đang chụp liên tiếp ($captured)...',
              'Burst shooting ($captured)...',
            ),
          );
        }
        if (!_isHoldBurstActive || captured >= maxHoldShots) break;
        await Future<void>.delayed(
          Duration(milliseconds: _isDemoMode ? 120 : intervalMs),
        );
      }
      if (mounted && captured > 0) {
        _showMicroToast(
          AppStrings.t('Đã chụp $captured ảnh', 'Captured $captured photos'),
        );
      }
    } finally {
      _isHoldBurstActive = false;
      if (mounted) {
        setState(() => _isBurstRunning = false);
      } else {
        _isBurstRunning = false;
      }
    }
  }

  void _stopHoldBurstCapture() {
    if (!_isHoldBurstActive) return;
    _isHoldBurstActive = false;
  }

  Future<void> _captureBurst({bool skipSecurityPreCheck = false}) async {
    if (_isBurstRunning ||
        _isCapturing ||
        _isCameraBusy ||
        _isRecordingVideo ||
        _cameraMode == CameraMode.video) {
      return;
    }
    _closeQuickTools();
    setState(() => _isBurstRunning = true);
    int captured = 0;
    try {
      for (int i = 1; i <= 3; i++) {
        if (!mounted ||
            _isAppPaused ||
            _isRoutePaused ||
            _cameraMode == CameraMode.video ||
            _isRecordingVideo) {
          break;
        }
        _showMicroToast(AppStrings.t('Đang chụp liên tiếp $i/3...', 'Burst capture $i/3...'));
        final ok = await _captureSinglePhoto(
          showDemoToast: false,
          skipSecurityCheck: skipSecurityPreCheck && i > 1,
        );
        if (!ok) break;
        captured += 1;
        if (i < 3) {
          await Future<void>.delayed(
            Duration(milliseconds: _isDemoMode ? 90 : 35),
          );
        }
      }
      if (mounted && captured > 0) {
        _showMicroToast(
          captured == 3 ? AppStrings.t('Đã chụp 3 ảnh', 'Captured 3 photos') : AppStrings.t('Đã chụp $captured ảnh', 'Captured $captured photos'),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isBurstRunning = false);
      } else {
        _isBurstRunning = false;
      }
    }
  }

  void _cancelCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _countdownStopwatch?.stop();
    _countdownStopwatch = null;
    _countdownTotalSeconds = 0;
    _countdownTicks = 0;
    if (mounted && _countdownRemaining != 0) {
      setState(() => _countdownRemaining = 0);
      _syncDualPreviewLiveState();
      HapticFeedback.lightImpact();
      _showMicroToast(AppStrings.t('Đã hủy hẹn giờ', 'Timer cancelled'));
    }
  }

  String? _cachedPreviewHashSeed;
  String? _cachedPreviewHashValue;

  /// Deterministic pre-encode SHA-256 preview fingerprint for live HUD & video
  /// overlay; final saved media files get exact post-write SHA-256 & seals in
  /// [StorageService].
  String _computePreviewShortHash(
    SettingsModel settings,
    Position? pos,
    DateTime ts,
  ) {
    final seed =
        '${pos?.latitude.toStringAsFixed(4) ?? '0'}|${pos?.longitude.toStringAsFixed(4) ?? '0'}|${ts.year}${ts.month}${ts.day}${ts.hour}${ts.minute}|${settings.projectName}';
    if (seed == _cachedPreviewHashSeed && _cachedPreviewHashValue != null) {
      return _cachedPreviewHashValue!;
    }
    final computed = StorageService.shortSha256(
      StorageService.computeBytesSha256(Uint8List.fromList(utf8.encode(seed))),
    );
    _cachedPreviewHashSeed = seed;
    _cachedPreviewHashValue = computed;
    return computed;
  }

  MediaMetadata _buildMediaMetadata({
    required DateTime timestamp,
    required SettingsModel settings,
    required Position? position,
    required String? address,
    required double? compassHeading,
    required GnssSnapshot gnss,
    required double zoomLevel,
    required bool burnedIn,
  }) {
    final resolvedAddress = (address ?? '').trim();
    return MediaMetadata(
      timestamp: timestamp,
      latitude: position?.latitude,
      longitude: position?.longitude,
      altitude: LocationService.effectiveAltitude(position),
      accuracy: position?.accuracy,
      heading: compassHeading,
      address: resolvedAddress.isNotEmpty ? resolvedAddress : address,
      appName: settings.appName,
      showAppName: settings.showAppName,
      customNote: settings.customNote,
      showCustomNote: settings.showCustomNote,
      watermarkPosition: settings.watermarkPosition,
      burnedIn: burnedIn,
      projectName: settings.projectName,
      inspectorName: settings.inspectorName,
      zoomLevel: zoomLevel,
      aspectRatio: settings.aspectRatio.displayName,
      watermarkStyle: settings.watermarkStyle,
      coordinateFormat: settings.coordinateFormat.name,
      satelliteSummary:
          gnss.totalCount > 0 ? '${gnss.usedCount}/${gnss.totalCount} sat' : null,
    );
  }

  Future<void> _deleteQuietly(File? file) async {
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  void _launchFlyToGalleryAnimation({
    String? imagePath,
    Uint8List? memoryBytes,
    bool isDemo = false,
  }) {
    if (!mounted) return;
    final geo = _aspectTargetGeo;
    Rect vf = geo?.vfRect ?? const Rect.fromLTWH(20, 120, 280, 360);
    final stackBox =
        _stageStackKey.currentContext?.findRenderObject() as RenderBox?;
    final vfBox =
        _viewfinderStageKey.currentContext?.findRenderObject() as RenderBox?;
    if (stackBox != null &&
        vfBox != null &&
        stackBox.hasSize &&
        vfBox.hasSize) {
      final vfTopLeft = stackBox.globalToLocal(
        vfBox.localToGlobal(Offset.zero),
      );
      vf = vfTopLeft & vfBox.size;
    }
    final startSide = math.min(96.0, vf.width * 0.28).clamp(56.0, 96.0);
    final startRect = Rect.fromCenter(
      center: vf.center,
      width: startSide,
      height: startSide * 1.24,
    );

    Rect endRect = Rect.fromLTWH(
      28.0,
      (geo?.screenH ?? 700.0) - (geo?.safeBottom ?? 0.0) - 86.0,
      46.0,
      46.0,
    );
    final thumbBox =
        _galleryThumbKey.currentContext?.findRenderObject() as RenderBox?;
    if (stackBox != null &&
        thumbBox != null &&
        stackBox.hasSize &&
        thumbBox.hasSize) {
      final globalTopLeft = thumbBox.localToGlobal(Offset.zero);
      final localTopLeft = stackBox.globalToLocal(globalTopLeft);
      endRect = localTopLeft & thumbBox.size;
    }

    final ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    final flight = _FlyingThumbFlight(
      id: ++_nextFlightId,
      imagePath: imagePath,
      memoryBytes: memoryBytes,
      isDemo: isDemo,
      startRect: startRect,
      endRect: endRect,
      controller: ctrl,
    );
    ctrl.addStatusListener((status) {
      if (status == AnimationStatus.completed ||
          status == AnimationStatus.dismissed) {
        if (mounted) {
          setState(() => _flyingThumbs.removeWhere((f) => f.id == flight.id));
          _thumbPopAnim.forward(from: 0.0);
        } else {
          _flyingThumbs.removeWhere((f) => f.id == flight.id);
        }
        ctrl.dispose();
      }
    });
    setState(() => _flyingThumbs.add(flight));
    ctrl.forward();
  }

  Future<bool> _captureSinglePhoto({
    bool showDemoToast = true,
    bool skipSecurityCheck = false,
  }) async {
    _closeQuickTools();
    if (!skipSecurityCheck && !await _ensureCompliantBeforeCapture()) {
      return false;
    }
    if (_isDemoMode) {
      HapticFeedback.heavyImpact();
      unawaited(_playShutterAudio());
      _shutterFlashAnim.forward(from: 0.0);
      final now = DateTime.now();
      _sessionReviewStore.beginCapture(
        capturedAt: now,
        isDemo: true,
        initialStatus: SessionMediaStatus.saved,
        locationTitle: _extractFoldLocationTitle(
          _currentAddress ?? LocationService.instance.currentAddress,
        ),
        locationSubtitle: _extractFoldLocationSubtitle(
          _currentAddress ?? LocationService.instance.currentAddress,
          now,
        ),
      );
      _launchFlyToGalleryAnimation(isDemo: true);
      if (showDemoToast) _showMicroToast(AppStrings.t('Đã chụp (Demo)', 'Captured (Demo)'));
      return true;
    }
    if ((!_useNativeAndroidCamera && _controller == null) ||
        !_isCameraInitialized ||
        _isCapturing ||
        _isCameraBusy) {
      return false;
    }

    setState(() => _isCapturing = true);
    HapticFeedback.heavyImpact();
    unawaited(_playShutterAudio());
    _shutterFlashAnim.forward(from: 0.0);

    bool usedFrontScreenFlash = false;
    try {
      await _applyCaptureOrientationLock();
      final initAt = _cameraInitializedAt;
      if (initAt != null) {
        final sinceInitMs = DateTime.now().difference(initAt).inMilliseconds;
        if (sinceInitMs >= 0 && sinceInitMs < 220) {
          await Future<void>.delayed(
            Duration(milliseconds: 220 - sinceInitMs),
          );
        }
      }
      final lastShotAt = _lastTakePictureAt;
      if (lastShotAt != null) {
        final sinceShotMs = DateTime.now().difference(lastShotAt).inMilliseconds;
        if (sinceShotMs >= 0 && sinceShotMs < 120) {
          await Future<void>.delayed(
            Duration(milliseconds: 120 - sinceShotMs),
          );
        }
      }
      _lastTakePictureAt = DateTime.now();
      final bool isWideFoldCapture =
          (_lastFoldDecision?.usesFoldV2Shell ?? false) &&
              !(_lastFoldDecision?.isRearSelfieOuter ?? false);
      final captureQuarterTurns = isWideFoldCapture
          ? 0
          : _effectiveQuarterTurnsFor(_aspectTargetGeo?.isLandscape ?? false);
      final isFront = _isFrontCameraActive;
      final bool needFrontScreenFlash =
          isFront &&
          !_isRecordingVideo &&
          _cameraMode != CameraMode.video &&
          _selfieFillLight;
      if (needFrontScreenFlash) {
        usedFrontScreenFlash = true;
        if (mounted) {
          setState(() => _isFrontScreenFlashing = true);
        }
        unawaited(_setScreenBrightness(1.0));
        await Future<void>.delayed(const Duration(milliseconds: 220));
      }
      XFile rawFile;
      if (_useNativeAndroidCamera) {
        final path = await NativeCameraService.instance.takePicture();
        if (path == null || path.isEmpty) {
          throw StateError('Native capture returned empty path');
        }
        rawFile = XFile(path);
        if (!_showFocusEvOverlay && _hasCustomTapFocusPoint) {
          _hasCustomTapFocusPoint = false;
          unawaited(NativeCameraService.instance.clearFocusPoint());
        }
      } else {
        if (!mounted || _isAppPaused) return false;
        final c = _controller;
        if (c == null || !c.value.isInitialized) {
          throw StateError('Camera unavailable');
        }
        rawFile = await c.takePicture();
        try {
          final len = await File(rawFile.path).length();
          if (len < 4096 && mounted && c == _controller && c.value.isInitialized) {
            await Future<void>.delayed(const Duration(milliseconds: 120));
            rawFile = await c.takePicture();
          }
        } catch (_) {}
        if (!_showFocusEvOverlay && _hasCustomTapFocusPoint) {
          _hasCustomTapFocusPoint = false;
          unawaited(_quietly(() => c.setFocusPoint(null)));
          unawaited(_quietly(() => c.setFocusMode(FocusMode.auto)));
        }
      }
      await _restorePreviewOrientationAfterCapture();
      HapticFeedback.mediumImpact();

      final loc = LocationService.instance;
      final settings = SettingsController.instance.settings;
      final position = _currentPosition ?? loc.currentPosition;
      final address = settings.effectiveAddress(
        _currentAddress ?? loc.currentAddress,
      );
      final compassHeading =
          _compassHeadingNotifier.value ?? loc.effectiveHeading(position);
      final gnss = _currentGnss;
      final latestEnv = loc.currentEnvironment;
      final env = latestEnv.hasData ? latestEnv : _currentEnv;
      final Future<bool> securityVerifyFuture = Future<bool>.value(true);
      final timestamp = settings.effectiveDateTime(DateTime.now());
      final zoomLevel = _currentZoomLevel;
      final seq = ++_captureSeq;
      final shouldMirror = isFront && settings.mirrorFrontCamera;
      final vfRenderBox =
          _viewfinderStageKey.currentContext?.findRenderObject() as RenderBox?;
      final Size fullRefSize = (vfRenderBox != null &&
              vfRenderBox.hasSize &&
              !vfRenderBox.size.isEmpty)
          ? vfRenderBox.size
          : (_aspectTargetGeo?.vfRect.size ??
              (mounted ? MediaQuery.sizeOf(context) : const Size(390, 844)));
      final double? fullScreenPortraitRatio =
          settings.aspectRatio == CameraAspectRatio.ratioFull
              ? (fullRefSize.shortestSide / math.max(1.0, fullRefSize.longestSide))
              : null;
      final double? exactOutputAspectRatio =
          _computeExactFoldOutputAspectRatio(settings, fullRefSize);
      final String? beforePhotoPath =
          (_cameraMode == CameraMode.compare || _ghostEnabled)
              ? _ghostPhotoPath
              : null;
      final sessionItem = _sessionReviewStore.beginCapture(
        capturedAt: timestamp,
        tempFilePath: rawFile.path,
        initialStatus: SessionMediaStatus.pending,
        locationTitle: _extractFoldLocationTitle(address),
        locationSubtitle: _extractFoldLocationSubtitle(address, timestamp),
        latitude: position?.latitude,
        longitude: position?.longitude,
        accuracyMeters: position?.accuracy,
      );

      if (mounted) {
        setState(() {
          _isCapturing = false;
          _latestThumbnailPath = rawFile.path;
          _hasValidThumbnail = true;
        });
        _launchFlyToGalleryAnimation(imagePath: rawFile.path);
      } else {
        _isCapturing = false;
      }

      late final Future<void> saveFuture;
      saveFuture = _photoSaveQueue = _photoSaveQueue
          .catchError((_) {})
          .then((_) async {
        // Yield a frame so consecutive rapid shots keep preview & shutter 60fps.
        await Future<void>.delayed(const Duration(milliseconds: 16));
        await _processAndSavePhotoInBackground(
          seq: seq,
          sessionItemId: sessionItem.id,
          rawFilePath: rawFile.path,
          settings: settings,
          position: position,
          address: address,
          compassHeading: compassHeading,
          gnss: gnss,
          env: env,
          securityVerifyFuture: securityVerifyFuture,
          timestamp: timestamp,
          zoomLevel: zoomLevel,
          mirrorPhoto: shouldMirror,
          captureQuarterTurns: captureQuarterTurns,
          fullScreenPortraitRatio: fullScreenPortraitRatio,
          exactOutputAspectRatio: exactOutputAspectRatio,
          beforePhotoPath: beforePhotoPath,
        );
      });
      _pendingPhotoSaveFuture = saveFuture;
      saveFuture.whenComplete(() {
        if (identical(_pendingPhotoSaveFuture, saveFuture)) {
          _pendingPhotoSaveFuture = null;
        }
      });
      unawaited(saveFuture);
      return true;
    } catch (e) {
      if (mounted) {
        setState(() => _isCapturing = false);
        _showMicroToast(
          FulookFeedback.friendlyError(
            e,
            fallback: AppStrings.t('Không thể chụp ảnh, vui lòng thử lại.', 'Unable to take photo, please try again.'),
          ),
        );
      } else {
        _isCapturing = false;
      }
      return false;
    } finally {
      if (usedFrontScreenFlash) {
        unawaited(_setScreenBrightness(-1.0));
        if (mounted) {
          setState(() => _isFrontScreenFlashing = false);
        } else {
          _isFrontScreenFlashing = false;
        }
      }
    }
  }

  Future<void> _recoverPendingCapturesIfNeeded() async {
    try {
      final pending = await StorageService.instance.getPendingCaptures();
      if (pending.isEmpty) return;
      int recovered = 0;
      for (final item in pending) {
        final rawPath = item['rawFilePath']?.toString();
        if (rawPath == null || rawPath.isEmpty) continue;
        final rawFile = File(rawPath);
        if (!await rawFile.exists()) {
          await StorageService.instance.dequeuePendingCapture(rawPath);
          continue;
        }
        try {
          final rawBytes = await rawFile.readAsBytes();
          if (rawBytes.isEmpty) {
            await StorageService.instance.dequeuePendingCapture(rawPath);
            continue;
          }
          final metaMap = item['metadata'];
          final meta = metaMap is Map
              ? MediaMetadata.fromMap(Map<String, dynamic>.from(metaMap))
              : MediaMetadata(timestamp: DateTime.now());
          final settingsMap = item['settings'];
          final snapSettings = settingsMap is Map
              ? SettingsModel.fromMap(Map<String, dynamic>.from(settingsMap))
              : SettingsController.instance.settings;
          final stamped = await WatermarkService.instance.applyWatermarkToBytes(
            imageBytes: rawBytes,
            settings: snapSettings,
            address: meta.address,
            compassHeading: meta.heading,
            timestamp: meta.timestamp,
            mirrorPhoto: item['mirrorPhoto'] == true,
            captureQuarterTurns:
                (item['captureQuarterTurns'] as num?)?.toInt() ?? 0,
            fullScreenPortraitRatio:
                (item['fullScreenPortraitRatio'] as num?)?.toDouble(),
          );
          await StorageService.instance.savePhotoBytes(
            stamped,
            metadata: meta,
            originalRawFile: (ProService.instance.isPro &&
                    snapSettings.saveOriginal &&
                    snapSettings.showWatermark)
                ? rawFile
                : null,
          );
          await _deleteQuietly(rawFile);
          await StorageService.instance.dequeuePendingCapture(rawPath);
          recovered++;
        } catch (_) {}
      }
      if (recovered > 0 && mounted) {
        _showMicroToast(AppStrings.t('Đã khôi phục $recovered ảnh chưa kịp lưu', 'Recovered $recovered unsaved photos'));
        unawaited(_loadMediaSummary());
      }
    } catch (_) {}
  }

  Future<bool> _processAndSavePhotoInBackground({
    required int seq,
    String? sessionItemId,
    required String rawFilePath,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    required GnssSnapshot gnss,
    required EnvironmentData env,
    required Future<bool> securityVerifyFuture,
    required DateTime timestamp,
    required double zoomLevel,
    required bool mirrorPhoto,
    int captureQuarterTurns = 0,
    double? fullScreenPortraitRatio,
    double? exactOutputAspectRatio,
    String? beforePhotoPath,
  }) async {
    final rawFile = File(rawFilePath);
    File? stampedTempFile;
    File? compareTempFile;
    bool shouldDeleteRawFile = true;
    final pendingMeta = _buildMediaMetadata(
      timestamp: timestamp,
      settings: settings,
      position: position,
      address: address,
      compassHeading: compassHeading,
      gnss: gnss,
      zoomLevel: zoomLevel,
      burnedIn: settings.showWatermark,
    );
    unawaited(
      StorageService.instance.enqueuePendingCapture({
        'rawFilePath': rawFilePath,
        'metadata': pendingMeta.toMap(),
        'settings': settings.toMap(),
        'mirrorPhoto': mirrorPhoto,
        'captureQuarterTurns': captureQuarterTurns,
        'fullScreenPortraitRatio': ?fullScreenPortraitRatio,
        'exactOutputAspectRatio': ?exactOutputAspectRatio,
      }),
    );
    try {
      final results = await Future.wait([
        securityVerifyFuture,
        rawFile.readAsBytes(),
      ]);
      final isCompliant = results[0] as bool;
      if (!isCompliant) {
        if (sessionItemId != null) {
          _sessionReviewStore.removeById(sessionItemId);
        }
        if (mounted && _latestThumbnailPath == rawFilePath) {
          setState(() {
            _latestThumbnailPath = null;
            _hasValidThumbnail = false;
          });
          unawaited(_loadMediaSummary());
        }
        return false;
      }
      final rawBytes = results[1] as Uint8List;
      final previewHash = (settings.showWatermark && settings.showHash)
          ? await compute(_computeShortSha256Isolate, rawBytes)
          : null;

      final stampedBytes =
          await WatermarkService.instance.applyWatermarkToBytes(
        imageBytes: rawBytes,
        settings: settings,
        position: position,
        address: address,
        compassHeading: compassHeading,
        gnss: gnss,
        env: env,
        shortHash: previewHash,
        timestamp: timestamp,
        mirrorPhoto: mirrorPhoto,
        captureQuarterTurns: captureQuarterTurns,
        fullScreenPortraitRatio: fullScreenPortraitRatio,
        exactOutputAspectRatio: exactOutputAspectRatio,
      );

      final File fileToSave;
      if (identical(stampedBytes, rawBytes)) {
        fileToSave = rawFile;
      } else {
        final isPng = stampedBytes.length > 8 &&
            stampedBytes[0] == 0x89 &&
            stampedBytes[1] == 0x50 &&
            stampedBytes[2] == 0x4E &&
            stampedBytes[3] == 0x47;
        stampedTempFile = File(
          '${rawFile.parent.path}/fulook_stamped_${timestamp.microsecondsSinceEpoch}.${isPng ? 'png' : 'jpg'}',
        );
        await stampedTempFile.writeAsBytes(stampedBytes, flush: true);
        fileToSave = stampedTempFile;
      }

      final savedFile = await StorageService.instance.savePhoto(
        fileToSave,
        metadata: _buildMediaMetadata(
          timestamp: timestamp,
          settings: settings,
          position: position,
          address: address,
          compassHeading: compassHeading,
          gnss: gnss,
          zoomLevel: zoomLevel,
          burnedIn: settings.showWatermark,
        ),
        originalRawFile: (ProService.instance.isPro &&
                settings.saveOriginal &&
                settings.showWatermark)
            ? rawFile
            : null,
      );

      var latestSavedPath = savedFile.path;
      var savedCount = 1;
      if (sessionItemId != null) {
        _sessionReviewStore.markSaved(
          sessionItemId,
          finalFilePath: savedFile.path,
        );
      }

      if (beforePhotoPath != null && beforePhotoPath != savedFile.path) {
        final beforeFile = File(beforePhotoPath);
        if (await beforeFile.exists()) {
          final beforeBytes = await beforeFile.readAsBytes();
          final afterBytes = identical(stampedBytes, rawBytes)
              ? rawBytes
              : stampedBytes;
          final compareBytes =
              await WatermarkService.instance.createBeforeAfterComparisonBytes(
            beforeBytes: beforeBytes,
            afterBytes: afterBytes,
          );
          if (compareBytes != null && compareBytes.isNotEmpty) {
            compareTempFile = File(
              '${rawFile.parent.path}/fulook_compare_${timestamp.microsecondsSinceEpoch}.jpg',
            );
            await compareTempFile.writeAsBytes(compareBytes, flush: true);
            final compareSaved = await StorageService.instance.savePhoto(
              compareTempFile,
              metadata: _buildMediaMetadata(
                timestamp: timestamp.add(const Duration(milliseconds: 100)),
                settings: settings,
                position: position,
                address: address,
                compassHeading: compassHeading,
                gnss: gnss,
                zoomLevel: zoomLevel,
                burnedIn: settings.showWatermark,
              ),
            );
            latestSavedPath = compareSaved.path;
            savedCount += 1;
          }
        }
      }

      if (mounted) {
        setState(() {
          if (seq >= _latestSavedSeq) {
            _latestSavedSeq = seq;
            _latestPhotoOnlyPath = savedFile.path;
            if (seq == _captureSeq || _latestThumbnailPath == rawFilePath) {
              _latestThumbnailPath = latestSavedPath;
              _hasValidThumbnail = true;
            }
          }
          if (_cameraMode == CameraMode.compare &&
              beforePhotoPath == null &&
              _ghostPhotoPath == null) {
            _ghostPhotoPath = savedFile.path;
            _ghostMeasuredPath = null;
            _ghostMeasuredSize = null;
            _isComparePickerOpen = false;
          }
          _sessionUnseenCaptures += savedCount;
        });
        if (savedCount > 1) {
          _showMicroToast(AppStrings.t('Đã lưu thêm ảnh đối chiếu Trước–Sau', 'Saved another Before–After comparison photo'));
        } else if (_cameraMode == CameraMode.compare &&
            beforePhotoPath == null) {
          _showMicroToast(AppStrings.t('Đã đặt làm ảnh Trước — chụp ảnh Sau để đối chiếu', 'Set as Before photo — capture After photo to compare'));
        }
      }
      return true;
    } catch (e) {
      debugPrint('Background photo save failed: $e');
      if (sessionItemId != null) {
        final rawStillExists = await rawFile.exists().catchError((_) => false);
        if (rawStillExists) {
          shouldDeleteRawFile = false;
        }
        _sessionReviewStore.markFailed(
          sessionItemId,
          errorMessage: e.toString(),
          retryCallback: rawStillExists
              ? () => _processAndSavePhotoInBackground(
                    seq: seq,
                    sessionItemId: sessionItemId,
                    rawFilePath: rawFilePath,
                    settings: settings,
                    position: position,
                    address: address,
                    compassHeading: compassHeading,
                    gnss: gnss,
                    env: env,
                    securityVerifyFuture: Future<bool>.value(true),
                    timestamp: timestamp,
                    zoomLevel: zoomLevel,
                    mirrorPhoto: mirrorPhoto,
                    captureQuarterTurns: captureQuarterTurns,
                    fullScreenPortraitRatio: fullScreenPortraitRatio,
                    exactOutputAspectRatio: exactOutputAspectRatio,
                    beforePhotoPath: beforePhotoPath,
                  )
              : null,
        );
      }
      if (mounted) {
        if (_latestThumbnailPath == rawFilePath) {
          setState(() {
            _latestThumbnailPath = null;
            _hasValidThumbnail = false;
          });
          unawaited(_loadMediaSummary());
        }
        _showMicroToast(
          FulookFeedback.friendlyError(
            e,
            fallback: AppStrings.t('Không thể lưu ảnh, vui lòng kiểm tra bộ nhớ.', 'Unable to save photo, please check storage.'),
          ),
        );
      }
      return false;
    } finally {
      if (shouldDeleteRawFile) {
        unawaited(StorageService.instance.dequeuePendingCapture(rawFilePath));
        await _deleteQuietly(rawFile);
      }
      await _deleteQuietly(compareTempFile);
      await _deleteQuietly(stampedTempFile);
    }
  }

  Future<void> _toggleVideoRecording() async {
    _closeQuickTools();
    _closeFilterBar();
    _closeRatioBar();
    if (!_isRecordingVideo && !await _ensureCompliantBeforeCapture()) return;
    if (_isDemoMode) {
      HapticFeedback.mediumImpact();
      _showMicroToast(AppStrings.t('Quay video không khả dụng ở Demo', 'Video recording unavailable in Demo'));
      return;
    }
    if ((!_useNativeAndroidCamera && _controller == null) ||
        !_isCameraInitialized ||
        _isCameraBusy) {
      return;
    }
    _isRecordingVideo
        ? await _stopVideoRecording()
        : await _startVideoRecording();
  }

  Future<void> _restorePreviewFlash() async {
    if (!_hasFlash || !_isCameraInitialized) return;
    if (_useNativeAndroidCamera) {
      await NativeCameraService.instance.setFlashMode(_currentFlashMode.name);
      return;
    }
    if (_controller == null) return;
    await _quietly(() => _controller!.setFlashMode(_currentFlashMode));
  }

  int _computeCurrentRecordingSeconds() {
    final activeMs = (_isVideoPaused || _recordingLastResumedAt == null)
        ? 0
        : DateTime.now().difference(_recordingLastResumedAt!).inMilliseconds;
    return math.max(0, (_recordingElapsedMs + activeMs) ~/ 1000);
  }

  Future<void> _startVideoRecording() async {
    final sec = LocationService.instance.currentDeviceSecurity;
    final canFastPath = sec.isCompliant &&
        DateTime.now().difference(sec.checkedAt).inSeconds < 30;
    if (!canFastPath && !await _ensureCompliantBeforeCapture()) {
      return;
    }
    if (!mounted) {
      return;
    }
    final currentSettings = SettingsController.instance.settings;
    if (!ProService.instance.isPro &&
        ProService.hasProOnlyStampSettings(currentSettings)) {
      if (!await ProService.requirePro(
        context,
        featureTitle: ProService.proStampFeatureSummary(currentSettings),
        onSwitchToFree: () => unawaited(_revertProStampToFree()),
      )) {
        if (mounted &&
            !ProService.instance.isPro &&
            ProService.hasProOnlyStampSettings(
              SettingsController.instance.settings,
            )) {
          _showRevertToFreePrompt();
        }
        return;
      }
      if (!mounted) return;
    }
    if (!_isDemoMode && !_isVideoAudioMuted && _cachedMicGranted != true) {
      try {
        if (!(await Permission.microphone.isGranted)) {
          final micStatus = await Permission.microphone.request();
          _cachedMicGranted = micStatus.isGranted;
          if (!mounted) return;
          if (!_useNativeAndroidCamera &&
              micStatus.isGranted &&
              _cameras.isNotEmpty) {
            await _setupCameraController(
              _cameras[_selectedCameraIndex],
              forceEnableAudio: true,
              softReinit: true,
            );
            if (!mounted) return;
          }
        } else {
          _cachedMicGranted = true;
        }
      } catch (_) {}
      if (!mounted) return;
    }
    if ((!_useNativeAndroidCamera && _controller == null) ||
        !_isCameraInitialized ||
        _isRecordingVideo ||
        _isCameraBusy) {
      return;
    }
    final mediaSize = MediaQuery.sizeOf(context);
    try {
      await _applyCaptureOrientationLock();
      final torchInitiallyOn = _hasFlash &&
          (_currentFlashMode == FlashMode.always ||
              _currentFlashMode == FlashMode.torch);
      if (torchInitiallyOn) {
        if (_useNativeAndroidCamera) {
          await NativeCameraService.instance.setFlashMode('torch');
        } else {
          await _quietly(() => _controller!.setFlashMode(FlashMode.torch));
        }
      }

      final loc = LocationService.instance;
      final pos = _currentPosition ?? loc.currentPosition;
      final vidSettings = SettingsController.instance.settings;
      _videoLockedQuarterTurns = _effectiveQuarterTurnsFor(
        mediaSize.width > mediaSize.height,
      );
      double computeVideoAspect(int turns) {
        final isLandRec = turns == 1 || turns == 3;
        final Size refSize = _aspectTargetGeo?.vfRect.size ?? mediaSize;
        final portraitRatio = vidSettings.aspectRatio.portraitRatio ??
            (refSize.shortestSide / math.max(1.0, refSize.longestSide));
        return isLandRec ? (1.0 / portraitRatio) : portraitRatio;
      }

      HapticFeedback.heavyImpact();
      if (_useNativeAndroidCamera) {
        final enableAudio = (_cachedMicGranted ?? false) && !_isVideoAudioMuted;
        final started = await NativeCameraService.instance.startVideoRecording(
          enableAudio: enableAudio,
        );
        if (!started) {
          throw StateError('Native startVideoRecording returned false');
        }
        final nativeTurns =
            NativeCameraService.instance.lastLockedVideoQuarterTurns;
        if (nativeTurns != null) {
          _videoLockedQuarterTurns = nativeTurns;
        }
      } else {
        await _controller!.startVideoRecording();
      }
      _videoStart = _VideoSnapshot(
        position: pos,
        address: vidSettings.effectiveAddress(
          _currentAddress ?? loc.currentAddress,
        ),
        heading: _compassHeadingNotifier.value ?? loc.effectiveHeading(pos),
        gnss: _currentGnss,
        env: loc.currentEnvironment.hasData
            ? loc.currentEnvironment
            : _currentEnv,
        timestamp: vidSettings.effectiveDateTime(DateTime.now()),
        settings: vidSettings,
        zoom: _currentZoomLevel,
        targetAspectRatio: computeVideoAspect(_videoLockedQuarterTurns ?? 0),
        quarterTurns: _videoLockedQuarterTurns ?? 0,
      );
      _recordingStartedAt = DateTime.now();
      if (_videoStart != null) {
        final snap = _videoStart!;
        unawaited(
          StorageService.instance.savePendingVideoDraftMetadata(
            _buildMediaMetadata(
              timestamp: snap.timestamp,
              settings: snap.settings,
              position: snap.position,
              address: snap.address,
              compassHeading: snap.heading,
              gnss: snap.gnss,
              zoomLevel: snap.zoom,
              burnedIn: false,
            ),
          ),
        );
      }
      if (!mounted || _isAppPaused) {
        if (_useNativeAndroidCamera) {
          await _quietly(() => NativeCameraService.instance.stopVideoRecording());
        } else if (_controller != null && _controller!.value.isRecordingVideo) {
          await _quietly(() => _controller!.stopVideoRecording());
        }
        await _restorePreviewFlash();
        return;
      }

      _recordingElapsedMs = 0;
      _recordingLastResumedAt = DateTime.now();
      _recordingSecondsNotifier.value = 0;
      _isVideoPaused = false;
      _isVideoTorchOn = torchInitiallyOn;

      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!mounted || _isVideoPaused) return;
        final next = _computeCurrentRecordingSeconds();
        if (next != _recordingSecondsNotifier.value) {
          _recordingSecondsNotifier.value = next;
        }
      });
      _recPulseAnim.repeat(reverse: true);
      if (mounted) setState(() => _isRecordingVideo = true);
    } catch (e) {
      _recordingStartedAt = null;
      unawaited(StorageService.instance.clearPendingVideoDraftMetadata());
      await _restorePreviewFlash();
      if (_isUltrawideLensActive && _mainBackCameraIndex != null && mounted) {
        final mainIdx = _mainBackCameraIndex!;
        setState(() {
          _selectedCameraIndex = mainIdx;
          _currentZoomLevel = 1.0;
          _zoomNotifier.value = 1.0;
          _committedHwZoomNotifier.value = 1.0;
        });
        _showMicroToast(
          AppStrings.t('Camera góc rộng không hỗ trợ quay video chế độ này — chuyển về 1.0×', 'Ultra-wide camera does not support video in this mode — switching to 1.0×'),
        );
        unawaited(_setupCameraController(_cameras[mainIdx], isLensSwitch: true));
      } else if (mounted) {
        _showMicroToast(
          FulookFeedback.friendlyError(
            e,
            fallback: AppStrings.t('Không thể quay video, vui lòng thử lại.', 'Unable to record video, please try again.'),
          ),
        );
      }
    }
  }

  Future<void> _togglePauseVideoRecording() async {
    if ((!_useNativeAndroidCamera && _controller == null) ||
        !_isRecordingVideo ||
        _isCameraBusy) {
      return;
    }
    HapticFeedback.selectionClick();
    if (_isVideoPaused) {
      try {
        if (_useNativeAndroidCamera) {
          final resumed =
              await NativeCameraService.instance.resumeVideoRecording();
          if (!resumed) {
            throw StateError('Native resumeVideoRecording returned false');
          }
        } else {
          await _controller!.resumeVideoRecording();
        }
        _recordingLastResumedAt = DateTime.now();
        _recPulseAnim.repeat(reverse: true);
        if (mounted) setState(() => _isVideoPaused = false);
      } catch (e) {
        if (mounted) {
        _showMicroToast(
          FulookFeedback.friendlyError(
            e,
            fallback: AppStrings.t('Không thể tiếp tục quay video.', 'Unable to resume video recording.'),
          ),
        );
      }
      }
    } else {
      try {
        if (_useNativeAndroidCamera) {
          final paused =
              await NativeCameraService.instance.pauseVideoRecording();
          if (!paused) {
            throw StateError('Native pauseVideoRecording returned false');
          }
        } else {
          await _controller!.pauseVideoRecording();
        }
        if (_recordingLastResumedAt != null) {
          _recordingElapsedMs += DateTime.now()
              .difference(_recordingLastResumedAt!)
              .inMilliseconds;
          _recordingLastResumedAt = null;
        }
        _recPulseAnim.stop();
        _recPulseAnim.value = 1.0;
        if (mounted) {
          _recordingSecondsNotifier.value = _computeCurrentRecordingSeconds();
          setState(() {
            _isVideoPaused = true;
          });
        }
      } catch (e) {
        if (mounted) _showMicroToast(AppStrings.t('Thiết bị không hỗ trợ tạm dừng', 'Device does not support pause'));
      }
    }
  }

  void _onNativeVideoRecordingError(String message) {
    _recordingTimer?.cancel();
    _recordingTimer = null;
    _recordingLastResumedAt = null;
    _recordingElapsedMs = 0;
    _recordingStartedAt = null;
    _isHoldBurstActive = false;
    _isVideoTorchOn = false;
    _isVideoPaused = false;
    _videoLockedQuarterTurns = null;
    _videoStart = null;
    _recPulseAnim.stop();
    _recPulseAnim.value = 1.0;
    _recordingSecondsNotifier.value = 0;
    unawaited(StorageService.instance.clearPendingVideoDraftMetadata());
    unawaited(_restorePreviewOrientationAfterCapture());
    unawaited(_restorePreviewFlash());
    if (mounted) {
      setState(() {
        _isRecordingVideo = false;
        _isCameraBusy = false;
      });
      FulookFeedback.showError(
        context,
        Exception(message),
        fallback: AppStrings.t('Quay video bị gián đoạn, vui lòng thử lại.', 'Video recording interrupted, please try again.'),
      );
    } else {
      _isRecordingVideo = false;
      _isCameraBusy = false;
    }
  }

  Future<void> _stopVideoRecording() async {
    if ((!_useNativeAndroidCamera && _controller == null) ||
        !_isRecordingVideo) {
      return;
    }
    HapticFeedback.heavyImpact();
    _recordingTimer?.cancel();
    _recordingTimer = null;
    _recordingLastResumedAt = null;
    _recordingElapsedMs = 0;
    _recPulseAnim.stop();
    _recPulseAnim.value = 1.0;
    if (mounted) setState(() => _isCameraBusy = true);

    final startedAt = _recordingStartedAt;
    _recordingStartedAt = null;
    if (startedAt != null) {
      final elapsedMs = DateTime.now().difference(startedAt).inMilliseconds;
      if (elapsedMs < 500) {
        await Future<void>.delayed(Duration(milliseconds: 500 - elapsedMs));
      }
    }

    XFile? recordedFile;
    try {
      if (_useNativeAndroidCamera) {
        final path = await NativeCameraService.instance.stopVideoRecording();
        if (path != null && path.isNotEmpty) {
          recordedFile = XFile(path);
        }
      } else {
        recordedFile = await _controller!.stopVideoRecording();
      }
    } catch (e) {
      if (mounted) {
        _showMicroToast(
          FulookFeedback.friendlyError(
            e,
            fallback: AppStrings.t('Không thể dừng quay video.', 'Unable to stop video recording.'),
          ),
        );
      }
    } finally {
      _isVideoTorchOn = false;
      _isVideoPaused = false;
      _videoLockedQuarterTurns = null;
      await _restorePreviewOrientationAfterCapture();
      await _restorePreviewFlash();
      _recordingSecondsNotifier.value = 0;
      if (mounted) {
        setState(() {
          _isRecordingVideo = false;
          _isCameraBusy = false;
        });
        if (!_isAppPaused) {
          unawaited(_syncVolumeShutter(keepScreenOn: true));
        }
      } else {
        _isRecordingVideo = false;
        _isCameraBusy = false;
      }
    }
    if (recordedFile == null) return;
    if (mounted) _showMicroToast(AppStrings.t('Đang lưu video...', 'Saving video...'));

    final loc = LocationService.instance;
    final snap = _videoStart;
    _videoStart = null;
    final pos = snap?.position ?? _currentPosition ?? loc.currentPosition;
    final vidAddr = snap?.address ?? _currentAddress ?? loc.currentAddress;
    final vidTs = snap?.timestamp ?? DateTime.now();
    final vidSessionItem = _sessionReviewStore.beginCapture(
      capturedAt: vidTs,
      tempFilePath: recordedFile.path,
      isVideo: true,
      initialStatus: SessionMediaStatus.pending,
      locationTitle: _extractFoldLocationTitle(vidAddr),
      locationSubtitle: _extractFoldLocationSubtitle(vidAddr, vidTs),
      latitude: pos?.latitude,
      longitude: pos?.longitude,
      accuracyMeters: pos?.accuracy,
    );
    unawaited(_processAndSaveVideoInBackground(
      sessionItemId: vidSessionItem.id,
      rawVideoPath: recordedFile.path,
      settings: snap?.settings ?? SettingsController.instance.settings,
      position: pos,
      address: vidAddr,
      compassHeading: snap?.heading ??
          _compassHeadingNotifier.value ??
          loc.effectiveHeading(pos),
      gnss: snap?.gnss ?? _currentGnss,
      env: (snap?.env.hasData ?? false)
          ? snap!.env
          : (loc.currentEnvironment.hasData
              ? loc.currentEnvironment
              : _currentEnv),
      timestamp: vidTs,
      zoomLevel: snap?.zoom ?? _currentZoomLevel,
      targetAspectRatio: snap?.targetAspectRatio,
      quarterTurns: snap?.quarterTurns ?? 0,
    ));
    if (Platform.isIOS && _cameraMode != CameraMode.video) {
      unawaited(_quietly(() => _audioCh.invokeMethod<void>('resetAudioSession')));
    }
  }

  Future<void> _processAndSaveVideoInBackground({
    String? sessionItemId,
    required String rawVideoPath,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    required GnssSnapshot gnss,
    required EnvironmentData env,
    required DateTime timestamp,
    required double zoomLevel,
    double? targetAspectRatio,
    int quarterTurns = 0,
  }) async {
    if (mounted) {
      setState(() => _activeVideoProcessingCount += 1);
    } else {
      _activeVideoProcessingCount += 1;
    }

    final rawFile = File(rawVideoPath);
    File? burnedTempFile;
    String? candidateBurnedPath;
    File finalVideoFile = rawFile;
    bool burnedIn = false;

    try {
      final needsAspectCrop =
          targetAspectRatio != null &&
          settings.aspectRatio != CameraAspectRatio.ratio16_9;
      final wantsCompassBurn =
          settings.showCompassHud &&
          compassHeading != null &&
          compassHeading.isFinite;
      final iosRotateTurns =
          Platform.isIOS ? (((quarterTurns % 4) + 4) % 4) : 0;
      final bool attemptedBurn = (settings.showWatermark ||
              wantsCompassBurn ||
              needsAspectCrop ||
              iosRotateTurns != 0) &&
          _isMobile;
      if (attemptedBurn) {
        candidateBurnedPath =
            '${rawFile.parent.path}/fulook_vid_wm_${timestamp.microsecondsSinceEpoch}.mp4';
        final didBurn = await WatermarkService.instance.burnWatermarkToVideo(
          inputPath: rawVideoPath,
          outputPath: candidateBurnedPath,
          settings: settings,
          position: position,
          address: address,
          compassHeading: compassHeading,
          timestamp: timestamp,
          gnss: gnss,
          env: env,
          shortHash: settings.showHash
              ? _computePreviewShortHash(settings, position, timestamp)
              : null,
          targetAspectRatio: targetAspectRatio,
          captureQuarterTurns: iosRotateTurns,
          referenceWidth: 720,
        );
        if (didBurn) {
          burnedTempFile = File(candidateBurnedPath);
          finalVideoFile = burnedTempFile;
          burnedIn = settings.showWatermark || wantsCompassBurn;
        }
      }

      final savedVideo = await StorageService.instance.saveVideo(
        finalVideoFile,
        metadata: _buildMediaMetadata(
          timestamp: timestamp,
          settings: settings,
          position: position,
          address: address,
          compassHeading: compassHeading,
          gnss: gnss,
          zoomLevel: zoomLevel,
          burnedIn: burnedIn,
        ),
      );
      if (rawVideoPath != savedVideo.path) {
        await _deleteQuietly(rawFile);
      }
      if (burnedTempFile != null && burnedTempFile.path != savedVideo.path) {
        await _deleteQuietly(burnedTempFile);
      }
      unawaited(StorageService.instance.clearPendingVideoDraftMetadata());
      if (sessionItemId != null) {
        _sessionReviewStore.markSaved(
          sessionItemId,
          finalFilePath: savedVideo.path,
        );
      }

      if (mounted) {
        setState(() {
          _latestThumbnailPath = savedVideo.path;
          _hasValidThumbnail = true;
          _sessionUnseenCaptures += 1;
        });
        unawaited(_ensureVideoThumbCached(savedVideo.path));
        _thumbPopAnim.forward(from: 0.0);
        if (attemptedBurn && settings.showWatermark && !burnedIn) {
          _showMicroToast(
            AppStrings.t(
              'Đã lưu video gốc (không đóng được tem lên video này)',
              'Saved raw video (could not burn stamp onto this video)',
            ),
            duration: const Duration(milliseconds: 2400),
          );
        } else {
          _showMicroToast(AppStrings.t('Đã lưu video', 'Video saved'));
        }
      }
      HapticFeedback.mediumImpact();
    } catch (e) {
      if (sessionItemId != null) {
        _sessionReviewStore.markFailed(
          sessionItemId,
          errorMessage: e.toString(),
        );
      }
      if (mounted) {
        _showMicroToast(
          FulookFeedback.friendlyError(
            e,
            fallback: AppStrings.t('Không thể lưu video, vui lòng kiểm tra bộ nhớ.', 'Unable to save video, please check storage.'),
          ),
        );
      }
    } finally {
      if (burnedTempFile != null) {
        unawaited(_deleteQuietly(burnedTempFile));
      } else if (candidateBurnedPath != null) {
        unawaited(_deleteQuietly(File(candidateBurnedPath)));
      }
      final nextCount = math.max(0, _activeVideoProcessingCount - 1);
      if (mounted) {
        setState(() => _activeVideoProcessingCount = nextCount);
      } else {
        _activeVideoProcessingCount = nextCount;
      }
    }
  }

  // ===========================================================================
  // UI Build: Unified Single-Layer Stack & Responsive Geometry
  // ===========================================================================

  @override
  Widget build(BuildContext context) {
    final colors = context.fulook;
    final settings = SettingsController.instance.settings;

    if (_cameraErrorMessage != null) {
      return _buildPermissionRecoveryView(colors, settings);
    }

    final mediaPadding = MediaQuery.paddingOf(context);
    final baseOverlay = fulookSystemUiOverlay(settings.themeMode);

    final bool wantTopAd = !ProService.instance.isPro &&
        settings.aspectRatio != CameraAspectRatio.ratioFull &&
        !_isRecordingVideo &&
        !_isDemoMode &&
        !_externalCoordinator.isRearSelfieActive;
    final bool topAdActive = wantTopAd && _isTopAdShowing;
    final bool isDarkStage =
        settings.aspectRatio == CameraAspectRatio.ratio16_9 ||
        settings.aspectRatio == CameraAspectRatio.ratioFull;
    final Color topChromeBg =
        isDarkStage ? const Color(0xFF0A0E14) : colors.bgChrome;

    final bool canRoutePop = Navigator.of(context).canPop();
    return PopScope(
      canPop: !_isAndroid || canRoutePop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isAndroid && !canRoutePop) {
          final now = DateTime.now();
          final last = _lastBackPressAt;
          if (last == null || now.difference(last) > const Duration(seconds: 2)) {
            _lastBackPressAt = now;
            HapticFeedback.selectionClick();
            _showMicroToast(
              AppStrings.t(
                'Nhấn quay lại lần nữa để thoát',
                'Press back again to exit',
              ),
              duration: const Duration(milliseconds: 1700),
            );
            return;
          }
          _lastBackPressAt = null;
          unawaited(
            _cameraLensCh
                .invokeMethod<bool>('moveTaskToBack')
                .catchError((_) => false),
          );
        }
      },
      child: Scaffold(
        backgroundColor: topChromeBg,
      body: Column(
        children: [
          FulookAdBanner(
            visible: wantTopAd,
            backgroundColor: topChromeBg,
            padding: EdgeInsets.only(top: mediaPadding.top),
            onAdVisibilityChanged: (showing) {
              if (mounted && _isTopAdShowing != showing) {
                setState(() => _isTopAdShowing = showing);
              }
            },
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final effectivePadding = topAdActive
                    ? mediaPadding.copyWith(top: 0)
                    : mediaPadding;
                final double topFeatureOffsetY = topAdActive
                    ? math.max(
                        0.0,
                        MediaQuery.sizeOf(context).height -
                            constraints.maxHeight,
                      )
                    : 0.0;
                final foldDecision = _computeFoldV2Decision(
                  context,
                  Size(constraints.maxWidth, constraints.maxHeight),
                  effectivePadding,
                  featureOffsetY: topFeatureOffsetY,
                );
                final targetGeo = _CameraGeometry.compute(
                  constraints: constraints,
                  padding: effectivePadding,
                  aspectRatio: settings.aspectRatio,
                  displayFeatures: MediaQuery.displayFeaturesOf(context),
                );
          if (_aspectTargetGeo != null &&
              (_aspectTargetGeo!.screenW != targetGeo.screenW ||
                  _aspectTargetGeo!.screenH != targetGeo.screenH)) {
            _aspectFromGeo = targetGeo;
          }
          _aspectTargetGeo = targetGeo;
          _lastAspectRatio ??= settings.aspectRatio;

          return AnimatedBuilder(
            animation: _aspectCurve,
            builder: (context, _) {
              final geo = (_aspectFromGeo != null &&
                      _aspectAnim.isAnimating &&
                      _aspectFromGeo!.screenW == targetGeo.screenW &&
                      _aspectFromGeo!.screenH == targetGeo.screenH)
                  ? _CameraGeometry.lerp(
                      _aspectFromGeo!,
                      targetGeo,
                      _aspectCurve.value,
                    )
                  : targetGeo;
              final quarterTurns = _effectiveQuarterTurnsFor(geo.isLandscape);
              final iconTurns = geo.isLandscape ? 0.0 : _animatedRotationTurns;
              final statusOverDark = !foldDecision.usesFoldV2Shell &&
                  (isDarkStage ||
                      (geo.isLandscape
                          ? geo.vfRect.top < geo.safeTop
                          : geo.anyOver));
              final overlayStyle = statusOverDark
                  ? baseOverlay.copyWith(
                      statusBarIconBrightness: Brightness.light,
                      statusBarBrightness: Brightness.dark,
                    )
                  : baseOverlay;
              final backdropColor = Color.lerp(
                colors.bgChrome,
                const Color(0xFF0A0E14),
                geo.anyOverT,
              )!;

              final drawerW = geo.isLandscape
                  ? (geo.screenW * 0.48).clamp(260.0, 360.0)
                  : (geo.screenW * 0.75).clamp(236.0, 340.0);

              final Widget mainCameraCanvas = foldDecision.isRearSelfieOuter
                  ? _buildFoldV2RearSelfieShell(
                      colors: colors,
                      settings: settings,
                      safePadding: effectivePadding,
                      baseGeo: geo,
                      decision: foldDecision,
                    )
                  : foldDecision.isTabletopMode
                      ? _buildFoldV2TabletopShell(
                          colors: colors,
                          settings: settings,
                          decision: foldDecision,
                        )
                      : foldDecision.isSideBySide
                          ? _buildFoldV2SideBySideShell(
                              colors: colors,
                              settings: settings,
                              decision: foldDecision,
                            )
                          : foldDecision.kind ==
                                  FoldLayoutKind.coverLandscapeLeft
                              ? _buildCoverLandscapeLeftShell(
                                  colors: colors,
                                  settings: settings,
                                  geo: geo,
                                )
                              : Stack(
                key: _stageStackKey,
                fit: StackFit.expand,
                children: [
                  // Layer 1: Unified studio/cinema canvas transitioning smoothly
                  Positioned.fill(child: ColoredBox(color: backdropColor)),

                  // Layer 2: Synchronized animated viewfinder
                  Positioned.fromRect(
                    rect: geo.vfRect,
                    child: _buildViewfinderStage(
                      colors: colors,
                      settings: settings,
                      geo: geo,
                      quarterTurns: quarterTurns,
                      iconTurns: iconTurns,
                    ),
                  ),

                  // Layer 3: Dismiss scrim when filter, ratio or flash strip is open (below top bar)
                  if (_isFilterBarOpen || _isRatioBarOpen || _isFlashBarOpen)
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: () {
                          _closeFilterBar();
                          _closeRatioBar();
                          _closeFlashBar();
                        },
                        child: const SizedBox.expand(),
                      ),
                    ),

                  // Layer 4: Portrait Top Bar (with collapsible filter tray) & Bottom Deck OR Landscape Rails
                  if (!geo.isLandscape) ...[
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: _buildTopBar(colors, settings, geo, iconTurns),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: RepaintBoundary(
                        child: _buildBottomControlDeck(
                          colors: colors,
                          geo: geo,
                          iconTurns: iconTurns,
                        ),
                      ),
                    ),
                  ] else ...[
                    Positioned(
                      top: 0,
                      bottom: 0,
                      left: 0,
                      width: geo.leftChromeEnd,
                      child: _buildLandscapeLeftRail(colors, settings, geo),
                    ),
                    Positioned(
                      left: geo.leftChromeEnd,
                      right: geo.rightRailTotalW,
                      bottom: 0,
                      height: geo.bottomDeckTotalH,
                      child: RepaintBoundary(
                        child: _buildLandscapeBottomZoomBar(colors, geo),
                      ),
                    ),
                    if (_isComparePickingActive)
                      Positioned(
                        left: geo.leftChromeEnd,
                        right: geo.rightRailTotalW,
                        bottom: geo.bottomDeckTotalH,
                        child: _buildComparePhotoPickerStrip(colors, geo),
                      ),
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: 0,
                      width: geo.rightRailTotalW,
                      child: _buildLandscapeRightRail(colors, geo),
                    ),
                    Positioned(
                      top: geo.safeTop + 8.0,
                      left: geo.leftChromeEnd + 10.0,
                      right: geo.rightRailTotalW + 10.0,
                      child: AnimatedSize(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        child: (_isFilterBarOpen &&
                                !_isRecordingVideo &&
                                !_isQuickToolsOpen)
                            ? KeyedSubtree(
                                key: const ValueKey('filter_picker_bar'),
                                child: _buildFilterPickerBar(
                                  settings,
                                  colors: colors,
                                  labelsOverVf: true,
                                  swatchesOverVf: true,
                                ),
                              )
                            : (_isRatioBarOpen &&
                                    !_isRecordingVideo &&
                                    !_isQuickToolsOpen)
                                ? KeyedSubtree(
                                    key: const ValueKey('ratio_picker_bar'),
                                    child: _buildRatioPickerBar(
                                      settings,
                                      colors: colors,
                                      overVf: true,
                                    ),
                                  )
                                : (_isFlashBarOpen &&
                                        !_isRecordingVideo &&
                                        !_isQuickToolsOpen)
                                    ? KeyedSubtree(
                                        key: const ValueKey('flash_picker_bar'),
                                        child: CameraFlashPickerBar(
                                          colors: colors,
                                          overVf: true,
                                          isFrontCameraActive: _isFrontCameraActive,
                                          hasFlash: _hasFlash,
                                          selfieFillLight: _selfieFillLight,
                                          isVideoMode: _cameraMode == CameraMode.video,
                                          isVideoTorchOn: _isVideoTorchOn,
                                          currentFlashMode: _currentFlashMode,
                                          onSelectSelfieFillLight: (val) {
                                            setState(() {
                                              _selfieFillLight = val;
                                              _isFlashBarOpen = false;
                                            });
                                          },
                                          onSelectFlashMode: _selectFlashMode,
                                        ),
                                      )
                                    : const SizedBox(
                                        key: ValueKey('filter_picker_bar_empty'),
                                        width: double.infinity,
                                        height: 0,
                                      ),
                      ),
                    ),
                  ],

                  // Layer 5: Fly-to-gallery captured thumbnail arcs
                  if (_flyingThumbs.isNotEmpty) _buildFlyingThumbnailsOverlay(),
                ],
              );

              final blockBackBase = _isQuickToolsOpen ||
                  _isFilterBarOpen ||
                  _isRatioBarOpen ||
                  _isFlashBarOpen ||
                  _isBottomQuickMenuOpen ||
                  _countdownRemaining > 0 ||
                  _isRecordingVideo ||
                  _externalCoordinator.isRearSelfieActive ||
                  _externalCoordinator.isDualPreviewActive;

              final bool shouldBuildDrawer =
                  _isQuickToolsOpen || _quickToolsDrawerAnim.value > 0.001;
              final Widget? quickToolsDrawerPanel = shouldBuildDrawer
                  ? RepaintBoundary(
                      child: _buildQuickToolsDrawer(
                        colors,
                        settings,
                        geo: geo,
                        drawerWidth: drawerW,
                      ),
                    )
                  : null;

              return ValueListenableBuilder<bool>(
                valueListenable: _zoomDialExpandedNotifier,
                builder: (context, isZoomDialExpanded, child) => PopScope(
                  canPop: !(blockBackBase || isZoomDialExpanded),
                  onPopInvokedWithResult: (didPop, _) {
                    if (didPop) return;
                    if (_externalCoordinator.isRearSelfieActive) {
                      unawaited(_exitFoldV2RearSelfie());
                    } else if (_externalCoordinator.isDualPreviewActive) {
                      unawaited(_externalCoordinator.stopDualPreview());
                    } else if (_isQuickToolsOpen) {
                      _closeQuickTools();
                    } else if (_isBottomQuickMenuOpen) {
                      _closeBottomQuickMenu();
                    } else if (_isFilterBarOpen) {
                      _closeFilterBar();
                    } else if (_isRatioBarOpen) {
                      _closeRatioBar();
                    } else if (_isFlashBarOpen) {
                      _closeFlashBar();
                    } else if (_isZoomDialExpanded) {
                      _collapseZoomDialNow();
                    } else if (_countdownRemaining > 0) {
                      _cancelCountdown();
                    } else if (_isRecordingVideo) {
                      unawaited(_stopVideoRecording());
                    }
                  },
                  child: child!,
                ),
                child: AnnotatedRegion<SystemUiOverlayStyle>(
                  value: overlayStyle,
                  child: AnimatedBuilder(
                    animation: _quickToolsDrawerCurve,
                    builder: (context, child) {
                      final openT = _quickToolsDrawerCurve.value;
                      final showDrawer =
                          (openT > 0.001 || _isQuickToolsOpen) &&
                              quickToolsDrawerPanel != null;
                      return ClipRect(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Transform.translate(
                              offset: Offset(drawerW * openT, 0),
                              child: AbsorbPointer(
                                absorbing: _isQuickToolsOpen,
                                child: DecoratedBox(
                                  position: DecorationPosition.foreground,
                                  decoration: BoxDecoration(
                                    color: openT > 0.01
                                        ? Colors.black
                                            .withValues(alpha: 0.36 * openT)
                                        : Colors.transparent,
                                  ),
                                  child: child!,
                                ),
                              ),
                            ),
                            if (showDrawer) ...[
                              Positioned.fill(
                                child: Transform.translate(
                                  offset: Offset(drawerW * openT, 0),
                                  child: IgnorePointer(
                                    ignoring: !_isQuickToolsOpen,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: _closeQuickTools,
                                      onHorizontalDragUpdate: (d) {
                                        final next =
                                            (_quickToolsDrawerAnim.value +
                                                    d.delta.dx /
                                                        math.max(1.0, drawerW))
                                                .clamp(0.0, 1.0);
                                        _quickToolsDrawerAnim.value = next;
                                      },
                                      onHorizontalDragEnd: (d) {
                                        final vx = d.primaryVelocity ?? 0;
                                        if (vx < -180 ||
                                            (vx <= 180 &&
                                                _quickToolsDrawerAnim.value <
                                                    0.72)) {
                                          _closeQuickTools();
                                        } else {
                                          _quickToolsDrawerAnim.forward();
                                        }
                                      },
                                      onHorizontalDragCancel: () {
                                        if (_isQuickToolsOpen) {
                                          _quickToolsDrawerAnim.forward();
                                        }
                                      },
                                      child: const SizedBox.expand(),
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 0,
                                bottom: 0,
                                left: 0,
                                width: drawerW,
                                child: Transform.translate(
                                  offset: Offset(-drawerW * (1.0 - openT), 0),
                                  child: quickToolsDrawerPanel,
                                ),
                              ),
                            ],
                            Positioned.fill(
                              key: const ValueKey('front_screen_flash_overlay'),
                              child: IgnorePointer(
                                child: AnimatedOpacity(
                                  opacity: _isFrontScreenFlashing ? 0.96 : 0.0,
                                  duration: Duration(
                                    milliseconds:
                                        _isFrontScreenFlashing ? 60 : 180,
                                  ),
                                  child: const ColoredBox(
                                    color: Color(0xFFFFF6E8),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                    child: RepaintBoundary(child: mainCameraCanvas),
                  ),
                ),
              );
            },
          );
        },
      ),
          ),
        ],
      ),
    ),
    );
  }

  List<Widget> _buildTopActionSlots(
    FulookColors colors,
    SettingsModel settings,
    double iconTurns, {
    double overlayT = 0.0,
    double slotSize = 42.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final ratioLabel = switch (settings.aspectRatio) {
      CameraAspectRatio.ratioFull => 'Full',
      _ => settings.aspectRatio.displayName,
    };
    final ratioActive = settings.aspectRatio != CameraAspectRatio.ratio4_3;
    final toolsActive = _isQuickToolsOpen ||
        settings.timerSeconds != 0 ||
        settings.intervalSeconds > 0 ||
        settings.gridType != GridOverlayType.none ||
        settings.burstMode ||
        settings.showCompassHud ||
        _selfieFillLight ||
        settings.showLevel ||
        _ghostEnabled ||
        settings.colorFilter != CameraFilterPreset.none ||
        settings.showAnchorDistance;

    final baseInk = Color.lerp(
      colors.ink2,
      Colors.white.withValues(alpha: 0.92),
      t,
    )!;
    final activeInk = Color.lerp(colors.skyDeep, colors.sky, t)!;

    return [
      _buildTopIconSlot(
        tooltip: AppStrings.t('Công cụ nhanh', 'Quick tools'),
        onTap: _isRecordingVideo ? null : _toggleQuickTools,
        iconTurns: iconTurns,
        enabled: !_isRecordingVideo,
        slotSize: slotSize,
        child: Icon(
          Icons.tune_rounded,
          key: const ValueKey('top_left_tools_btn'),
          size: 21,
          color: toolsActive ? activeInk : baseInk,
        ),
      ),
      if ((_isRecordingVideo || _cameraMode == CameraMode.video) &&
          _isFrontCameraActive &&
          !_hasFlash)
        SizedBox(width: slotSize, height: slotSize)
      else
      _buildTopIconSlot(
        tooltip: (_isRecordingVideo || _cameraMode == CameraMode.video)
            ? AppStrings.t('Đèn trợ sáng', 'Torch')
            : (_isFrontCameraActive && !_hasFlash
                ? AppStrings.t('Đèn màn hình selfie', 'Selfie screen light')
                : AppStrings.t('Đèn Flash', 'Flash')),
        onTap: _toggleFlash,
        iconTurns: iconTurns,
        enabled: _hasFlash || _isFrontCameraActive,
        slotSize: slotSize,
        child: (_isRecordingVideo || _cameraMode == CameraMode.video)
            ? (_isFrontCameraActive && !_hasFlash
                ? Icon(
                    _selfieFillLight
                        ? Icons.wb_incandescent_rounded
                        : Icons.wb_incandescent_outlined,
                    size: 21,
                    color: _selfieFillLight ? activeInk : baseInk,
                  )
                : Icon(
                    _isVideoTorchOn
                        ? Icons.flashlight_on_rounded
                        : Icons.flashlight_off_rounded,
                    size: 21,
                    color: _isVideoTorchOn ? activeInk : baseInk,
                  ))
            : (_isFrontCameraActive && !_hasFlash
                ? Icon(
                    _selfieFillLight
                        ? Icons.wb_incandescent_rounded
                        : Icons.wb_incandescent_outlined,
                    size: 21,
                    color: _selfieFillLight ? activeInk : baseInk,
                  )
                : (_currentFlashMode == FlashMode.torch
                    ? Icon(
                        Icons.flashlight_on_rounded,
                        size: 21,
                        color: activeInk,
                      )
                    : SizedBox(
                        width: 24,
                        height: 22,
                        child: CustomPaint(
                          painter: FlashIconPainter(
                            mode: _currentFlashMode,
                            color: _currentFlashMode != FlashMode.off
                                ? activeInk
                                : baseInk,
                            badgeColor: activeInk,
                          ),
                        ),
                      ))),
      ),
      _buildTopIconSlot(
        tooltip: AppStrings.t('Bộ lọc màu', 'Color filters'),
        onTap: _isRecordingVideo ? null : _toggleFilterBar,
        iconTurns: iconTurns,
        enabled: !_isRecordingVideo,
        slotSize: slotSize,
        child: Stack(
          key: const ValueKey('top_filter_btn'),
          clipBehavior: Clip.none,
          children: [
            SizedBox(
              width: 22,
              height: 21,
              child: CustomPaint(
                painter: FilterTriadIconPainter(
                  color: (_isFilterBarOpen ||
                          settings.colorFilter != CameraFilterPreset.none)
                      ? activeInk
                      : baseInk,
                  active: _isFilterBarOpen ||
                      settings.colorFilter != CameraFilterPreset.none,
                ),
              ),
            ),
            if (settings.colorFilter != CameraFilterPreset.none)
              Positioned(
                right: -3,
                top: -2,
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: activeInk,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
      _buildTopIconSlot(
        tooltip: AppStrings.t('Tỷ lệ khung hình', 'Aspect ratio'),
        onTap: _isRecordingVideo ? null : _toggleRatioBar,
        iconTurns: iconTurns,
        enabled: !_isRecordingVideo,
        slotSize: slotSize,
        child: Text(
          ratioLabel,
          style: TextStyle(
            color: (_isRatioBarOpen || ratioActive) ? activeInk : baseInk,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
      _buildTopIconSlot(
        tooltip: AppStrings.t('Cài đặt', 'Settings'),
        onTap: _isRecordingVideo ? null : _openSettings,
        iconTurns: iconTurns,
        enabled: !_isRecordingVideo,
        slotSize: slotSize,
        child: Icon(Icons.settings_outlined, size: 21, color: baseInk),
      ),
    ];
  }

  Widget _buildTopBar(
    FulookColors colors,
    SettingsModel settings,
    _CameraGeometry geo,
    double iconTurns,
  ) {
    final overlayT = geo.anyOverT.clamp(0.0, 1.0);
    final slotSize = math.min(42.0, geo.topBarH);
    final showFilterTray =
        _isFilterBarOpen && !_isRecordingVideo && !_isQuickToolsOpen;
    final showRatioTray =
        _isRatioBarOpen && !_isRecordingVideo && !_isQuickToolsOpen;
    final showFlashTray =
        _isFlashBarOpen && !_isRecordingVideo && !_isQuickToolsOpen;
    final trayTopY = geo.topChromeEnd;
    final swatchesOverVf = (trayTopY + 12.0) >= geo.vfRect.top;
    final labelsOverVf = (trayTopY + 42.0) >= geo.vfRect.top;

    return Stack(
      children: [
        if (overlayT > 0.01)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: geo.topChromeEnd +
                (showFilterTray
                    ? 68.0
                    : ((showRatioTray || showFlashTray) ? 46.0 : 22.0)),
            child: IgnorePointer(
              child: Opacity(
                opacity: overlayT,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.36),
                        Colors.black.withValues(alpha: 0.14),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.65, 1.0],
                    ),
                  ),
                ),
              ),
            ),
          ),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              color: Color.lerp(colors.bgChrome, Colors.transparent, overlayT),
              padding: EdgeInsets.only(top: geo.safeTop),
              child: SizedBox(
                height: geo.topBarH,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: geo.screenW < 340 ? 6 : 10,
                  ),
                  child: Row(
                    children: _buildTopActionSlots(
                      colors,
                      settings,
                      iconTurns,
                      overlayT: overlayT,
                      slotSize: slotSize,
                    ).map((w) => Expanded(child: Center(child: w))).toList(),
                  ),
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              reverseDuration: const Duration(milliseconds: 180),
              alignment: Alignment.topCenter,
              child: showFilterTray
                  ? KeyedSubtree(
                      key: const ValueKey('filter_picker_bar'),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 6),
                        child: _buildFilterPickerBar(
                          settings,
                          colors: colors,
                          labelsOverVf: labelsOverVf,
                          swatchesOverVf: swatchesOverVf,
                        ),
                      ),
                    )
                  : showRatioTray
                      ? KeyedSubtree(
                          key: const ValueKey('ratio_picker_bar'),
                          child: Padding(
                            padding: const EdgeInsets.only(top: 2, bottom: 8),
                            child: _buildRatioPickerBar(
                              settings,
                              colors: colors,
                              overVf: swatchesOverVf,
                            ),
                          ),
                        )
                      : showFlashTray
                          ? KeyedSubtree(
                              key: const ValueKey('flash_picker_bar'),
                              child: Padding(
                                padding: const EdgeInsets.only(top: 2, bottom: 8),
                                child: CameraFlashPickerBar(
                                  colors: colors,
                                  overVf: swatchesOverVf,
                                  isFrontCameraActive: _isFrontCameraActive,
                                  hasFlash: _hasFlash,
                                  selfieFillLight: _selfieFillLight,
                                  isVideoMode: _cameraMode == CameraMode.video,
                                  isVideoTorchOn: _isVideoTorchOn,
                                  currentFlashMode: _currentFlashMode,
                                  onSelectSelfieFillLight: (val) {
                                    setState(() {
                                      _selfieFillLight = val;
                                      _isFlashBarOpen = false;
                                    });
                                  },
                                  onSelectFlashMode: _selectFlashMode,
                                ),
                              ),
                            )
                          : const SizedBox(
                              key: ValueKey('filter_picker_bar_empty'),
                              width: double.infinity,
                              height: 0,
                            ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTopIconSlot({
    required String tooltip,
    required VoidCallback? onTap,
    VoidCallback? onLongPress,
    required double iconTurns,
    required Widget child,
    bool enabled = true,
    double slotSize = 42.0,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        onLongPress: onLongPress,
        radius: 22,
        highlightShape: BoxShape.circle,
        child: TactilePressScale(
          enabled: enabled && onTap != null,
          child: SizedBox(
            width: slotSize,
            height: slotSize,
            child: Center(
              child: AnimatedOpacity(
                opacity: enabled ? 1.0 : 0.35,
                duration: _snapDur,
                child: AnimatedRotation(
                  turns: iconTurns,
                  duration: _snapDur,
                  curve: _snapCurve,
                  child: FittedBox(fit: BoxFit.scaleDown, child: child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickToolsDrawer(
    FulookColors colors,
    SettingsModel settings, {
    required _CameraGeometry geo,
    required double drawerWidth,
  }) {
    final hasQuickNote =
        (settings.showCustomNote && settings.customNote.trim().isNotEmpty) ||
            (settings.showProject && settings.projectName.trim().isNotEmpty);
    final hasSavedPlaceActive = settings.activeSavedPlaceId != null;
    final modeSubtitle = switch (_cameraMode) {
      CameraMode.photo =>
        AppStrings.t('Chụp ảnh · ${_currentZoomLevel.toStringAsFixed(1)}×', 'Photo · ${_currentZoomLevel.toStringAsFixed(1)}×'),
      CameraMode.video =>
        AppStrings.t('Quay video · ${SettingsController.instance.clampVideoQuality(settings.videoQuality).displayName}', 'Video · ${SettingsController.instance.clampVideoQuality(settings.videoQuality).displayName}'),
      CameraMode.compare => AppStrings.t('Đối chiếu trước / sau', 'Before / After compare'),
      CameraMode.scan => _pendingScanPages.isEmpty
          ? AppStrings.t('Quét tài liệu', 'Document Scan')
          : AppStrings.t('Quét tài liệu · ${_pendingScanPages.length} trang', 'Document Scan · ${_pendingScanPages.length} pages'),
    };
    final hPad = drawerWidth < 260 ? 12.0 : 16.0;

    final captureTiles = <Widget>[
      _drawerGridTile(
        colors: colors,
        icon: Icons.burst_mode_outlined,
        label: AppStrings.t('Chụp 3×', 'Burst 3×'),
        active: settings.burstMode,
        onTap: () {
          HapticFeedback.selectionClick();
          final next = !settings.burstMode;
          SettingsController.instance.updateSettings(burstMode: next);
          _showMicroToast(next ? AppStrings.t('Chụp 3×: Bật', 'Burst 3×: On') : AppStrings.t('Chụp 3×: Tắt', 'Burst 3×: Off'));
        },
      ),
      _drawerGridTile(
        colors: colors,
        icon: Icons.straighten_rounded,
        label: AppStrings.t('Thước cân bằng', 'Spirit level'),
        active: settings.showLevel,
        onTap: () {
          HapticFeedback.selectionClick();
          final next = !settings.showLevel;
          SettingsController.instance.updateSettings(showLevel: next);
          _showMicroToast(next ? AppStrings.t('Thước cân bằng: Bật', 'Spirit level: On') : AppStrings.t('Thước cân bằng: Tắt', 'Spirit level: Off'));
        },
      ),
      if (_isFrontCameraActive &&
          _cameraMode != CameraMode.video &&
          !_isRecordingVideo)
        _drawerGridTile(
          colors: colors,
          icon: Icons.wb_incandescent_outlined,
          label: AppStrings.t('Đèn selfie', 'Selfie light'),
          active: _selfieFillLight,
          onTap: _toggleSelfieFillLight,
        ),
    ];

    final fieldTiles = <Widget>[
      _drawerGridTile(
        colors: colors,
        icon: Icons.my_location_rounded,
        label: AppStrings.t('Hiện tọa độ', 'Show coords'),
        active: settings.showCoordinates,
        onTap: () {
          HapticFeedback.selectionClick();
          final next = !settings.showCoordinates;
          SettingsController.instance.updateSettings(showCoordinates: next);
          _showMicroToast(next ? AppStrings.t('Hiện tọa độ: Bật', 'Show coords: On') : AppStrings.t('Hiện tọa độ: Tắt', 'Show coords: Off'));
        },
      ),
      _drawerGridTile(
        colors: colors,
        icon: Icons.explore_outlined,
        label: AppStrings.t('La bàn nổi', 'Floating compass'),
        active: settings.showCompassHud,
        onTap: () {
          HapticFeedback.selectionClick();
          final next = !settings.showCompassHud;
          final locService = LocationService.instance;
          SettingsController.instance.updateSettings(showCompassHud: next);
          if (next &&
              (!locService.hasCompassHardware ||
                  locService.isCompassUncalibrated)) {
            _showMicroToast(
              locService.compassUnavailableReason ??
                  AppStrings.t('Thiết bị không có cảm biến la bàn', 'Device has no compass sensor'),
            );
          } else {
            _showMicroToast(next ? AppStrings.t('La bàn nổi: Bật', 'Floating compass: On') : AppStrings.t('La bàn nổi: Tắt', 'Floating compass: Off'));
          }
        },
      ),
      if (settings.showCompassHud)
        _drawerGridTile(
          colors: colors,
          icon: settings.compassHudBackground
              ? Icons.layers_rounded
              : Icons.layers_clear_outlined,
          label: AppStrings.t('Nền tối la bàn', 'Compass dark bg'),
          active: settings.compassHudBackground,
          onTap: () {
            HapticFeedback.selectionClick();
            final next = !settings.compassHudBackground;
            SettingsController.instance.updateSettings(
              compassHudBackground: next,
            );
            _showMicroToast(
              next ? AppStrings.t('La bàn: Có nền tối', 'Compass: Dark background') : AppStrings.t('La bàn: Không nền', 'Compass: Transparent'),
            );
          },
        ),
      _drawerGridTile(
        colors: colors,
        icon: Icons.thermostat_rounded,
        label: AppStrings.t('Áp suất / Nhiệt độ', 'Pressure / Temp'),
        active: settings.showSensorData,
        onTap: () {
          HapticFeedback.selectionClick();
          final next = !settings.showSensorData;
          SettingsController.instance.updateSettings(showSensorData: next);
          if (next) {
            LocationService.instance.startEnvironmentMonitoring(force: true);
            _showMicroToast(AppStrings.t('Áp suất & Nhiệt độ: Bật', 'Pressure & Temp: On'));
            unawaited(
              LocationService.instance
                  .refreshEnvironmentNow(forceWeather: true)
                  .then((res) {
                if (!mounted ||
                    !SettingsController.instance.settings.showSensorData) {
                  return;
                }
                if (!res.hasData) {
                  _showMicroToast(
                    res.unavailableSummary ??
                        AppStrings.t('Máy không có cảm biến áp kế/nhiệt độ — cần mạng để lấy thời tiết', 'No barometer/thermometer sensor — internet required for weather'),
                  );
                }
              }),
            );
          } else {
            _showMicroToast(AppStrings.t('Áp suất & Nhiệt độ: Tắt', 'Pressure & Temp: Off'));
          }
        },
      ),
    ];

    final noteSubtitle = settings.showCustomNote &&
            settings.customNote.trim().isNotEmpty
        ? settings.customNote.trim()
        : (settings.showProject && settings.projectName.trim().isNotEmpty
            ? settings.projectName.trim()
            : AppStrings.t('Thêm tên công trình hoặc ghi chú hiện trường', 'Add project name or field note'));
    final savedPlaceSubtitle = hasSavedPlaceActive
        ? AppStrings.t('Đang dùng mốc GPS tham chiếu (địa chỉ vẫn tự động)', 'Using GPS reference anchor (address stays automatic)')
        : AppStrings.t('Chọn mốc tham chiếu đo khoảng cách', 'Select reference anchor for distance');
    final loc = LocationService.instance;
    final anchorDist = loc
        .distanceFromAnchor(_currentPosition ?? loc.currentPosition)
        ?.formatted;
    final anchorSubtitle = loc.hasDistanceAnchor
        ? (anchorDist != null
            ? AppStrings.t('Đang bật · Cách điểm gốc $anchorDist', 'Active · $anchorDist from anchor')
            : AppStrings.t('Đã đặt điểm gốc 0m', '0m anchor set'))
        : AppStrings.t('Chưa đặt điểm gốc để đo khoảng cách', 'No 0m anchor set for distance');

    return GestureDetector(
      key: const ValueKey('left_push_drawer'),
      behavior: HitTestBehavior.opaque,
      onHorizontalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) < -180) {
          _closeQuickTools();
        }
      },
      child: Material(
        color: colors.bgChrome,
        elevation: 12,
        shadowColor: Colors.black.withValues(alpha: 0.45),
        child: Container(
          width: drawerWidth,
          decoration: BoxDecoration(
            border: Border(
              right: BorderSide(color: colors.hairline, width: 1.0),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.only(
              top: math.max(10.0, geo.safeTop + 6.0),
              bottom: math.max(12.0, geo.safeBottom + 8.0),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(hPad, 4, 12, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              AppStrings.t('Bảng điều khiển', 'Control Panel'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.ink,
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              modeSubtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.ink2,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: AppStrings.t('Đóng công cụ', 'Close tools'),
                        child: InkWell(
                          onTap: _closeQuickTools,
                          borderRadius: BorderRadius.circular(18),
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: colors.bgControl,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.chevron_left_rounded,
                              size: 20,
                              color: colors.ink,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, thickness: 0.8, color: colors.hairline),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _drawerSectionHeader(colors, AppStrings.t('CHỤP & KHUNG HÌNH', 'CAPTURE & FRAME')),
                        const SizedBox(height: 10),
                        _drawerSegmentedControl(
                          colors: colors,
                          label: AppStrings.t('Hẹn giờ chụp', 'Self-timer'),
                          items: [
                            for (final s in const [0, 3, 5, 10])
                              DrawerSegItem(
                                label: s == 0 ? AppStrings.t('Tắt', 'Off') : '${s}s',
                                active: settings.timerSeconds == s,
                                onTap: () => _setTimerSeconds(s),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _drawerSegmentedControl(
                          colors: colors,
                          label: AppStrings.t('Lưới căn khung', 'Framing grid'),
                          items: [
                            for (final g in GridOverlayType.values)
                              DrawerSegItem(
                                label: g.displayName,
                                active: settings.gridType == g,
                                onTap: () => _setGridType(g),
                              ),
                          ],
                        ),
                        if (_cameraMode == CameraMode.video) ...[
                          const SizedBox(height: 10),
                          _drawerSegmentedControl(
                            colors: colors,
                            label: AppStrings.t('Chất lượng Video', 'Video quality'),
                            items: [
                              for (final preset in VideoQualityPreset.values)
                                DrawerSegItem(
                                  label: preset.displayName,
                                  active: settings.videoQuality == preset &&
                                      SettingsController.instance
                                          .isVideoQualitySupported(preset),
                                  enabled: SettingsController.instance
                                      .isVideoQualitySupported(preset),
                                  onTap: () => _setVideoQuality(preset),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 12),
                        _drawerTileGrid(captureTiles),
                        Divider(
                          height: 24,
                          thickness: 0.8,
                          color: colors.hairline,
                        ),
                        _drawerSectionHeader(colors, AppStrings.t('TEM ẢNH & HIỆN TRƯỜNG', 'STAMP & FIELD')),
                        const SizedBox(height: 10),
                        _drawerTileGrid(fieldTiles),
                        if (settings.showWatermark) ...[
                          const SizedBox(height: 12),
                          _drawerSegmentedControl(
                            colors: colors,
                            label: AppStrings.t('Vị trí đặt tem', 'Stamp position'),
                            items: [
                              for (final pos in [
                                (WatermarkPosition.topLeft, AppStrings.t('T.Trái', 'T.Left')),
                                (WatermarkPosition.topRight, AppStrings.t('T.Phải', 'T.Right')),
                                (WatermarkPosition.bottomLeft, AppStrings.t('D.Trái', 'B.Left')),
                                (WatermarkPosition.bottomRight, AppStrings.t('D.Phải', 'B.Right')),
                              ])
                                DrawerSegItem(
                                  label: pos.$2,
                                  active: settings.watermarkPosition == pos.$1,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    SettingsController.instance.updateSettings(
                                      watermarkPosition: pos.$1,
                                    );
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          _drawerSegmentedControl(
                            colors: colors,
                            label: AppStrings.t('Nền khung tem', 'Stamp backdrop'),
                            items: [
                              for (final opt in [
                                (AppStrings.t('Không nền', 'None'), 0.0),
                                (AppStrings.t('Mờ nhẹ', 'Light'), 0.35),
                                (AppStrings.t('Đậm', 'Dark'), 0.65),
                              ])
                                DrawerSegItem(
                                  label: opt.$1,
                                  active: (settings.stampBgOpacity - opt.$2)
                                          .abs() <=
                                      0.12,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    SettingsController.instance.updateSettings(
                                      stampBgOpacity: opt.$2,
                                    );
                                  },
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          _buildQuickScaleControl(colors, settings),
                          const SizedBox(height: 10),
                          _buildQuickLogoScaleControl(colors, settings),
                          const SizedBox(height: 10),
                          _drawerActionCard(
                            colors: colors,
                            icon: Icons.image_outlined,
                            title: AppStrings.t('Ảnh logo & Giao diện tem', 'Logo & Stamp Appearance'),
                            subtitle: settings.customLogoBase64.trim().isNotEmpty
                                ? AppStrings.t('Đang dùng logo tùy chỉnh · Chạm để đổi', 'Using custom logo · Tap to change')
                                : AppStrings.t('Đang dùng logo mặc định · Chạm để đổi ảnh', 'Using default logo · Tap to change'),
                            active: settings.customLogoBase64.trim().isNotEmpty,
                            trailingLabel:
                                settings.customLogoBase64.trim().isNotEmpty
                                    ? AppStrings.t('Đặt lại', 'Reset')
                                    : null,
                            trailingKey:
                                const ValueKey('quick_reset_custom_logo'),
                            onTap: () {
                              _closeQuickTools();
                              _openStampStudio(initialTab: 2);
                            },
                            onTrailingTap: () {
                              HapticFeedback.selectionClick();
                              SettingsController.instance.updateSettings(
                                customLogoBase64: '',
                              );
                              _showMicroToast(AppStrings.t('Đã đặt lại logo mặc định', 'Reset to default logo'));
                            },
                          ),
                        ],
                        const SizedBox(height: 12),
                        _drawerActionCard(
                          colors: colors,
                          icon: Icons.edit_note_rounded,
                          title: AppStrings.t('Ghi chú / Dự án', 'Notes / Project'),
                          subtitle: noteSubtitle,
                          active: hasQuickNote,
                          trailingLabel: hasQuickNote ? AppStrings.t('Đặt lại', 'Reset') : null,
                          trailingKey: const ValueKey('quick_reset_note'),
                          onTap: () {
                            _closeQuickTools();
                            _openQuickSurveyNoteSheet();
                          },
                          onTrailingTap: () {
                            HapticFeedback.selectionClick();
                            SettingsController.instance.updateSettings(
                              showProject: false,
                              projectName: '',
                              showCustomNote: false,
                              customNote: '',
                            );
                            _showMicroToast(AppStrings.t('Đã đặt lại ghi chú & dự án', 'Reset notes & project'));
                          },
                        ),
                        const SizedBox(height: 8),
                        _drawerActionCard(
                          colors: colors,
                          icon: hasSavedPlaceActive
                              ? Icons.bookmark_rounded
                              : Icons.bookmark_border_rounded,
                          title: AppStrings.t('Mốc vị trí tham chiếu', 'Reference Place Anchor'),
                          subtitle: savedPlaceSubtitle,
                          active: hasSavedPlaceActive,
                          trailingLabel:
                              hasSavedPlaceActive ? AppStrings.t('Đặt lại', 'Reset') : null,
                          trailingKey:
                              const ValueKey('quick_reset_saved_place'),
                          onTap: () {
                            _closeQuickTools();
                            _openSavedPlacesQuickPicker();
                          },
                          onTrailingTap: () async {
                            HapticFeedback.selectionClick();
                            await SettingsController.instance.updateSettings(
                              clearActiveSavedPlaceId: true,
                            );
                            await LocationService.instance.clearDistanceAnchor();
                            if (mounted) {
                              _showMicroToast(AppStrings.t('Đã bỏ chọn mốc tham chiếu', 'Cleared reference anchor'));
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        _drawerActionCard(
                          colors: colors,
                          icon: Icons.pin_drop_outlined,
                          title: AppStrings.t('Đo khoảng cách từ mốc 0m', 'Distance from 0m Anchor'),
                          subtitle: anchorSubtitle,
                          active: settings.showAnchorDistance &&
                              loc.hasDistanceAnchor,
                          trailingLabel:
                              loc.hasDistanceAnchor ? AppStrings.t('Đặt lại', 'Reset') : AppStrings.t('Đặt mốc', 'Set'),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            final next = !settings.showAnchorDistance;
                            SettingsController.instance.updateSettings(
                              showAnchorDistance: next,
                            );
                            _showMicroToast(
                              next
                                  ? AppStrings.t('Hiện khoảng cách mốc 0m: Bật', 'Show 0m anchor distance: On')
                                  : AppStrings.t('Hiện khoảng cách mốc 0m: Tắt', 'Show 0m anchor distance: Off'),
                            );
                          },
                          onTrailingTap: _handleSetDistanceAnchor,
                        ),
                        const SizedBox(height: 8),
                        _drawerActionCard(
                          colors: colors,
                          icon: Icons.satellite_alt_rounded,
                          title: AppStrings.t('Vệ tinh GNSS & Thực địa', 'GNSS Satellites & Field'),
                          subtitle:
                              AppStrings.t('Xem tín hiệu vệ tinh, mốc & công cụ offline', 'View satellite signals, anchors & offline tools'),
                          active: false,
                          onTap: () {
                            _closeQuickTools();
                            _openOfflineHub();
                          },
                        ),
                        const SizedBox(height: 10),
                        Center(
                          child: TextButton.icon(
                            key: const ValueKey('quick_reset_all_btn'),
                            onPressed: _confirmResetAllDefaults,
                            style: TextButton.styleFrom(
                              foregroundColor: colors.ink2,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                            ),
                            icon: const Icon(Icons.restart_alt_rounded, size: 16),
                            label: Text(
                              AppStrings.t('Đặt lại mặc định', 'Reset to defaults'),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Divider(height: 1, thickness: 0.8, color: colors.hairline),
                Padding(
                  padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: _drawerFooterButton(
                          colors: colors,
                          icon: Icons.style_outlined,
                          label: AppStrings.t('Sửa mẫu tem', 'Edit Stamp'),
                          onTap: () {
                            _closeQuickTools();
                            _openStampStudio();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _drawerFooterButton(
                          colors: colors,
                          icon: Icons.tune_rounded,
                          label: AppStrings.t('Cài đặt', 'Settings'),
                          onTap: () {
                            _closeQuickTools();
                            _openSettings();
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _drawerSectionHeader(FulookColors colors, String title) {
    return Text(
      title,
      style: TextStyle(
        color: colors.muted,
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
      ),
    );
  }

  Future<void> _confirmResetAllDefaults() async {
    if (!mounted) return;
    final c = context.fulook;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: c.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          AppStrings.t('Đặt lại mặc định?', 'Reset to defaults?'),
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          AppStrings.t('Khôi phục tem ảnh, logo, cỡ chữ, màu sắc và tùy chọn máy ảnh về mặc định ban đầu.', 'Restore stamp, logo, font size, colors, and camera options to defaults.'),
          style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(AppStrings.t('Hủy', 'Cancel'), style: TextStyle(color: c.ink2)),
          ),
          TextButton(
            key: const ValueKey('quick_reset_all_confirm'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: c.skyDeep),
            child: Text(
              AppStrings.t('Đặt lại', 'Reset'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    HapticFeedback.mediumImpact();
    await SettingsController.instance.resetToDefaults();
    await LocationService.instance.clearDistanceAnchor();
    if (!mounted) return;
    setState(() {
      _selfieFillLight = false;
      _evValue = 0.0;
    });
    _showMicroToast(AppStrings.t('Đã khôi phục cài đặt mặc định', 'Restored default settings'));
  }

  Widget _buildQuickScaleControl(
    FulookColors colors,
    SettingsModel settings,
  ) {
    final scaleVal = settings.fontScalePercent.clamp(60.0, 180.0);
    return _buildQuickPercentSliderControl(
      colors: colors,
      title: AppStrings.t('Cỡ tem', 'Stamp size'),
      value: scaleVal,
      min: 60.0,
      max: 180.0,
      divisions: 24,
      step: 5.0,
      resetKey: const ValueKey('quick_reset_font_scale'),
      onChanged: (v) =>
          SettingsController.instance.updateSettings(fontScalePercent: v),
      onReset: () {
        HapticFeedback.selectionClick();
        SettingsController.instance.updateSettings(fontScalePercent: 100.0);
        _showMicroToast(AppStrings.t('Cỡ tem: 100%', 'Stamp size: 100%'));
      },
    );
  }

  Widget _buildQuickLogoScaleControl(
    FulookColors colors,
    SettingsModel settings,
  ) {
    final logoVal = settings.logoSizePercent.clamp(40.0, 300.0);
    return _buildQuickPercentSliderControl(
      colors: colors,
      title: AppStrings.t('Cỡ logo', 'Logo size'),
      value: logoVal,
      min: 40.0,
      max: 300.0,
      divisions: 26,
      step: 10.0,
      resetKey: const ValueKey('quick_reset_logo_scale'),
      onChanged: (v) => SettingsController.instance
          .updateSettings(logoSizePercent: v.roundToDouble()),
      onReset: () {
        HapticFeedback.selectionClick();
        SettingsController.instance.updateSettings(logoSizePercent: 100.0);
        _showMicroToast(AppStrings.t('Cỡ logo: 100%', 'Logo size: 100%'));
      },
    );
  }

  /// Shared percentage slider row with step buttons and one-tap 100% reset.
  Widget _buildQuickPercentSliderControl({
    required FulookColors colors,
    required String title,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required double step,
    required Key resetKey,
    required ValueChanged<double> onChanged,
    required VoidCallback onReset,
  }) {
    final pct = value.round();
    final isCustom = (value - 100.0).abs() >= 1.0;

    void applyStep(double next) {
      HapticFeedback.selectionClick();
      onChanged(next.clamp(min, max).roundToDouble());
    }

    Widget stepButton({
      required IconData icon,
      required bool enabled,
      required VoidCallback onTap,
    }) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: colors.bgControl,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            icon,
            size: 15,
            color: enabled ? colors.ink : colors.muted,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              title,
              style: TextStyle(
                color: colors.ink2,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            if (isCustom) ...[
              GestureDetector(
                key: resetKey,
                behavior: HitTestBehavior.opaque,
                onTap: onReset,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: colors.bgControl,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: colors.hairline, width: 0.8),
                  ),
                  child: Text(
                    AppStrings.t('Đặt lại', 'Reset'),
                    style: TextStyle(
                      color: colors.ink2,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: colors.skyTint,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '$pct%',
                style: TextStyle(
                  color: colors.skyText,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            stepButton(
              icon: Icons.remove_rounded,
              enabled: value > min,
              onTap: () => applyStep(value - step),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderThemeData(
                  activeTrackColor: colors.skyDeep,
                  inactiveTrackColor: colors.bgControl,
                  thumbColor: colors.skyDeep,
                  overlayColor: colors.sky.withValues(alpha: 0.16),
                  trackHeight: 3,
                  showValueIndicator: ShowValueIndicator.never,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 13,
                  ),
                ),
                child: Slider(
                  min: min,
                  max: max,
                  divisions: divisions,
                  value: value,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    onChanged(v);
                  },
                ),
              ),
            ),
            stepButton(
              icon: Icons.add_rounded,
              enabled: value < max,
              onTap: () => applyStep(value + step),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildRatioPickerBar(
    SettingsModel settings, {
    required FulookColors colors,
    bool overVf = false,
  }) {
    final bgIdle = overVf
        ? Colors.black.withValues(alpha: 0.48)
        : colors.bgControl;
    final fgIdle = overVf ? Colors.white : colors.ink;
    return Center(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < CameraAspectRatio.values.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Builder(
                builder: (_) {
                  final r = CameraAspectRatio.values[i];
                  final selected = settings.aspectRatio == r;
                  return GestureDetector(
                    onTap: () => _selectAspectRatio(r),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: selected ? colors.skyDeep : bgIdle,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: selected
                              ? colors.skyDeep
                              : (overVf
                                  ? Colors.white.withValues(alpha: 0.28)
                                  : colors.hairline),
                        ),
                      ),
                      child: Text(
                        r.displayName,
                        style: TextStyle(
                          color: selected ? colors.onAccent : fgIdle,
                          fontSize: 12.5,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFilterPickerBar(
    SettingsModel settings, {
    required FulookColors colors,
    bool labelsOverVf = true,
    bool swatchesOverVf = true,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int i = 0; i < CameraFilterPreset.values.length; i++) ...[
                if (i > 0) const SizedBox(width: 15),
                _buildFilterSwatchItem(
                  preset: CameraFilterPreset.values[i],
                  selected:
                      settings.colorFilter == CameraFilterPreset.values[i],
                  colors: colors,
                  labelOverVf: labelsOverVf,
                  swatchOverVf: swatchesOverVf,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterSwatchItem({
    required CameraFilterPreset preset,
    required bool selected,
    required FulookColors colors,
    bool labelOverVf = true,
    bool swatchOverVf = true,
  }) {
    final matrix = preset.colorMatrix;
    Widget preview = const CustomPaint(
      painter: FilterSampleThumbPainter(),
    );
    if (matrix != null) {
      preview = ColorFiltered(
        colorFilter: ColorFilter.matrix(matrix),
        child: preview,
      );
    }

    final borderColor = swatchOverVf
        ? (selected ? Colors.white : Colors.white.withValues(alpha: 0.48))
        : (selected
            ? colors.skyDeep
            : colors.ink2.withValues(alpha: 0.30));
    final labelColor = labelOverVf
        ? (selected ? Colors.white : Colors.white.withValues(alpha: 0.84))
        : (selected ? colors.ink : colors.ink2);

    return Semantics(
      button: true,
      selected: selected,
      label: AppStrings.t('Bộ lọc ${preset.displayName}', 'Filter ${preset.displayName}'),
      child: GestureDetector(
        key: ValueKey('filter_swatch_${preset.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _setColorFilter(preset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: _snapDur,
              curve: _snapCurve,
              width: selected ? 40 : 36,
              height: selected ? 40 : 36,
              padding: const EdgeInsets.all(1.5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: borderColor,
                  width: selected ? 2.0 : 1.0,
                ),
                boxShadow: swatchOverVf
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: selected ? 0.50 : 0.34,
                          ),
                          blurRadius: selected ? 8 : 5,
                          offset: const Offset(0, 1.5),
                        ),
                      ]
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: selected ? 0.14 : 0.08,
                          ),
                          blurRadius: selected ? 6 : 3,
                          offset: const Offset(0, 1),
                        ),
                      ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: SizedBox.expand(child: preview),
              ),
            ),
            const SizedBox(height: 3.5),
            Text(
              preset.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: labelColor,
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                shadows: labelOverVf ? _compareHudShadows : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _drawerSegmentedControl({
    required FulookColors colors,
    required String label,
    required List<DrawerSegItem> items,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: colors.ink2,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: colors.bgControl,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: colors.hairline, width: 0.8),
          ),
          child: Row(
            children: [
              for (final item in items)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: item.onTap,
                    child: Opacity(
                      opacity: item.enabled ? 1.0 : 0.36,
                      child: AnimatedContainer(
                        duration: _snapDur,
                        curve: _snapCurve,
                        padding: const EdgeInsets.symmetric(vertical: 6.5),
                        decoration: BoxDecoration(
                          color: (item.active && item.enabled)
                              ? colors.skyDeep
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8.5),
                        ),
                        child: Text(
                          item.label,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: (item.active && item.enabled)
                                ? colors.onAccent
                                : colors.ink,
                            fontSize: 11.5,
                            fontWeight: (item.active && item.enabled)
                                ? FontWeight.w700
                                : FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _drawerTileGrid(List<Widget> tiles) {
    final rows = <Widget>[];
    for (int i = 0; i < tiles.length; i += 2) {
      final hasSecond = i + 1 < tiles.length;
      rows.add(
        Row(
          children: [
            Expanded(child: tiles[i]),
            const SizedBox(width: 8),
            Expanded(
              child: hasSecond ? tiles[i + 1] : const SizedBox.shrink(),
            ),
          ],
        ),
      );
      if (i + 2 < tiles.length) {
        rows.add(const SizedBox(height: 8));
      }
    }
    return Column(mainAxisSize: MainAxisSize.min, children: rows);
  }

  Widget _drawerGridTile({
    required FulookColors colors,
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: _snapDur,
        curve: _snapCurve,
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: active ? colors.skyDeep : colors.bgControl,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: active ? Colors.transparent : colors.hairline,
            width: 0.8,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 15,
              color: active ? colors.onAccent : colors.ink2,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: active ? colors.onAccent : colors.ink,
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _drawerActionCard({
    required FulookColors colors,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool active,
    String? trailingLabel,
    Key? trailingKey,
    required VoidCallback onTap,
    VoidCallback? onTrailingTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: active ? colors.skyTint : colors.bgControl,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? colors.skyDeep.withValues(alpha: 0.35) : colors.hairline,
            width: 0.9,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 17,
              color: active ? colors.skyText : colors.ink2,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.ink,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.ink2,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            if (trailingLabel != null && onTrailingTap != null) ...[
              const SizedBox(width: 6),
              GestureDetector(
                key: trailingKey,
                behavior: HitTestBehavior.opaque,
                onTap: onTrailingTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: colors.skyDeep,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    trailingLabel,
                    style: TextStyle(
                      color: colors.onAccent,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ] else
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.muted,
              ),
          ],
        ),
      ),
    );
  }

  Widget _drawerFooterButton({
    required FulookColors colors,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: colors.bgControl,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.hairline, width: 0.9),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: colors.ink2),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildViewfinderStage({
    required FulookColors colors,
    required SettingsModel settings,
    required _CameraGeometry geo,
    required int quarterTurns,
    required double iconTurns,
  }) {
    final showCompareControls =
        (_cameraMode == CameraMode.compare || _ghostEnabled) &&
            _ghostPhotoPath != null &&
            _ghostPhotoPath!.isNotEmpty &&
            !_isRecordingVideo;
    final showCompareEmptyNotice =
        (_cameraMode == CameraMode.compare || _ghostEnabled) &&
            (_ghostPhotoPath == null || _ghostPhotoPath!.isEmpty) &&
            !_isRecordingVideo;
    final effectiveWmTurns = _isRecordingVideo
        ? (_videoLockedQuarterTurns ?? quarterTurns)
        : quarterTurns;
    final bool wmActive =
        settings.showWatermark && _cameraMode != CameraMode.scan;
    final (wmIsLeft, wmIsTop) =
        _watermarkCorner(settings.watermarkPosition, effectiveWmTurns);
    final bool wmIsRotated = effectiveWmTurns == 1 || effectiveWmTurns == 3;
    final safeTopInVf = math.max(10.0, geo.vfInsetTop - 4.0);
    final safeSideLeft = math.max(10.0, geo.vfInsetLeft - 4.0);
    final safeSideRight = math.max(10.0, geo.vfInsetRight - 4.0);

    return ColoredBox(
      key: _viewfinderStageKey,
      color: Colors.black,
      child: ClipRect(
        child: LayoutBuilder(
          builder: (context, stageConstraints) {
            final vfSize = Size(
              math.max(1.0, stageConstraints.maxWidth),
              math.max(1.0, stageConstraints.maxHeight),
            );
            final double overlayZoomReserve =
                (!geo.isLandscape && geo.zoomRowH <= 0.5 && _canZoom)
                    ? 46.0
                    : 0.0;
            final double safeBottomInVf = math.max(
              10.0,
              geo.vfInsetBottom -
                  4.0 +
                  overlayZoomReserve +
                  _comparePickerExtraBottomOffset,
            );

            // Compass & Watermark stay strictly fixed in their exact configured
            // positions — NEVER displaced by filter bar, zoom dial, or banners.
            final int compassQt = _isRecordingVideo
                ? effectiveWmTurns
                : _effectiveQuarterTurnsFor(vfSize.width > vfSize.height);
            final compassUserPos =
                FulookWatermarkFormatter.resolveCompassPosition(settings);
            final (cIsLeft, cIsTop) =
                _watermarkCorner(compassUserPos, compassQt);
            final double? compassTopY =
                settings.showCompassHud ? safeTopInVf : null;

            // Anchor transient & mode HUD controls on the vertical edge OPPOSITE
            // the live watermark so they never collide in portrait or landscape.
            final bool hudAtBottom = wmActive && wmIsTop;
            final double shortEdge = math.min(vfSize.width, vfSize.height);
            final bool wmMayReachHudEdge = wmActive &&
                wmIsRotated &&
                (settings.isAttachedMistyMiniMap ||
                    (vfSize.height - shortEdge) < 76.0);
            final double wmSideClearance =
                wmMayReachHudEdge ? math.min(126.0, vfSize.width * 0.34) : 0.0;
            final standaloneMapCoords = settings.effectiveMiniMapCoords(
              gpsLat: _currentPosition?.latitude,
              gpsLng: _currentPosition?.longitude,
            );
            final bool hasIndependentStandaloneMap = wmActive &&
                settings.isStandaloneMiniMap &&
                settings.effectiveMiniMapPosition !=
                    settings.watermarkPosition &&
                standaloneMapCoords != null;
            final (mapIsLeft, mapIsTop) = _watermarkCorner(
              settings.effectiveMiniMapPosition,
              effectiveWmTurns,
            );
            final bool standaloneMapOnHudEdge =
                hasIndependentStandaloneMap && (mapIsTop != hudAtBottom);
            final double standaloneMapHudClearance = standaloneMapOnHudEdge
                ? (FulookWatermarkFormatter.computeStandaloneMiniMapSize(
                          frameScale: shortEdge /
                              FulookWatermarkFormatter.referenceShortEdge,
                          shortEdge: shortEdge,
                          sizePercent: settings.miniMapSizePercent,
                        ) +
                        16.0)
                    .clamp(64.0, vfSize.width * 0.42)
                : 0.0;
            final bool compassOnHudEdge =
                settings.showCompassHud && (cIsTop != hudAtBottom);

            final double hudLeft = safeSideLeft +
                math.max(
                  (compassOnHudEdge && cIsLeft) ? 92.0 : 0.0,
                  math.max(
                    (wmMayReachHudEdge && wmIsLeft) ? wmSideClearance : 0.0,
                    (standaloneMapOnHudEdge && mapIsLeft)
                        ? standaloneMapHudClearance
                        : 0.0,
                  ),
                );
            final double hudRight = safeSideRight +
                math.max(
                  (compassOnHudEdge && !cIsLeft) ? 92.0 : 0.0,
                  math.max(
                    (wmMayReachHudEdge && !wmIsLeft) ? wmSideClearance : 0.0,
                    (standaloneMapOnHudEdge && !mapIsLeft)
                        ? standaloneMapHudClearance
                        : 0.0,
                  ),
                );
            final double hudBarWidth =
                math.max(120.0, vfSize.width - hudLeft - hudRight);
            final AlignmentGeometry hudPillAlign = wmMayReachHudEdge
                ? (wmIsLeft ? Alignment.centerRight : Alignment.centerLeft)
                : Alignment.center;

            // Check whether reference photo orientation mismatches current hold.
            bool? compareMismatchGhostIsLandscape;
            if (showCompareControls && _ghostMeasuredSize != null) {
              final int holdQt = _effectiveQuarterTurnsFor(geo.isLandscape);
              final bool deviceIsLandscape =
                  geo.isLandscape || holdQt == 1 || holdQt == 3;
              final bool ghostIsLandscape =
                  _ghostMeasuredSize!.width > _ghostMeasuredSize!.height;
              if (ghostIsLandscape != deviceIsLandscape) {
                compareMismatchGhostIsLandscape = ghostIsLandscape;
              }
            }

            final double hudBaseOffset =
                hudAtBottom ? safeBottomInVf : safeTopInVf;
            double nextHudOffset = hudBaseOffset;
            final double? compareHudOffset =
                showCompareControls ? nextHudOffset : null;
            if (showCompareControls) nextHudOffset += 42.0;
            final bool showCompareBeforePreset = showCompareControls &&
                _pendingCompareBeforeSnapshot != null;
            final double? comparePresetOffset =
                showCompareBeforePreset ? nextHudOffset : null;
            if (showCompareBeforePreset) nextHudOffset += 40.0;
            final double? compareMismatchOffset =
                compareMismatchGhostIsLandscape != null ? nextHudOffset : null;
            if (compareMismatchOffset != null) nextHudOffset += 34.0;
            final double? compareEmptyOffset =
                showCompareEmptyNotice ? nextHudOffset : null;
            if (compareEmptyOffset != null) nextHudOffset += 34.0;
            final double? scanBatchHudOffset =
                (_cameraMode == CameraMode.scan && _pendingScanPages.isNotEmpty)
                    ? nextHudOffset
                    : null;
            if (scanBatchHudOffset != null) nextHudOffset += 36.0;
            final double? videoRecHudOffset =
                _isRecordingVideo ? nextHudOffset : null;
            if (_isRecordingVideo) nextHudOffset += 36.0;
            final double? processingHudOffset =
                (_isProcessingVideo && !_isRecordingVideo)
                    ? nextHudOffset
                    : null;
            if (processingHudOffset != null) nextHudOffset += 36.0;
            final bool showProPreviewPill = !ProService.instance.isPro &&
                _cameraMode != CameraMode.scan &&
                !_isRecordingVideo &&
                ProService.hasProOnlyStampSettings(settings);
            final double? proPreviewHudOffset =
                showProPreviewPill ? nextHudOffset : null;
            if (showProPreviewPill) nextHudOffset += 38.0;
            final double toastHudOffset =
                (compassOnHudEdge && nextHudOffset < hudBaseOffset + 34.0)
                    ? hudBaseOffset + 34.0
                    : nextHudOffset;

            final double pillLeft = wmMayReachHudEdge && wmIsLeft
                ? (safeSideLeft + wmSideClearance)
                : (safeSideLeft + 10.0);
            final double pillRight = wmMayReachHudEdge && !wmIsLeft
                ? (safeSideRight + wmSideClearance)
                : (safeSideRight + 10.0);

            return Stack(
              fit: StackFit.expand,
              children: [
                _buildLiveCameraFeed(colors, vfSize, geo.isLandscape),
                if (_selfieFillLight &&
                    _isFrontCameraActive &&
                    _cameraMode != CameraMode.video &&
                    !_isRecordingVideo)
                  _buildSelfieFillLightOverlay(),
                if (_ghostEnabled || _cameraMode == CameraMode.compare)
                  _buildGhostOverlayImage(colors, vfSize, geo),
                FoldGhostImageLayer(
                  store: _sessionReviewStore,
                  suppressForCurrentMode:
                      (_ghostPhotoPath != null && _ghostPhotoPath!.isNotEmpty) ||
                          _cameraMode != CameraMode.photo ||
                          _isRecordingVideo,
                ),
                if (_cameraMode == CameraMode.scan)
                  _buildScanFramingGuide(geo),
                if (settings.gridType == GridOverlayType.thirds)
                  const IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(painter: RuleOfThirdsGridPainter()),
                    ),
                  )
                else if (settings.gridType == GridOverlayType.crosshair)
                  const IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(painter: CrosshairGridPainter()),
                    ),
                  ),
                if (settings.showLevel)
                  _buildHorizonSpiritLevel(colors, geo, iconTurns),
                if (wmActive && !wmIsTop && geo.bottomOverT < 0.99)
                  _buildScrim(
                    isTop: false,
                    height: math.min(150.0, vfSize.height * 0.5),
                    opacity: 1.0 - geo.bottomOverT,
                  ),
                if (wmActive && wmIsTop && geo.topOverT < 0.99)
                  _buildScrim(
                    isTop: true,
                    height: math.min(110.0, vfSize.height * 0.36),
                    opacity: 1.0 - geo.topOverT,
                  ),
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapUp: (d) => _setFocusPoint(
                      d.localPosition,
                      vfSize,
                      geo.isLandscape,
                      lockAeAf: false,
                    ),
                    onLongPressStart: (d) => _setFocusPoint(
                      d.localPosition,
                      vfSize,
                      geo.isLandscape,
                      lockAeAf: true,
                    ),
                    onScaleStart: _handleViewfinderScaleStart,
                    onScaleUpdate: _handleViewfinderScaleUpdate,
                    onScaleEnd: _handleViewfinderScaleEnd,
                  ),
                ),
                if ((_ghostEnabled || _cameraMode == CameraMode.compare) &&
                    _compareSplitMode &&
                    _ghostPhotoPath != null)
                  _buildSplitCurtainHandle(colors, vfSize, geo),
                if (_externalCoordinator.isDualPreviewActive ||
                    (_sessionReviewStore.ghostEnabled &&
                        _cameraMode == CameraMode.photo &&
                        !_isRecordingVideo) ||
                    (_sessionReviewStore.pinnedItem != null &&
                        !(_lastFoldDecision?.isSideBySide ?? false) &&
                        !_isRecordingVideo))
                  Positioned(
                    top: safeTopInVf,
                    left: safeSideLeft + 4.0,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_externalCoordinator.isDualPreviewActive) ...[
                          FoldDualPreviewActivePill(
                            onStop: () =>
                                unawaited(_externalCoordinator.stopDualPreview()),
                          ),
                          if ((_sessionReviewStore.ghostEnabled &&
                                  _cameraMode == CameraMode.photo &&
                                  !_isRecordingVideo) ||
                              (_sessionReviewStore.pinnedItem != null &&
                                  !(_lastFoldDecision?.isSideBySide ?? false)))
                            const SizedBox(height: 6),
                        ],
                        if (_sessionReviewStore.ghostEnabled &&
                            _cameraMode == CameraMode.photo &&
                            !_isRecordingVideo)
                          FoldGhostControlPill(store: _sessionReviewStore),
                        if (_sessionReviewStore.pinnedItem != null &&
                            !(_lastFoldDecision?.isSideBySide ?? false) &&
                            !_isRecordingVideo)
                          _buildCoverPinnedReferenceChip(
                            colors,
                            _sessionReviewStore.pinnedItem!,
                          ),
                      ],
                    ),
                  ),
                if (wmActive)
                  _buildLiveWatermarkOverlay(
                    settings,
                    vfSize,
                    effectiveWmTurns,
                    geo,
                  ),
                if (wmActive &&
                    settings.isStandaloneMiniMap &&
                    settings.effectiveMiniMapPosition !=
                        settings.watermarkPosition)
                  _buildLiveStandaloneMiniMapOverlay(
                    settings,
                    vfSize,
                    effectiveWmTurns,
                    geo,
                  ),
                if (_showFocusEvOverlay && _focusPoint != null)
                  _buildFocusAndEvOverlay(colors, vfSize, geo),
                if (compareHudOffset != null)
                  Positioned(
                    top: hudAtBottom ? null : compareHudOffset,
                    bottom: hudAtBottom ? compareHudOffset : null,
                    left: hudLeft,
                    right: hudRight,
                    child: _buildCompareControlBar(colors, hudBarWidth),
                  ),
                if (comparePresetOffset != null)
                  Positioned(
                    top: hudAtBottom ? null : comparePresetOffset,
                    bottom: hudAtBottom ? comparePresetOffset : null,
                    left: pillLeft,
                    right: pillRight,
                    child: Align(
                      alignment: hudPillAlign,
                      child: _buildCompareBeforePresetPrompt(colors),
                    ),
                  ),
                if (compareMismatchOffset != null &&
                    compareMismatchGhostIsLandscape != null)
                  Positioned(
                    top: hudAtBottom ? null : compareMismatchOffset,
                    bottom: hudAtBottom ? compareMismatchOffset : null,
                    left: pillLeft,
                    right: pillRight,
                    child: IgnorePointer(
                      child: Align(
                        alignment: hudPillAlign,
                        child: _buildCompareOrientationHintPill(
                          colors,
                          ghostIsLandscape: compareMismatchGhostIsLandscape,
                        ),
                      ),
                    ),
                  ),
                if (compareEmptyOffset != null)
                  Positioned(
                    top: hudAtBottom ? null : compareEmptyOffset,
                    bottom: hudAtBottom ? compareEmptyOffset : null,
                    left: pillLeft,
                    right: pillRight,
                    child: IgnorePointer(
                      child: Align(
                        alignment: hudPillAlign,
                        child: _buildGhostEmptyNoticePill(colors),
                      ),
                    ),
                  ),
                if (scanBatchHudOffset != null)
                  Positioned(
                    top: hudAtBottom ? null : scanBatchHudOffset,
                    bottom: hudAtBottom ? scanBatchHudOffset : null,
                    left: safeSideLeft,
                    right: safeSideRight,
                    child: Center(child: _buildScanBatchPill(colors)),
                  ),
                if (videoRecHudOffset != null)
                  Positioned(
                    top: hudAtBottom ? null : videoRecHudOffset,
                    bottom: hudAtBottom ? videoRecHudOffset : null,
                    left: hudLeft,
                    right: hudRight,
                    child: Align(
                      alignment: hudPillAlign,
                      child: _buildVideoRecordingPill(),
                    ),
                  ),
                if (processingHudOffset != null)
                  Positioned(
                    top: hudAtBottom ? null : processingHudOffset,
                    bottom: hudAtBottom ? processingHudOffset : null,
                    left: pillLeft,
                    right: pillRight,
                    child: Align(
                      alignment: hudPillAlign,
                      child: _hudPill(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                valueColor: AlwaysStoppedAnimation(colors.sky),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                AppStrings.t('Đang xử lý video...', 'Processing video...'),
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (proPreviewHudOffset != null)
                  Positioned(
                    top: hudAtBottom ? null : proPreviewHudOffset,
                    bottom: hudAtBottom ? proPreviewHudOffset : null,
                    left: pillLeft,
                    right: pillRight,
                    child: Align(
                      alignment: hudPillAlign,
                      child: _buildProPreviewHudPill(settings),
                    ),
                  ),
                if (compassTopY != null)
                  Builder(
                    builder: (context) {
                      final double? cTop = cIsTop ? compassTopY : null;
                      final double? cBottom = cIsTop
                          ? null
                          : math.max(
                              14.0,
                              geo.vfInsetBottom +
                                  overlayZoomReserve +
                                  _comparePickerExtraBottomOffset,
                            );
                      final double? cLeft = cIsLeft ? safeSideLeft : null;
                      final double? cRight = cIsLeft ? null : safeSideRight;
                      return Positioned(
                        top: cTop,
                        bottom: cBottom,
                        left: cLeft,
                        right: cRight,
                        child: RepaintBoundary(
                          child: RotatedBox(
                            quarterTurns: compassQt,
                            child: _buildCompassHudPill(
                              colors,
                              alignLeft:
                                  compassUserPos == WatermarkPosition.topLeft ||
                                  compassUserPos ==
                                      WatermarkPosition.bottomLeft,
                              maxExpandedHeight: math.max(
                                96.0,
                                vfSize.height - compassTopY - 24.0,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                if (_microToastMessage != null)
                  Positioned(
                    top: hudAtBottom ? null : toastHudOffset,
                    bottom: hudAtBottom ? toastHudOffset : null,
                    left: pillLeft,
                    right: pillRight,
                    child: IgnorePointer(
                      child: Align(
                        alignment: hudPillAlign,
                        child: FadeTransition(
                          opacity: _toastOpacity,
                          child: _hudPill(
                            child: Text(
                              _microToastMessage!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                else if (!_isDemoMode &&
                    !_isRecordingVideo &&
                    !_isCapturing &&
                    _isCameraInitialized)
                  _buildSubtlePermissionPill(
                    colors,
                    settings,
                    topY: hudAtBottom ? null : toastHudOffset,
                    bottomY: hudAtBottom ? toastHudOffset : null,
                    leftPad: pillLeft,
                    rightPad: pillRight,
                    alignment: hudPillAlign,
                  ),
                if (_canZoom)
                  Positioned(
                    top: hudAtBottom
                        ? null
                        : (toastHudOffset +
                            (_microToastMessage != null ? 38.0 : 0.0)),
                    bottom: hudAtBottom
                        ? (toastHudOffset +
                            (_microToastMessage != null ? 38.0 : 0.0))
                        : null,
                    left: pillLeft,
                    right: pillRight,
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: Align(
                          alignment: hudPillAlign,
                          child: AnimatedBuilder(
                            animation: Listenable.merge([
                              _isPinchZoomingNotifier,
                              _zoomDialExpandedNotifier,
                            ]),
                            builder: (_, child) => AnimatedOpacity(
                              opacity: (!_zoomDialExpandedNotifier.value &&
                                      _isPinchZoomingNotifier.value)
                                  ? 1.0
                                  : 0.0,
                              duration: const Duration(milliseconds: 140),
                              curve: Curves.easeOutCubic,
                              child: child,
                            ),
                            child: _hudPill(
                              child: ValueListenableBuilder<double>(
                                valueListenable: _zoomNotifier,
                                builder: (_, z, _) => Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '${z.toStringAsFixed(1)}×',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '${(_baseFocalMm * z).round()}mm',
                                      style: TextStyle(
                                        color: Colors.white.withValues(
                                          alpha: 0.72,
                                        ),
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (!geo.isLandscape &&
                    geo.zoomRowH <= 0.5 &&
                    !_isComparePickingActive)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: math.max(6.0, geo.vfInsetBottom - 4.0),
                    child: RepaintBoundary(
                      child: _buildZoomDialRow(
                        colors,
                        iconTurns,
                        height: 44.0,
                        overlayT: 1.0,
                        quickButtonRightPad: 10.0,
                        geo: geo,
                      ),
                    ),
                  ),
                IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _shutterFlashAnim,
                    builder: (_, _) => _shutterFlashOpacity.value <= 0.01
                        ? const SizedBox.shrink()
                        : ColoredBox(
                            color: Colors.black
                                .withValues(alpha: _shutterFlashOpacity.value),
                          ),
                  ),
                ),
                if (_countdownRemaining > 0)
                  _buildCountdownOverlay(iconTurns),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _openQuickSurveyNoteSheet() async {
    if (_isRecordingVideo || _isModalSheetOpen || !mounted) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    _closeQuickTools();
    HapticFeedback.selectionClick();
    _isModalSheetOpen = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => QuickSurveyNoteSheet(
          onSaved: () {
            if (mounted) {
              _showMicroToast(AppStrings.t('Đã cập nhật ghi chú thực địa', 'Updated field note'));
            }
          },
        ),
      );
    } finally {
      _isModalSheetOpen = false;
    }
  }

  Future<void> _openSavedPlacesQuickPicker() async {
    if (_isRecordingVideo || _isModalSheetOpen || !mounted) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    _closeQuickTools();
    HapticFeedback.selectionClick();
    _isModalSheetOpen = true;
    try {
      await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        final c = sheetCtx.fulook;
        final settings = SettingsController.instance.settings;
        final places = LocationService.instance.savedPlaces;
        final usingGps = settings.activeSavedPlaceId == null;
        final maxSheetH = MediaQuery.sizeOf(sheetCtx).height * 0.72;

        return SafeArea(
          top: false,
          child: Container(
            constraints: BoxConstraints(maxHeight: maxSheetH),
            decoration: BoxDecoration(
              color: c.bgChrome,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              border: Border(top: BorderSide(color: c.hairline, width: 1)),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          AppStrings.t('Mốc vị trí tham chiếu', 'Reference Place Anchor'),
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(sheetCtx).pop(),
                        tooltip: AppStrings.t('Đóng', 'Close'),
                        icon: Icon(Icons.close_rounded, color: c.ink2),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () async {
                      HapticFeedback.selectionClick();
                      await SettingsController.instance.updateSettings(
                        clearActiveSavedPlaceId: true,
                      );
                      await LocationService.instance.clearDistanceAnchor();
                      if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                      if (mounted) {
                        _showMicroToast(AppStrings.t('Đã tắt mốc tham chiếu', 'Reference anchor disabled'));
                      }
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: usingGps ? c.skyDeep : c.bgControl,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.gps_fixed_rounded,
                            size: 16,
                            color: usingGps ? c.onAccent : c.ink2,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              AppStrings.t('Không chọn mốc (chỉ GPS tự động)', 'No anchor (auto GPS only)'),
                              style: TextStyle(
                                color: usingGps ? c.onAccent : c.ink,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (usingGps)
                            Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: c.onAccent,
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (places.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: c.bgControl,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        AppStrings.t('Chưa có địa điểm đã lưu. Bạn có thể ghim địa điểm trong Studio.', 'No saved places yet. You can pin places in Studio.'),
                        style: TextStyle(
                          color: c.ink2,
                          fontSize: 12.5,
                          height: 1.4,
                        ),
                      ),
                    )
                  else
                    for (int i = 0; i < places.length; i++) ...[
                      if (i > 0) const SizedBox(height: 6),
                      _buildSavedPlacePickerRow(
                        sheetCtx: sheetCtx,
                        colors: c,
                        settings: settings,
                        place: places[i],
                      ),
                    ],
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: GestureDetector(
                      onTap: () {
                        Navigator.of(sheetCtx).pop();
                        _openStampStudio();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: c.bgControl,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: c.hairline, width: 1.0),
                        ),
                        child: Text(
                          AppStrings.t('Quản lý trong Studio →', 'Manage in Studio →'),
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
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
    } finally {
      _isModalSheetOpen = false;
    }
  }

  Widget _buildSavedPlacePickerRow({
    required BuildContext sheetCtx,
    required FulookColors colors,
    required SettingsModel settings,
    required SavedPlace place,
  }) {
    final active = settings.activeSavedPlaceId == place.id;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        HapticFeedback.selectionClick();
        await LocationService.instance.setDistanceAnchor(
          label: place.name,
          latitude: place.latitude,
          longitude: place.longitude,
        );
        await SettingsController.instance.updateSettings(
          showAnchorDistance: true,
          activeSavedPlaceId: place.id,
        );
        if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
        if (mounted) {
          _showMicroToast(AppStrings.t('Mốc tham chiếu: ${place.name}', 'Reference anchor: ${place.name}'));
        }
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: active ? colors.skyDeep : colors.bgControl,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(
              Icons.place_rounded,
              size: 16,
              color: active ? colors.onAccent : colors.ink2,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    place.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: active ? colors.onAccent : colors.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (place.address.trim().isNotEmpty)
                    Text(
                      place.address,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: active
                            ? colors.onAccent.withValues(alpha: 0.78)
                            : colors.ink2,
                        fontSize: 11.5,
                      ),
                    ),
                ],
              ),
            ),
            if (active)
              Icon(
                Icons.check_rounded,
                size: 16,
                color: colors.onAccent,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSelfieFillLightOverlay() => const Positioned.fill(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment.center,
                radius: 0.94,
                colors: [
                  Colors.transparent,
                  Colors.transparent,
                  Color(0xC8FFFDF5),
                  Color(0xF5FFFFFF),
                ],
                stops: [0.0, 0.56, 0.84, 1.0],
              ),
            ),
          ),
        ),
      );

  Widget _buildScanFramingGuide(_CameraGeometry geo) {
    return Positioned(
      key: const ValueKey('scan_framing_guide'),
      top: geo.vfInsetTop + 22.0,
      bottom: geo.vfInsetBottom + 22.0,
      left: geo.vfInsetLeft + 18.0,
      right: geo.vfInsetRight + 18.0,
      child: const IgnorePointer(
        child: CustomPaint(painter: ScanGuidePainter()),
      ),
    );
  }

  Widget _buildScanBatchPill(FulookColors colors) {
    final n = _pendingScanPages.length;
    return _hudPill(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            key: const ValueKey('scan_batch_review_btn'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              unawaited(_openPendingScanBatchReview());
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.document_scanner_outlined,
                  size: 14,
                  color: Colors.white,
                ),
                const SizedBox(width: 6),
                Text(
                  AppStrings.t(
                    'Đang quét: $n trang',
                    n == 1 ? 'Scanning: 1 page' : 'Scanning: $n pages',
                  ),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 15,
                  color: Colors.white70,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          GestureDetector(
            key: const ValueKey('scan_batch_clear_btn'),
            behavior: HitTestBehavior.opaque,
            onTap: () => unawaited(_confirmClearScanBatch()),
            child: const Padding(
              padding: EdgeInsets.all(2),
              child: Icon(
                Icons.close_rounded,
                size: 15,
                color: Colors.white70,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompassHudPill(
    FulookColors colors, {
    bool alignLeft = false,
    double maxExpandedHeight = 154.0,
  }) {
    final fallback =
        LocationService.instance.effectiveHeading(_currentPosition);
    final showBg = SettingsController.instance.settings.compassHudBackground;
    return RepaintBoundary(
      child: LiveCompassHud(
        headingListenable: _compassHeadingNotifier,
        fallbackHeading: fallback,
        alignLeft: alignLeft,
        maxExpandedHeight: maxExpandedHeight,
        showBackground: showBg,
        onToggleBackground: () {
          HapticFeedback.selectionClick();
          final next =
              !SettingsController.instance.settings.compassHudBackground;
          SettingsController.instance
              .updateSettings(compassHudBackground: next);
          _showMicroToast(
            next ? AppStrings.t('Nền la bàn: Có nền', 'Compass bg: On') : AppStrings.t('Nền la bàn: Không nền', 'Compass bg: Off'),
          );
        },
      ),
    );
  }

  Widget _buildScrim({
    required bool isTop,
    required double height,
    double opacity = 1.0,
  }) =>
      Positioned(
        left: 0,
        right: 0,
        top: isTop ? 0 : null,
        bottom: isTop ? null : 0,
        height: height,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: isTop ? Alignment.topCenter : Alignment.bottomCenter,
                end: isTop ? Alignment.bottomCenter : Alignment.topCenter,
                colors: [
                  Colors.black.withValues(
                    alpha: (isTop ? 0.32 : 0.42) * opacity.clamp(0.0, 1.0),
                  ),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
      );

  Widget _buildSubtlePermissionPill(
    FulookColors colors,
    SettingsModel settings, {
    double? topY,
    double? bottomY,
    required double leftPad,
    required double rightPad,
    AlignmentGeometry alignment = Alignment.center,
  }) {
    final bool needLocDenied = settings.showWatermark &&
        settings.showAddress &&
        !settings.hasCustomAddress &&
        _gpsStatus == GpsStatus.denied &&
        !_dismissedLocationHint;
    final bool needLocDisabled = settings.showWatermark &&
        settings.showAddress &&
        !settings.hasCustomAddress &&
        _gpsStatus == GpsStatus.disabled &&
        !_dismissedLocationHint;
    final bool needApproxLoc = !needLocDenied &&
        !needLocDisabled &&
        settings.showWatermark &&
        (settings.showAddress || settings.showCoordinates) &&
        !settings.hasCustomAddress &&
        LocationService.instance.isApproximateLocation &&
        !_dismissedApproxLocationHint;
    final bool needMic = !needLocDenied &&
        !needLocDisabled &&
        !needApproxLoc &&
        _cameraMode == CameraMode.video &&
        _cachedMicGranted == false &&
        !_dismissedMicHint;

    if (!needLocDenied && !needLocDisabled && !needApproxLoc && !needMic) {
      return const SizedBox.shrink();
    }

    final IconData icon;
    final String message;
    final String actionLabel;
    final VoidCallback onAction;
    final VoidCallback onDismiss;

    if (needLocDenied) {
      icon = Icons.location_off_outlined;
      message = AppStrings.t('Bật Vị trí để tự điền địa chỉ', 'Enable Location to auto-fill address');
      actionLabel = AppStrings.t('Bật ngay', 'Enable');
      onAction = () async {
        HapticFeedback.selectionClick();
        final ok = await LocationService.instance.checkAndRequestPermission();
        if (!ok && mounted) {
          await LocationService.instance.openAppSettings();
        }
      };
      onDismiss = () => setState(() => _dismissedLocationHint = true);
    } else if (needLocDisabled) {
      icon = Icons.gps_off_rounded;
      message = AppStrings.t('Bật GPS trên máy để định vị địa chỉ', 'Turn on GPS to resolve address');
      actionLabel = AppStrings.t('Mở GPS', 'Open GPS');
      onAction = () async {
        HapticFeedback.selectionClick();
        await LocationService.instance.openLocationSettings();
      };
      onDismiss = () => setState(() => _dismissedLocationHint = true);
    } else if (needApproxLoc) {
      icon = Icons.my_location_outlined;
      message = AppStrings.t(
        'Đang dùng Vị trí gần đúng — bật Chính xác để hết nhảy GPS',
        'Using Approximate Location — enable Precise GPS',
      );
      actionLabel = AppStrings.t('Cài đặt', 'Settings');
      onAction = () async {
        HapticFeedback.selectionClick();
        await LocationService.instance.openAppSettings();
      };
      onDismiss = () => setState(() => _dismissedApproxLocationHint = true);
    } else {
      icon = Icons.mic_off_outlined;
      message = AppStrings.t('Bật Micro để ghi âm video', 'Enable Microphone to record audio');
      actionLabel = AppStrings.t('Bật ngay', 'Enable');
      onAction = () async {
        HapticFeedback.selectionClick();
        try {
          final status = await Permission.microphone.request();
          if (status.isGranted) {
            _cachedMicGranted = true;
            if (mounted) setState(() => _dismissedMicHint = true);
          } else if (status.isPermanentlyDenied) {
            await openAppSettings();
          }
        } catch (_) {}
      };
      onDismiss = () => setState(() => _dismissedMicHint = true);
    }

    return Positioned(
      top: topY,
      bottom: bottomY,
      left: leftPad,
      right: rightPad,
      child: Align(
        alignment: alignment,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 5, 6, 5),
          decoration: BoxDecoration(
            color: const Color(0xCC0F172A),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: const Color(0xFFFBBF24)),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: onAction,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: colors.skyDeep,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    actionLabel,
                    style: TextStyle(
                      color: colors.onAccent,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              GestureDetector(
                onTap: onDismiss,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    Icons.close_rounded,
                    size: 14,
                    color: Colors.white.withValues(alpha: 0.65),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _hudPill({required Widget child}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: DefaultTextStyle.merge(
          style: const TextStyle(shadows: _compareHudShadows),
          child: IconTheme.merge(
            data: const IconThemeData(shadows: _compareHudShadows),
            child: child,
          ),
        ),
      );

  Widget _buildLiveCameraFeed(
    FulookColors colors,
    Size vfSize,
    bool isLandscape,
  ) {
    if (_isDemoMode) {
      final evGain = (1.0 + _evValue * 0.22).clamp(0.55, 1.55);
      Widget demoFeed = ClipRect(
        child: ColoredBox(
          color: const Color(0xFF141C24),
          child: ValueListenableBuilder<double>(
            valueListenable: _zoomNotifier,
            builder: (_, z, child) => Transform.scale(
              scale: _digitalPreviewScaleFor(z),
              child: child,
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.photo_camera_outlined,
                    color: Color(0xFF64748B),
                    size: 34,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    AppStrings.t('Xem trước (Demo)', 'Preview (Demo)'),
                    style: const TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if ((evGain - 1.0).abs() > 0.02) {
        demoFeed = ColorFiltered(
          colorFilter: ColorFilter.matrix([
            evGain, 0, 0, 0, 0,
            0, evGain, 0, 0, 0,
            0, 0, evGain, 0, 0,
            0, 0, 0, 1, 0,
          ]),
          child: demoFeed,
        );
      }
      final demoFilterMatrix =
          SettingsController.instance.settings.colorFilter.colorMatrix;
      if (demoFilterMatrix != null) {
        demoFeed = ColorFiltered(
          colorFilter: ColorFilter.matrix(demoFilterMatrix),
          child: demoFeed,
        );
      }
      return AnimatedBuilder(
        animation: _modeSwitchAnim,
        builder: (_, child) {
          final m = Curves.easeOutCubic.transform(_modeSwitchAnim.value);
          return Opacity(opacity: 0.84 + 0.16 * m, child: child);
        },
        child: demoFeed,
      );
    }
    if (_useNativeAndroidCamera) {
      final Widget nativeView = RepaintBoundary(
        key: _previewFreezeKey,
        child: IgnorePointer(
          child: AndroidView(
            viewType: 'com.fulook.fulook/native_camera_view',
            hitTestBehavior: PlatformViewHitTestBehavior.transparent,
            creationParamsCodec: const StandardMessageCodec(),
            onPlatformViewCreated: (_) {
              if (!_nativeViewCreatedCompleter.isCompleted) {
                _nativeViewCreatedCompleter.complete();
              }
            },
          ),
        ),
      );
      Widget preview = nativeView;
      final filterMatrix =
          SettingsController.instance.settings.colorFilter.colorMatrix;
      if (filterMatrix != null) {
        preview = ColorFiltered(
          colorFilter: ColorFilter.matrix(filterMatrix),
          child: preview,
        );
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xFF0E141B)),
          preview,
          if (!_isCameraInitialized && _lensSwitchFreezeImage != null)
            ClipRect(
              child: RawImage(
                image: _lensSwitchFreezeImage,
                fit: BoxFit.cover,
              ),
            )
          else if (!_isCameraInitialized &&
              !_isSwitchingLens &&
              !_isSoftReinitializing &&
              _isInitialColdBoot &&
              _cameraErrorMessage == null)
            Center(
              child: SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  valueColor: AlwaysStoppedAnimation(colors.sky),
                ),
              ),
            ),
          if (_cameraErrorMessage != null)
            _buildCameraErrorOverlay(colors),
        ],
      );
    }

    if (!_isCameraInitialized || _controller == null) {
      if (_lensSwitchFreezeImage != null) {
        return ClipRect(
          child: RawImage(
            image: _lensSwitchFreezeImage,
            fit: BoxFit.cover,
          ),
        );
      }
      return ColoredBox(
        color: const Color(0xFF0E141B),
        child: (_isSwitchingLens || _isSoftReinitializing || !_isInitialColdBoot)
            ? const SizedBox.shrink()
            : Center(
                child: SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    valueColor: AlwaysStoppedAnimation(colors.sky),
                  ),
                ),
              ),
      );
    }
    final dim = _resolvedPreviewSize(vfSize, isLandscape);
    final Widget rawPreview = RepaintBoundary(
      key: _previewFreezeKey,
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: dim.width,
          height: dim.height,
          child: CameraPreview(_controller!),
        ),
      ),
    );
    Widget preview = AnimatedBuilder(
      animation: Listenable.merge([
        _zoomNotifier,
        _committedHwZoomNotifier,
        _isPinchZoomingNotifier,
      ]),
      child: rawPreview,
      builder: (_, child) {
        final zoom = _zoomNotifier.value;
        final digitalScale = _digitalPreviewScaleFor(zoom);
        final effectiveScale = _isDemoMode
            ? digitalScale
            : digitalScale.clamp(1.0, 2.5);
        if ((effectiveScale - 1.0).abs() <= 0.003) {
          return child!;
        }
        return ClipRect(
          child: Transform.scale(
            scale: effectiveScale,
            child: child,
          ),
        );
      },
    );
    final filterMatrix =
        SettingsController.instance.settings.colorFilter.colorMatrix;
    if (filterMatrix != null) {
      preview = ColorFiltered(
        colorFilter: ColorFilter.matrix(filterMatrix),
        child: preview,
      );
    }

    final bool isReady = _isCameraInitialized &&
        _controller != null &&
        _cameraErrorMessage == null;

    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF0E141B)),
        if (_cameraErrorMessage != null)
          _buildCameraErrorOverlay(colors)
        else if (!isReady &&
            !_isSwitchingLens &&
            !_isSoftReinitializing &&
            _isInitialColdBoot)
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    valueColor: AlwaysStoppedAnimation(colors.sky),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  AppStrings.t('Đang khởi động máy ảnh...', 'Starting camera...'),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.78),
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        AnimatedOpacity(
          key: const ValueKey('camera_preview_fade'),
          opacity: isReady ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: preview,
        ),
      ],
    );
  }

  Widget _buildCameraErrorOverlay(FulookColors colors) {
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.09),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.16),
                    ),
                  ),
                  child: Icon(
                    _isCameraPermissionDenied
                        ? Icons.no_photography_outlined
                        : Icons.videocam_off_outlined,
                    size: 28,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _cameraErrorMessage ??
                      AppStrings.t(
                        'Không thể kết nối máy ảnh',
                        'Unable to connect to camera',
                      ),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.90),
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    TextButton.icon(
                      key: const ValueKey('camera_retry_init_btn'),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        setState(() => _cameraErrorMessage = null);
                        unawaited(_initCameras());
                      },
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(AppStrings.t('Thử lại', 'Retry')),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: colors.skyDeep.withValues(alpha: 0.90),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 10,
                        ),
                        shape: const StadiumBorder(),
                      ),
                    ),
                    if (_isCameraPermissionDenied)
                      TextButton.icon(
                        key: const ValueKey('camera_open_settings_btn'),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          unawaited(openAppSettings());
                        },
                        icon: const Icon(Icons.settings_outlined, size: 17),
                        label: Text(AppStrings.t('Mở Cài đặt', 'Open Settings')),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          backgroundColor: Colors.white.withValues(alpha: 0.14),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          shape: const StadiumBorder(),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _ensureGhostSizeMeasured(String path) {
    if (_ghostMeasuredPath == path) return;
    _ghostMeasuredPath = path;
    _ghostMeasuredSize = null;
    final ImageProvider baseProvider = FileImage(File(path));
    final ImageProvider provider =
        ResizeImage.resizeIfNeeded(1600, null, baseProvider);
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool _) {
        stream.removeListener(listener);
        if (!mounted || _ghostMeasuredPath != path) return;
        final sz = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        if (_ghostMeasuredSize != sz) {
          setState(() => _ghostMeasuredSize = sz);
        }
      },
      onError: (_, _) {
        stream.removeListener(listener);
      },
    );
    stream.addListener(listener);
  }

  Future<void> _loadCompareRecentPhotos() async {
    if (_isLoadingCompareRecent) return;
    _isLoadingCompareRecent = true;
    try {
      final all = await StorageService.instance.getSavedPhotos();
      final photos = all
          .where((f) => !StorageService.isVideo(f.path))
          .take(16)
          .toList();
      if (!mounted) return;
      setState(() => _compareRecentPhotos = photos);
    } catch (_) {
    } finally {
      _isLoadingCompareRecent = false;
    }
  }

  Future<void> _ensureVideoThumbCached(String videoPath) async {
    if (videoPath.isEmpty ||
        _videoThumbCache.containsKey(videoPath) ||
        _videoThumbLoading.contains(videoPath)) {
      return;
    }
    _videoThumbLoading.add(videoPath);
    try {
      var frame = await StorageService.instance.extractVideoFrame(
        videoPath,
        200,
        maxWidth: 256,
      );
      frame ??= await StorageService.instance.extractVideoFrame(
        videoPath,
        0,
        maxWidth: 256,
      );
      if (!mounted || frame == null || frame.isEmpty) return;
      if (_videoThumbCache.length >= 16) {
        _videoThumbCache.remove(_videoThumbCache.keys.first);
      }
      setState(() => _videoThumbCache[videoPath] = frame!);
    } catch (_) {
    } finally {
      _videoThumbLoading.remove(videoPath);
    }
  }

  bool get _isComparePickingActive {
    if (_cameraMode != CameraMode.compare ||
        _isRecordingVideo ||
        _isQuickToolsOpen) {
      return false;
    }
    return _isComparePickerOpen ||
        _ghostPhotoPath == null ||
        _ghostPhotoPath!.isEmpty;
  }

  double get _comparePickerExtraBottomOffset => 0.0;

  Widget _buildComparePhotoPickerStrip(
    FulookColors colors,
    _CameraGeometry geo,
  ) {
    final double slotH = geo.zoomRowH + geo.shutterRowH;
    final double thumbH = math.min(72.0, math.max(32.0, slotH - 10.0));
    final double thumbW = (thumbH * 0.8).roundToDouble();

    return MediaQuery.withNoTextScaling(
      child: Padding(
        key: const ValueKey('compare_recent_picker_strip'),
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
        child: SizedBox(
          height: thumbH,
          child: _compareRecentPhotos.isEmpty
              ? Center(
                  child: _isLoadingCompareRecent
                      ? Text(
                          '...',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.72),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        )
                      : TextButton.icon(
                          key: const ValueKey('compare_empty_capture_btn'),
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            unawaited(_switchCameraMode(CameraMode.photo));
                          },
                          icon: const Icon(Icons.camera_alt_outlined, size: 16),
                          label: Text(
                            AppStrings.t(
                              'Chưa có ảnh — Chụp ảnh Trước ngay',
                              'No photos yet — Capture Before photo',
                            ),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            backgroundColor: colors.skyDeep.withValues(alpha: 0.86),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            shape: const StadiumBorder(),
                          ),
                        ),
                )
              : ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _compareRecentPhotos.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final file = _compareRecentPhotos[idx];
                    final selected = _ghostPhotoPath != null &&
                        _ghostPhotoPath!.isNotEmpty &&
                        file.path == _ghostPhotoPath;
                    return GestureDetector(
                      key: ValueKey('compare_recent_thumb_$idx'),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        unawaited(_selectCompareReferencePhoto(file.path));
                      },
                      child: Container(
                        width: thumbW,
                        height: thumbH,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: selected
                                ? colors.sky
                                : Colors.white.withValues(alpha: 0.28),
                            width: selected ? 2.2 : 1.0,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Image.file(
                          file,
                          fit: BoxFit.cover,
                          cacheWidth: 200,
                          errorBuilder: (_, _, _) => const ColoredBox(
                            color: Color(0xFF1E293B),
                            child: Icon(
                              Icons.broken_image_outlined,
                              size: 18,
                              color: Colors.white54,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }

  Widget _buildGhostOverlayImage(
    FulookColors colors,
    Size vfSize,
    _CameraGeometry geo,
  ) {
    final path = _ghostPhotoPath;
    if (path == null || path.isEmpty) {
      return const SizedBox.shrink();
    }
    _ensureGhostSizeMeasured(path);
    final bool? ghostIsLandscape = _ghostMeasuredSize == null
        ? null
        : (_ghostMeasuredSize!.width > _ghostMeasuredSize!.height);
    final int lockedTurns =
        (ghostIsLandscape == true && !geo.isLandscape) ? 1 : 0;
    final BoxFit ghostFit =
        ghostIsLandscape == null ? BoxFit.contain : BoxFit.cover;

    final refImage = RotatedBox(
      quarterTurns: lockedTurns,
      child: SizedBox.expand(
        child: Image.file(
          File(path),
          fit: ghostFit,
          cacheWidth: 1600,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );

    if (_compareSplitMode) {
      return Positioned.fill(
        child: IgnorePointer(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRect(
                clipper: SplitLeftClipper(_compareSplitFraction),
                child: refImage,
              ),
              Positioned(
                left: (vfSize.width * _compareSplitFraction) - 0.75,
                top: 0,
                bottom: 0,
                width: 1.5,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.sky,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.45),
                        blurRadius: 4,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Positioned.fill(
      child: IgnorePointer(
        child: Opacity(
          opacity: _ghostOpacity.clamp(0.15, 0.75),
          child: refImage,
        ),
      ),
    );
  }

  Widget _buildProPreviewHudPill(SettingsModel settings) {
    return ListenableBuilder(
      listenable: ProService.instance,
      builder: (context, _) {
        if (ProService.instance.isPro ||
            !ProService.hasProOnlyStampSettings(settings)) {
          return const SizedBox.shrink();
        }
        final summary = ProService.proStampFeatureSummary(settings);
        return MediaQuery.withNoTextScaling(
          child: Container(
            key: const ValueKey('camera_pro_preview_pill'),
            padding: const EdgeInsets.fromLTRB(10, 4, 5, 4),
            decoration: BoxDecoration(
              color: const Color(0xCC111827),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: const Color(0x99FBBF24),
                width: 0.9,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => ProService.showPaywall(
                    context,
                    featureTitle: summary,
                    onSwitchToFree: () => unawaited(_revertProStampToFree()),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.workspace_premium_rounded,
                        size: 14,
                        color: Color(0xFFFBBF24),
                      ),
                      const SizedBox(width: 5),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 165),
                        child: Text(
                          AppStrings.t('Xem thử Pro', 'Pro Preview'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 7),
                GestureDetector(
                  key: const ValueKey('camera_revert_pro_preview_btn'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    unawaited(_revertProStampToFree());
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      AppStrings.t('Tắt Pro', 'Free'),
                      style: const TextStyle(
                        color: Color(0xFFFDE68A),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCompareOrientationHintPill(
    FulookColors colors, {
    required bool ghostIsLandscape,
  }) {
    return Container(
      key: const ValueKey('compare_orientation_hint_pill'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colors.sky.withValues(alpha: 0.65),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            ghostIsLandscape
                ? Icons.stay_current_landscape_rounded
                : Icons.stay_current_portrait_rounded,
            size: 14,
            color: colors.sky,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              ghostIsLandscape
                  ? AppStrings.t(
                      'Ảnh mẫu chụp Ngang — xoay ngang máy để khớp',
                      'Reference is Landscape — rotate device to match',
                    )
                  : AppStrings.t(
                      'Ảnh mẫu chụp Dọc — dựng dọc máy để khớp',
                      'Reference is Portrait — hold upright to match',
                    ),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGhostEmptyNoticePill(FulookColors colors) => _hudPill(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.layers_outlined, size: 13, color: colors.sky),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                AppStrings.t('Chọn ảnh mẫu', 'Select reference'),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 11.5),
              ),
            ),
          ],
        ),
      );

  Widget _buildSplitCurtainHandle(
    FulookColors colors,
    Size vfSize,
    _CameraGeometry geo,
  ) {
    final minX = math.max(22.0, geo.vfInsetLeft + 8.0);
    final maxX =
        math.max(minX, vfSize.width - math.max(22.0, geo.vfInsetRight + 8.0));
    final x = (vfSize.width * _compareSplitFraction).clamp(minX, maxX);
    final safeCenterY =
        (geo.vfInsetTop + (vfSize.height - geo.vfInsetBottom)) * 0.5;
    return Positioned(
      left: x - 20,
      top: safeCenterY - 20,
      width: 40,
      height: 40,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) {
          final next = ((_compareSplitFraction * vfSize.width) + d.delta.dx) /
              math.max(1.0, vfSize.width);
          setState(() => _compareSplitFraction = next.clamp(0.08, 0.92));
        },
        child: Center(
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.24),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 1.6),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 6,
                ),
              ],
            ),
            child: const Icon(
              Icons.compare_arrows_rounded,
              size: 18,
              color: Colors.white,
              shadows: _compareHudShadows,
            ),
          ),
        ),
      ),
    );
  }

  static const List<Shadow> _compareHudShadows = [
    Shadow(
      color: Color(0xCC000000),
      blurRadius: 6,
      offset: Offset(0, 1),
    ),
  ];

  Widget _buildCompareControlBar(FulookColors colors, double vfWidth) {
    final compact = vfWidth < 260;
    final sliderVal = _compareSplitMode
        ? _compareSplitFraction.clamp(0.08, 0.92)
        : _ghostOpacity.clamp(0.15, 0.75);
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _compareModeChip(
                label: AppStrings.t('Mờ', 'Opacity'),
                active: !_compareSplitMode,
                compact: compact,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _compareSplitMode = false);
                },
              ),
              Container(
                width: 1,
                height: 11,
                margin: EdgeInsets.symmetric(horizontal: compact ? 2 : 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.42),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x99000000),
                      blurRadius: 4,
                    ),
                  ],
                ),
              ),
              _compareModeChip(
                label: compact ? AppStrings.t('Đôi', 'Split') : AppStrings.t('Chia đôi', 'Split'),
                active: _compareSplitMode,
                compact: compact,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _compareSplitMode = true);
                },
              ),
            ],
          ),
          const SizedBox(width: 4),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 2.5,
                trackShape: const ShadowedSliderTrackShape(),
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white.withValues(alpha: 0.36),
                thumbColor: Colors.white,
                overlayColor: Colors.white.withValues(alpha: 0.16),
                showValueIndicator: ShowValueIndicator.never,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 6.0,
                  elevation: 2.5,
                  pressedElevation: 4.5,
                ),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 11),
              ),
              child: Slider(
                min: _compareSplitMode ? 0.08 : 0.15,
                max: _compareSplitMode ? 0.92 : 0.75,
                value: sliderVal,
                onChanged: (val) => setState(() {
                  if (_compareSplitMode) {
                    _compareSplitFraction = val;
                  } else {
                    _ghostOpacity = val;
                  }
                }),
              ),
            ),
          ),
          if (!compact)
            SizedBox(
              width: 34,
              child: Text(
                '${(sliderVal * 100).round()}%',
                textAlign: TextAlign.right,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                  shadows: _compareHudShadows,
                ),
              ),
            ),
          const SizedBox(width: 2),
          GestureDetector(
            onTap: _exitCompareMode,
            behavior: HitTestBehavior.opaque,
            child: SizedBox(
              width: 28,
              height: 28,
              child: Center(
                child: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: Colors.white.withValues(alpha: 0.90),
                  shadows: _compareHudShadows,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _compareModeChip({
    required String label,
    required bool active,
    required bool compact,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 4 : 6,
          vertical: 4,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: TextStyle(
                color: active
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.68),
                fontSize: 12,
                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                shadows: _compareHudShadows,
              ),
            ),
            const SizedBox(height: 2),
            AnimatedContainer(
              duration: _snapDur,
              curve: _snapCurve,
              width: active ? 14 : 0,
              height: 2,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(1),
                boxShadow: active
                    ? const [
                        BoxShadow(
                          color: Color(0x99000000),
                          blurRadius: 4,
                          offset: Offset(0, 1),
                        ),
                      ]
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHorizonSpiritLevel(
    FulookColors colors,
    _CameraGeometry geo,
    double iconTurns,
  ) {
    return Positioned(
      top: geo.vfInsetTop,
      bottom: geo.vfInsetBottom,
      left: geo.vfInsetLeft,
      right: geo.vfInsetRight,
      child: IgnorePointer(
        child: Center(
          child: AnimatedRotation(
            turns: iconTurns,
            duration: _snapDur,
            curve: _snapCurve,
            child: ValueListenableBuilder<LevelReading>(
            valueListenable: _levelReadingNotifier,
            builder: (_, levelReading, _) {
              final rawRoll = levelReading.rollDegrees.clamp(-45.0, 45.0);
              final isLevel = levelReading.isLevel;
              final snappedRoll =
                  (isLevel && rawRoll.abs() < 0.35) ? 0.0 : rawRoll;
              final isNearLevel = snappedRoll.abs() <= 8.0;
              final barColor = isLevel
                  ? Colors.white
                  : (isNearLevel
                      ? Colors.white.withValues(alpha: 0.90)
                      : Colors.white.withValues(alpha: 0.50));
              final refColor = isLevel
                  ? Colors.white.withValues(alpha: 0.72)
                  : Colors.white.withValues(alpha: 0.30);

              return AnimatedScale(
                scale: isLevel ? 1.04 : 1.0,
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: snappedRoll),
                  duration: const Duration(milliseconds: 85),
                  curve: Curves.easeOut,
                  builder: (_, roll, _) {
                    final near = roll.abs() <= 8.0;
                    final displayZero = isLevel || roll.abs() < 0.15;
                    final degText = displayZero
                        ? '0.0°'
                        : '${roll >= 0 ? '+' : ''}${roll.toStringAsFixed(1)}°';
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 112,
                          height: 20,
                          child: CustomPaint(
                            painter: HorizonSpiritLevelPainter(
                              rollRadians: roll * math.pi / 180.0,
                              isLevel: isLevel,
                              barColor: barColor,
                              referenceColor: refColor,
                            ),
                          ),
                        ),
                        AnimatedOpacity(
                          opacity: near ? 1.0 : 0.0,
                          duration: _snapDur,
                          child: near
                              ? Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    degText,
                                    style: TextStyle(
                                      color: isLevel
                                          ? Colors.white
                                          : Colors.white.withValues(alpha: 0.90),
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      shadows: _compareHudShadows,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                )
                              : const SizedBox(height: 15),
                        ),
                      ],
                    );
                  },
                ),
              );
            },
          ),
          ),
        ),
      ),
    );
  }

  (bool, bool) _watermarkCorner(WatermarkPosition pos, int quarterTurns) {
    const corners = [
      (true, true),
      (false, true),
      (false, false),
      (true, false),
    ];
    final baseIdx = switch (pos) {
      WatermarkPosition.topLeft => 0,
      WatermarkPosition.topRight => 1,
      WatermarkPosition.bottomRight => 2,
      WatermarkPosition.bottomLeft => 3,
    };
    return corners[(baseIdx + quarterTurns) % 4];
  }

  Widget _buildLiveWatermarkOverlay(
    SettingsModel settings,
    Size vfSize,
    int quarterTurns,
    _CameraGeometry geo,
  ) {
    final pos = settings.watermarkPosition;
    final (isLeft, isTop) = _watermarkCorner(pos, quarterTurns);
    final shortEdge = math.min(vfSize.width, vfSize.height);
    final double margin = (shortEdge * FulookWatermarkFormatter.marginFraction)
        .clamp(8.0, math.max(8.0, shortEdge * 0.25))
        .toDouble();

    // Anchor live watermark strictly at the TRUE frame margin (1:1 WYSIWYG with
    // exported photo & video across 4:3, 1:1, 16:9, and Full — never pushed inward
    // away from the frame edge behind the translucent chrome).
    final double insetTop = margin;
    final double insetBottom = margin;
    final double insetLeft = margin;
    final double insetRight = margin;

    final top = isTop ? insetTop : null;
    final bottom = isTop ? null : insetBottom;
    final left = isLeft ? insetLeft : null;
    final right = isLeft ? null : insetRight;
    final availW = math.max(80.0, vfSize.width - insetLeft - insetRight);
    final availH = math.max(40.0, vfSize.height - insetTop - insetBottom);
    final isRot = quarterTurns == 1 || quarterTurns == 3;
    final availSpan = math.max(
      100.0,
      isRot ? availH : availW,
    );
    final previewScale =
        shortEdge / FulookWatermarkFormatter.referenceShortEdge;
    final hasLiveMiniMapCoords = settings.effectiveMiniMapCoords(
          gpsLat: _currentPosition?.latitude,
          gpsLng: _currentPosition?.longitude,
        ) !=
        null;
    final maxWidth = FulookWatermarkFormatter.computeEffectiveWatermarkMaxWidth(
      settings: settings,
      availSpan: availSpan,
      shortEdge: shortEdge,
      frameScale: previewScale,
      hasMiniMapCoords: hasLiveMiniMapCoords,
    );
    final wmAlignment = Alignment(isLeft ? -1.0 : 1.0, isTop ? -1.0 : 1.0);

    return Positioned(
      left: left,
      right: right,
      top: top,
      bottom: bottom,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _isRecordingVideo ? null : _openStampStudio,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: availW, maxHeight: availH),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: wmAlignment,
            child: RepaintBoundary(
              child: RotatedBox(
                quarterTurns: quarterTurns,
                child: Hero(
                  tag: FulookHeroTags.cameraToStudioCard,
                  child: Material(
                    type: MaterialType.transparency,
                    child: ValueListenableBuilder<DateTime>(
                      valueListenable: _timestampNotifier,
                      builder: (context, now, _) {
                        Widget buildStamp(double? heading) =>
                            FulookWatermarkWidget(
                              settings: settings,
                              timestamp: settings.effectiveDateTime(now),
                              position: _currentPosition,
                              address: settings.effectiveAddress(
                                _currentAddress ??
                                    LocationService.instance.currentAddress,
                              ),
                              compassHeading: settings.showHeading
                                  ? (heading ??
                                      LocationService.instance
                                          .effectiveHeading(_currentPosition))
                                  : null,
                              gnss: _currentGnss,
                              env: _currentEnv.hasData
                                  ? _currentEnv
                                  : LocationService.instance.currentEnvironment,
                              shortHash: settings.showHash
                                  ? _computePreviewShortHash(
                                      settings, _currentPosition, now)
                                  : null,
                              previewScale: previewScale,
                              rightAligned:
                                  pos == WatermarkPosition.bottomRight ||
                                      pos == WatermarkPosition.topRight,
                              maxWidth: maxWidth,
                            );
                        if (!settings.showHeading) {
                          return buildStamp(null);
                        }
                        return ValueListenableBuilder<double?>(
                          valueListenable: _compassHeadingNotifier,
                          builder: (context, heading, _) => buildStamp(heading),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLiveStandaloneMiniMapOverlay(
    SettingsModel settings,
    Size vfSize,
    int quarterTurns,
    _CameraGeometry geo,
  ) {
    final coords = settings.effectiveMiniMapCoords(
      gpsLat: _currentPosition?.latitude,
      gpsLng: _currentPosition?.longitude,
    );
    if (coords == null) {
      return const SizedBox.shrink();
    }
    final (isLeft, isTop) =
        _watermarkCorner(settings.effectiveMiniMapPosition, quarterTurns);
    final shortEdge = math.min(vfSize.width, vfSize.height);
    final double margin = (shortEdge * FulookWatermarkFormatter.marginFraction)
        .clamp(8.0, math.max(8.0, shortEdge * 0.25))
        .toDouble();
    final previewScale =
        shortEdge / FulookWatermarkFormatter.referenceShortEdge;
    final mapSize = FulookWatermarkFormatter.computeStandaloneMiniMapSize(
      frameScale: previewScale,
      shortEdge: shortEdge,
      sizePercent: settings.miniMapSizePercent,
    );
    final double insetLeft = margin;
    return Positioned(
      left: isLeft ? insetLeft : null,
      right: isLeft ? null : margin,
      top: isTop ? margin : null,
      bottom: isTop ? null : margin,
      child: GestureDetector(
        key: const ValueKey('camera_standalone_minimap_overlay'),
        behavior: HitTestBehavior.opaque,
        onTap: _isRecordingVideo ? null : _openStampStudio,
        child: RotatedBox(
          quarterTurns: quarterTurns,
          child: FulookStandaloneMiniMapWidget(
            latitude: coords.latitude,
            longitude: coords.longitude,
            shape: settings.miniMapShape,
            size: mapSize,
            scale: previewScale,
            opacity: settings.miniMapOpacity,
            showOfflineGridFallback: true,
          ),
        ),
      ),
    );
  }

  Widget _buildFocusAndEvOverlay(
    FulookColors colors,
    Size vfSize,
    _CameraGeometry geo,
  ) {
    final pt = _focusPoint!;
    const double reticleSize = 68.0;
    const double sliderW = 44.0;
    const double sliderH = 108.0;

    final minX = math.max(8.0, geo.vfInsetLeft - 6.0);
    final maxRight = math.max(
      minX + reticleSize,
      vfSize.width - math.max(8.0, geo.vfInsetRight - 6.0),
    );
    final minY = math.max(16.0, geo.vfInsetTop);
    final maxBottom = math.max(
      minY + reticleSize,
      vfSize.height - geo.vfInsetBottom,
    );

    final placeLeft = pt.dx + reticleSize / 2 + sliderW + 12 > maxRight;
    final reticleLeft = (pt.dx - reticleSize / 2)
        .clamp(minX, math.max(minX, maxRight - reticleSize))
        .toDouble();
    final reticleTop = (pt.dy - reticleSize / 2)
        .clamp(minY, math.max(minY, maxBottom - reticleSize))
        .toDouble();
    final sliderLeft =
        (placeLeft ? reticleLeft - sliderW - 4 : reticleLeft + reticleSize + 4)
            .clamp(4.0, math.max(4.0, vfSize.width - sliderW))
            .toDouble();
    final sliderTop = (pt.dy - sliderH / 2)
        .clamp(minY, math.max(minY, maxBottom - sliderH - 12.0))
        .toDouble();

    final normEv = ((_evValue - _effectiveEvMin) /
            math.max(0.01, _effectiveEvMax - _effectiveEvMin))
        .clamp(0.0, 1.0);
    final sunTop = (1.0 - normEv) * (sliderH - 22.0);
    final reticleColor = _isAeAfLocked ? const Color(0xFFF59E0B) : Colors.white;
    final evAdjusted = _isDraggingEv || _evValue.abs() >= 0.05;
    final railOpacity = _isDraggingEv ? 1.0 : (evAdjusted ? 0.85 : 0.48);

    return FadeTransition(
      opacity: _focusFadeOpacity,
      child: Stack(
        children: [
          Positioned(
            left: reticleLeft,
            top: reticleTop,
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _focusAnim,
                builder: (_, child) =>
                    Transform.scale(scale: _focusScale.value, child: child),
                child: SizedBox(
                  width: reticleSize,
                  height: reticleSize,
                  child: CustomPaint(
                    painter: FocusReticlePainter(
                      reticleColor,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_supportsExposureOffset)
            Positioned(
              left: sliderLeft,
              top: sliderTop,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: evAdjusted ? _resetEvToZero : null,
                onVerticalDragStart: (_) {
                  _focusHideTimer?.cancel();
                  _focusFadeAnim.forward();
                  setState(() => _isDraggingEv = true);
                },
                onVerticalDragUpdate: (d) => _updateEvByDelta(d.delta.dy),
                onVerticalDragEnd: (_) {
                  setState(() => _isDraggingEv = false);
                  _scheduleFocusAutoHide();
                },
                onVerticalDragCancel: () {
                  setState(() => _isDraggingEv = false);
                  _scheduleFocusAutoHide();
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedOpacity(
                      opacity: railOpacity,
                      duration: const Duration(milliseconds: 140),
                      child: SizedBox(
                        width: 26,
                        height: sliderH,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Container(
                              width: 1.5,
                              height: sliderH - 18,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.white.withValues(alpha: 0.0),
                                    Colors.white.withValues(alpha: 0.50),
                                    Colors.white.withValues(alpha: 0.50),
                                    Colors.white.withValues(alpha: 0.0),
                                  ],
                                  stops: const [0.0, 0.14, 0.86, 1.0],
                                ),
                                borderRadius: BorderRadius.circular(1),
                              ),
                            ),
                            // Zero-EV center tick & subtle +/- end ticks
                            Container(
                              width: 6,
                              height: 1.2,
                              color: Colors.white.withValues(alpha: 0.55),
                            ),
                            Positioned(
                              top: 10,
                              child: Container(
                                width: 4,
                                height: 1,
                                color: Colors.white.withValues(alpha: 0.35),
                              ),
                            ),
                            Positioned(
                              bottom: 10,
                              child: Container(
                                width: 4,
                                height: 1,
                                color: Colors.white.withValues(alpha: 0.35),
                              ),
                            ),
                            if (evAdjusted)
                              Positioned(
                                top: math.min(sliderH / 2, sunTop + 11),
                                height: ((sliderH / 2) - (sunTop + 11)).abs(),
                                child: Container(
                                  width: 2.2,
                                  decoration: BoxDecoration(
                                    color: reticleColor,
                                    borderRadius: BorderRadius.circular(1.1),
                                  ),
                                ),
                              ),
                            Positioned(
                              top: sunTop,
                              child: AnimatedScale(
                                scale: _isDraggingEv ? 1.22 : 1.0,
                                duration: const Duration(milliseconds: 110),
                                curve: Curves.easeOutCubic,
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: Center(
                                    child: Icon(
                                      Icons.wb_sunny_rounded,
                                      size: 16,
                                      color: reticleColor,
                                      shadows: const [
                                        Shadow(
                                          color: Color(0xCC000000),
                                          blurRadius: 6,
                                        ),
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
                    AnimatedOpacity(
                      opacity: evAdjusted ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 140),
                      child: AnimatedScale(
                        scale: evAdjusted ? 1.0 : 0.86,
                        duration: const Duration(milliseconds: 140),
                        curve: Curves.easeOutCubic,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '${_evValue >= 0 ? '+' : ''}${_evValue.toStringAsFixed(1)} EV',
                            style: TextStyle(
                              color: reticleColor,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              shadows: _compareHudShadows,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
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
        ],
      ),
    );
  }

  Widget _buildVideoRecordingPill() {
    return ValueListenableBuilder<int>(
      valueListenable: _recordingSecondsNotifier,
      builder: (context, recordingSeconds, _) {
        final mins = (recordingSeconds ~/ 60).toString().padLeft(2, '0');
        final secs = (recordingSeconds % 60).toString().padLeft(2, '0');
        return _hudPill(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_isVideoPaused)
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Colors.amberAccent,
                    shape: BoxShape.circle,
                  ),
                )
              else
                FadeTransition(
                  opacity: _recPulseOpacity,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: Color(0xFFEF4444),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  _isVideoPaused ? AppStrings.t('$mins:$secs • TẠM DỪNG', '$mins:$secs • PAUSED') : '$mins:$secs',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCountdownOverlay(double iconTurns) => Positioned.fill(
        child: GestureDetector(
          onTap: _cancelCountdown,
          behavior: HitTestBehavior.opaque,
          child: ColoredBox(
            color: Colors.black.withValues(alpha: 0.30),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: AnimatedRotation(
                    turns: iconTurns,
                    duration: _snapDur,
                    curve: _snapCurve,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '$_countdownRemaining',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 88,
                            fontWeight: FontWeight.w200,
                            height: 1.0,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 8),
                        _hudPill(
                          child: Text(
                            AppStrings.t('Chạm để hủy', 'Tap to cancel'),
                            style: const TextStyle(color: Colors.white70, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );


  void _updateDeckState(VoidCallback fn) => setState(fn);
}
