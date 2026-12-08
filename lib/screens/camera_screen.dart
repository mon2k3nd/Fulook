import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:fulook/main.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/gallery_screen.dart';
import 'package:fulook/screens/offline_hub_screen.dart';
import 'package:fulook/screens/scan_review_screen.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/scan_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/services/watermark_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/camera/camera_painters.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';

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

  const _VideoSnapshot({
    required this.position,
    required this.address,
    required this.heading,
    required this.gnss,
    required this.env,
    required this.timestamp,
    required this.settings,
    required this.zoom,
  });
}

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
  final void Function(ScanQuad quad) setLiveScanQuadForTest;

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
    required this.setLiveScanQuadForTest,
  });
}

/// Minimalist, flagship field-camera screen for FULOOK.
class CameraScreen extends StatefulWidget {
  final void Function(CameraScreenDebugBridge bridge)? debugBridgeCallback;

  const CameraScreen({super.key, this.debugBridgeCallback});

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
  static const _videoWmCh = MethodChannel('com.fulook.fulook/video_watermark');
  static const _audioCh = MethodChannel('com.fulook.fulook/audio');
  static const _cameraLensCh = MethodChannel('com.fulook.fulook/camera_lens');

  static const _snapDur = Duration(milliseconds: 140);
  static const _aspectDur = Duration(milliseconds: 260);
  static const _drawerDur = Duration(milliseconds: 180);
  static const _snapCurve = Curves.easeOutCubic;
  static const double _baseFocalMm = 24.0;

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;
  bool get _isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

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
  double _ghostOpacity = 0.40;
  bool _compareSplitMode = false;
  double _compareSplitFraction = 0.50;

  bool _isQuickToolsOpen = false;

  bool _isRecordingVideo = false;
  bool _isVideoPaused = false;
  bool _isVideoTorchOn = false;
  int _activeVideoProcessingCount = 0;
  bool get _isProcessingVideo => _activeVideoProcessingCount > 0;
  final ValueNotifier<int> _recordingSecondsNotifier = ValueNotifier<int>(0);
  int _recordingElapsedMs = 0;
  DateTime? _recordingLastResumedAt;
  _VideoSnapshot? _videoStart;

  FlashMode _currentFlashMode = FlashMode.off;
  bool get _hasFlash {
    if (_isDemoMode || _cameras.isEmpty || _selectedCameraIndex >= _cameras.length) {
      return _isDemoMode || _cameras.isEmpty || _selectedCameraIndex >= _cameras.length;
    }
    final desc = _cameras[_selectedCameraIndex];
    final hwCap = _flashCapabilities[desc.name];
    if (hwCap != null) return hwCap;
    return desc.lensDirection == CameraLensDirection.back;
  }

  Offset? _focusPoint;
  bool _showFocusEvOverlay = false;
  bool _isDraggingEv = false;
  bool _isAeAfLocked = false;
  bool _hasCustomTapFocusPoint = false;
  double _evValue = 0.0;
  double _minExposureOffset = -1.5;
  double _maxExposureOffset = 1.5;
  bool _isApplyingExposure = false;
  double? _pendingExposureOffset;

  bool _isFilterBarOpen = false;
  bool _isBottomQuickMenuOpen = false;
  bool _isCapturing = false;
  bool _isBurstRunning = false;
  bool _isIntervalRunning = false;
  int _intervalShotCount = 0;
  int _intervalNextIn = 0;
  bool _selfieFillLight = false;
  int _captureSeq = 0;
  int _latestSavedSeq = 0;
  final List<Uint8List> _pendingScanPages = <Uint8List>[];
  ScanEnhanceMode _scanEnhanceMode = ScanEnhanceMode.colorEnhanced;
  Uint8List? _lastScanRawBytes;
  Uint8List? _lastScanCleanBytes;
  Uint8List? _lastScanProcessedBytes;
  ScanQuad? _lastScanQuad;
  File? _lastScanSavedFile;
  ScanEnhanceMode _lastScanEnhanceMode = ScanEnhanceMode.colorEnhanced;
  bool _showScanSavedToast = false;
  Timer? _scanSavedToastTimer;
  bool _isScanStreamActive = false;
  bool _isDetectingScanQuad = false;
  Future<void>? _scanStreamOp;
  DateTime _lastScanDetectAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _scanMissStreak = 0;
  ScanQuad? _liveScanQuad;
  ScanQuad? _liveScanSensorQuad;
  ScanQuad? _scanAnimFromQuad;
  ScanQuad? _scanAnimTargetQuad;
  Size? _lastViewfinderSize;
  bool _lastViewfinderLandscape = false;
  late final AnimationController _scanQuadAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  late final AnimationController _scanDetectFadeAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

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
    duration: const Duration(milliseconds: 240),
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
  final GlobalKey _galleryThumbKey = GlobalKey();
  final List<_FlyingThumbFlight> _flyingThumbs = [];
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
  bool _isZoomDialExpanded = false;
  bool _isDraggingZoomDial = false;
  double _vernierRawZoom = 1.0;
  bool _isSettingZoom = false;
  double? _pendingZoomTarget;
  DateTime _lastHardwareZoomAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastVernierTickIndex = -1;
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
  Timer? _intervalTimer;
  Timer? _toastTimer;

  bool get _hasHardwareZoom =>
      !_isDemoMode &&
      (_mainBackMaxZoom > _mainBackMinZoom + 0.05 ||
          _maxZoomLevel > _minZoomLevel + 0.05 ||
          _ultrawideBackCameraIndex != null);
  double get _dialMinZoom {
    if (_isDemoMode) return 0.5;
    if (_isFrontCameraActive) return _minZoomLevel;
    if (_mainBackMinZoom < 0.85 || _minZoomLevel < 0.85) {
      return math.min(_mainBackMinZoom, _minZoomLevel);
    }
    if (_ultrawideBackCameraIndex != null) return _ultrawideZoomRatio;
    return 1.0;
  }

  double get _dialMaxZoom {
    final double rawMax;
    if (_isDemoMode) {
      rawMax = 10.0;
    } else {
      final hwMax = math.max(_mainBackMaxZoom, _maxZoomLevel);
      rawMax = hwMax > _minZoomLevel + 0.05 ? math.min(hwMax, 10.0) : 5.0;
    }
    return math.max(_dialMinZoom, rawMax);
  }

  bool get _canZoom => _dialMaxZoom > _dialMinZoom + 0.05;
  double get _vernierTrackWidth {
    final octaves = math.max(1.0, math.log(_dialMaxZoom / _dialMinZoom) / math.ln2);
    return math.max(220.0, octaves * 145.0);
  }

  double get _digitalPreviewScale {
    if (_isDemoMode) return _currentZoomLevel.clamp(0.65, 6.0);
    if (_isUltrawideLensActive) return 1.0;
    if (_maxZoomLevel <= _minZoomLevel + 0.05) {
      return _currentZoomLevel.clamp(1.0, 5.0);
    }
    if (_currentZoomLevel > _maxZoomLevel + 0.01) {
      return (_currentZoomLevel / math.max(1.0, _maxZoomLevel)).clamp(1.0, 2.5);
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

  Future<void> _lockPortrait() => _isMobile
      ? _quietly(() => SystemChrome.setPreferredOrientations(
          const [DeviceOrientation.portraitUp]))
      : Future<void>.value();

  Future<void> _unlockOrientations() => _isMobile
      ? _quietly(() => SystemChrome.setPreferredOrientations(const [
            DeviceOrientation.portraitUp,
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]))
      : Future<void>.value();

  Future<void> _syncVolumeShutter({bool? forceEnabled}) async {
    if (!_isAndroid) return;
    final enabled = forceEnabled ?? (mounted && _shouldEnableVolumeShutter);
    await _quietly(() => _volumeShutterCtrlCh
        .invokeMethod<void>('setEnabled', {'enabled': enabled}));
  }

  Future<void> _playShutterAudio() async {
    if (!_isAndroid || !SettingsController.instance.settings.shutterSound) return;
    await _quietly(() => _audioCh.invokeMethod<void>('playShutter'));
  }

  void _playTickAudio() {
    final now = DateTime.now();
    if (now.difference(_lastTickAudioTime).inMilliseconds < 36) return;
    _lastTickAudioTime = now;
    HapticFeedback.selectionClick();
    if (!_isAndroid || !SettingsController.instance.settings.shutterSound) return;
    unawaited(_audioCh.invokeMethod<void>('playTick').catchError((_) {}));
  }

  void _showMicroToast(String message) {
    _toastTimer?.cancel();
    _scanSavedToastTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _showScanSavedToast = false;
      _microToastMessage = message;
    });
    _toastAnim.forward(from: 0.0);
    _toastTimer = Timer(const Duration(milliseconds: 1400), () {
      if (!mounted) return;
      _toastAnim.reverse().then((_) {
        if (mounted && _toastAnim.status == AnimationStatus.dismissed) {
          setState(() => _microToastMessage = null);
        }
      });
    });
  }

  void _showScanSavedPill() {
    _scanSavedToastTimer?.cancel();
    _toastTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _microToastMessage = null;
      _showScanSavedToast = true;
    });
    _scanSavedToastTimer = Timer(const Duration(milliseconds: 4500), () {
      if (mounted) {
        setState(() => _showScanSavedToast = false);
      }
    });
  }

  void _dismissScanSavedToast() {
    _scanSavedToastTimer?.cancel();
    if (_showScanSavedToast && mounted) {
      setState(() => _showScanSavedToast = false);
    } else {
      _showScanSavedToast = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _zoomGlideAnim.addListener(_onZoomGlideTick);
    _zoomGlideAnim.addStatusListener(_onZoomGlideStatus);
    _zoomFlingAnim.addListener(_onZoomFlingTick);
    _zoomFlingAnim.addStatusListener(_onZoomFlingStatus);
    WidgetsBinding.instance.addObserver(this);
    _lockPortrait();
    if (_isAndroid) {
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
      if (mounted) _timestampNotifier.value = DateTime.now();
    });
    _initServices();
    _initCameras();
    _loadMediaSummary();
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
          getIsAeAfLocked: () => _isAeAfLocked,
          getPhotoResolutionFallbacks: _photoResolutionFallbacks,
          getFlyingThumbCount: () => _flyingThumbs.length,
          setLiveScanQuadForTest: (quad) {
            if (!mounted) return;
            if (quad.autoDetected) {
              _liveScanSensorQuad = quad;
              _applyDetectedScanQuad(quad);
            } else {
              _scanMissStreak = 2;
              _applyScanDetectionMiss();
            }
          },
        ),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_syncVolumeShutter());
        unawaited(_verifyAndEnforceDeviceSecurity());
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
    _resumeCameraSensorsForRoute();
  }

  @override
  void didPop() {
    _stopIntervalometer(silent: true);
    _pauseCameraSensorsForRoute();
  }

  void _pauseCameraSensorsForRoute() {
    _isRoutePaused = true;
    _isQuickToolsOpen = false;
    _isFilterBarOpen = false;
    _isZoomDialExpanded = false;
    _zoomCollapseTimer?.cancel();
    _quickToolsDrawerAnim.value = 0.0;
    if (_countdownRemaining > 0) _cancelCountdown();
    _stopIntervalometer(silent: true);
    LocationService.instance.stopLevelMonitoring();
    _wasSensorDataEnabled = false;
    LocationService.instance.stopEnvironmentMonitoring();
    unawaited(_syncVolumeShutter(forceEnabled: false));
    unawaited(_stopScanImageStream());
  }

  void _resumeCameraSensorsForRoute() {
    _isRoutePaused = false;
    _syncHardwareSensors();
    unawaited(_syncVolumeShutter());
    unawaited(_verifyAndEnforceDeviceSecurity());
    _syncScanImageStream();
  }

  void _initServices() {
    final loc = LocationService.instance;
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
        if (mounted) _compassHeadingNotifier.value = h;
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
    SettingsController.instance.addListener(_onSettingsChanged);
    if (!SettingsController.instance.isLoaded) {
      SettingsController.instance.load();
    }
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

    if (_isIntervalRunning &&
        SettingsController.instance.settings.intervalSeconds <= 0) {
      _stopIntervalometer(silent: true);
    }
    _syncHardwareSensors();
    unawaited(_syncVolumeShutter());

    final nextQuality = SettingsController.instance
        .clampVideoQuality(SettingsController.instance.settings.videoQuality);
    if (_cameraMode == CameraMode.video &&
        _activeVideoQuality != null &&
        nextQuality != _activeVideoQuality &&
        !_isRecordingVideo &&
        !_isDemoMode &&
        !_isAppPaused &&
        !_isInitializingCamera &&
        _cameras.isNotEmpty) {
      unawaited(_setupCameraController(
        _cameras[_selectedCameraIndex],
        softReinit: true,
      ));
    }
    setState(() {});
  }

  Future<void> _loadMediaSummary() async {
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
      final validThumb = latestAny != null &&
          (kIsWeb
              ? StorageService.instance.peekWebPhotoBytes(latestAny) != null
              : await File(latestAny).exists());
      final validPhoto = latestPhoto != null &&
          (kIsWeb
              ? StorageService.instance.peekWebPhotoBytes(latestPhoto) != null
              : await File(latestPhoto).exists());
      final validGhost = _ghostPhotoPath != null &&
          (kIsWeb
              ? StorageService.instance.peekWebPhotoBytes(_ghostPhotoPath!) !=
                  null
              : await File(_ghostPhotoPath!).exists());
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

  Future<void> _initCameras() async {
    if (_isFindingCameras || _isAppPaused) return;
    _isFindingCameras = true;
    try {
      if (!kIsWeb && !(await Permission.camera.request()).isGranted) {
        if (mounted) {
          setState(() => _cameraErrorMessage =
              'Cần quyền máy ảnh để xem trước và chụp ảnh.');
        }
        return;
      }
      final cameras = await availableCameras();
      if (!mounted) return;
      if (cameras.isEmpty) {
        setState(() => _cameraErrorMessage = 'Không tìm thấy máy ảnh.');
        return;
      }
      _cameras = cameras;
      await Future.wait([
        _detectBackCameraLenses(cameras),
        SettingsController.instance.probeHardwareVideoCapabilitiesIfNeeded(),
        SettingsController.instance
            .getHardwareFlashCapabilities()
            .then((caps) => _flashCapabilities = caps)
            .catchError((_) => <String, bool>{}),
      ]);
      if (!mounted || _isAppPaused) return;
      final backIdx = _mainBackCameraIndex ??
          cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.back);
      _selectedCameraIndex = backIdx != -1 ? backIdx : 0;
      await _setupCameraController(_cameras[_selectedCameraIndex]);
    } catch (e) {
      if (mounted) {
        setState(() => _cameraErrorMessage = 'Không thể truy cập máy ảnh: $e');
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

    if (!_isAndroid || backIndices.length < 2) return;
    try {
      final raw = await _cameraLensCh
          .invokeMapMethod<String, dynamic>('getBackCameraFocalSpecs')
          .timeout(const Duration(milliseconds: 250));
      if (raw == null || raw.isEmpty) return;

      final specs = <(int idx, double eqMm)>[];
      for (final idx in backIndices) {
        final v = raw[cameras[idx].name];
        if (v is num && v.toDouble().isFinite && v.toDouble() > 0) {
          specs.add((idx, v.toDouble()));
        }
      }
      if (specs.length < 2) return;

      var mainEntry = specs.first;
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
      _mainBackCameraIndex = mainEntry.$1;

      (int, double)? widestEntry;
      for (final entry in specs) {
        if (entry.$1 == mainEntry.$1) continue;
        if (entry.$2 >= 9.0 && entry.$2 < mainEntry.$2 * 0.72) {
          if (widestEntry == null || entry.$2 < widestEntry.$2) {
            widestEntry = entry;
          }
        }
      }
      if (widestEntry != null) {
        _ultrawideBackCameraIndex = widestEntry.$1;
        final rawRatio = (widestEntry.$2 / mainEntry.$2).clamp(0.4, 0.7);
        _ultrawideZoomRatio = rawRatio <= 0.55 ? 0.5 : 0.6;
      }
    } catch (_) {}
  }

  List<ResolutionPreset> _photoResolutionFallbacks() {
    return const [
      ResolutionPreset.max,
      ResolutionPreset.ultraHigh,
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
    if (_isInitializingCamera || _isAppPaused) return;
    _isInitializingCamera = true;
    _isSwitchingLens = isLensSwitch;
    _pendingZoomTarget = null;
    _isSettingZoom = false;
    _pendingExposureOffset = null;
    _isApplyingExposure = false;
    _lastLockedCaptureOrientation = null;
    _isAeAfLocked = false;
    _hasCustomTapFocusPoint = false;

    await SettingsController.instance.setActiveCameraId(desc.name);
    final isVideoMode = _cameraMode == CameraMode.video;
    final targetQuality = SettingsController.instance
        .clampVideoQuality(SettingsController.instance.settings.videoQuality);
    _activeVideoQuality = targetQuality;

    try {
      final prev = _controller;
      _controller = null;
      final useSoft = softReinit || isLensSwitch || !_isInitialColdBoot || prev != null;
      _isSoftReinitializing = useSoft;
      if (mounted) {
        setState(() {
          _isCameraInitialized = false;
          _isCameraBusy = true;
        });
      }
      prev?.removeListener(_onCameraControllerChanged);
      await _stopScanImageStream(controllerOverride: prev);
      if (prev != null && _currentFlashMode == FlashMode.torch) {
        await _quietly(() => prev.setFlashMode(FlashMode.off));
      }
      await prev?.dispose();
      if (!mounted || _isAppPaused) return;

      bool enableAudio = forceEnableAudio ?? false;
      if (!kIsWeb && forceEnableAudio == null) {
        try {
          enableAudio = await Permission.microphone.isGranted;
        } catch (_) {}
      }

      CameraController? initialized;
      ResolutionPreset? appliedPreset;
      Object? lastErr;
      final presets = isVideoMode
          ? _resolutionFallbacks(targetQuality)
          : _photoResolutionFallbacks();
      for (final preset in presets) {
        final candidate =
            CameraController(desc, preset, enableAudio: enableAudio);
        try {
          await candidate.initialize();
          initialized = candidate;
          appliedPreset = preset;
          break;
        } catch (e) {
          lastErr = e;
          await _quietly(() => candidate.dispose());
        }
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
        final Size? pvSize = initialized.value.previewSize;
        int? ceilingShortPx;
        if (appliedPreset != null && appliedPreset != presets.first) {
          ceilingShortPx = switch (appliedPreset) {
            ResolutionPreset.veryHigh => 1080,
            _ => 720,
          };
        } else if (kIsWeb && pvSize != null) {
          ceilingShortPx = math.min(pvSize.width, pvSize.height).round();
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
                'Camera chỉ hỗ trợ tối đa ${clamped.displayName}',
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
      await _quietly(() => initialized!.setFocusMode(FocusMode.auto));
      await _quietly(() => initialized!.setFocusPoint(null));
      await _quietly(() => initialized!.setExposureMode(ExposureMode.auto));

      try {
        final minExp = await initialized.getMinExposureOffset();
        final maxExp = await initialized.getMaxExposureOffset();
        _minExposureOffset = minExp.isFinite ? minExp : 0.0;
        _maxExposureOffset = (maxExp.isFinite && maxExp >= _minExposureOffset)
            ? maxExp
            : _minExposureOffset;
        _evValue = 0.0;
        if (_maxExposureOffset > _minExposureOffset) {
          await initialized.setExposureOffset(0.0);
        }
      } catch (_) {
        _minExposureOffset = _maxExposureOffset = _evValue = 0.0;
      }

      final isBack = desc.lensDirection == CameraLensDirection.back;
      final hwFlash = _flashCapabilities[desc.name] ?? isBack;
      final targetFlash = hwFlash ? _currentFlashMode : FlashMode.off;
      try {
        await initialized.setFlashMode(targetFlash);
      } catch (_) {
        _currentFlashMode = FlashMode.off;
        await _quietly(() => initialized!.setFlashMode(FlashMode.off));
      }

      try {
        final minZ = await initialized.getMinZoomLevel();
        final maxZ = await initialized.getMaxZoomLevel();
        _minZoomLevel = minZ.isFinite && minZ > 0 ? minZ : 1.0;
        _maxZoomLevel =
            (maxZ.isFinite && maxZ > _minZoomLevel) ? maxZ : _minZoomLevel;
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
        await _quietly(
          () => initialized!.setZoomLevel(_hardwareZoomFor(_currentZoomLevel)),
        );
      } catch (_) {
        _pendingLensSwitchZoom = null;
        _minZoomLevel = _maxZoomLevel = _currentZoomLevel = 1.0;
      }

      if (!mounted || _isAppPaused) {
        initialized.removeListener(_onCameraControllerChanged);
        await initialized.dispose();
        return;
      }
      setState(() {
        _controller = initialized;
        _isCameraInitialized = true;
        _isInitialColdBoot = false;
        _isSoftReinitializing = false;
        _isCameraBusy = false;
        _cameraErrorMessage = null;
      });
      _syncScanImageStream();
    } catch (e) {
      if (mounted) {
        setState(() {
          _controller = null;
          _isCameraInitialized = false;
          _isInitialColdBoot = false;
          _isSoftReinitializing = false;
          _isCameraBusy = false;
          _cameraErrorMessage = 'Không thể khởi tạo máy ảnh: $e';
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
        final desiredQuality = SettingsController.instance
            .clampVideoQuality(SettingsController.instance.settings.videoQuality);
        final needsAudioReinit = _pendingAudioEnableAfterInit &&
            _cameraMode == CameraMode.video &&
            _controller != null &&
            !_controller!.enableAudio;
        _pendingAudioEnableAfterInit = false;
        if (needsAudioReinit ||
            (_cameraMode == CameraMode.video &&
                _activeVideoQuality != null &&
                desiredQuality != _activeVideoQuality)) {
          unawaited(_setupCameraController(
            _cameras[_selectedCameraIndex],
            forceEnableAudio: needsAudioReinit ? true : null,
            softReinit: true,
          ));
        }
      } else {
        _pendingAudioEnableAfterInit = false;
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _handleAppPaused();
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
    _pendingZoomTarget = null;
    _pendingExposureOffset = null;
    _lastLockedCaptureOrientation = null;
    _isQuickToolsOpen = false;
    _isFilterBarOpen = false;
    _isZoomDialExpanded = false;
    _isDraggingZoomDial = false;
    _isPinchZooming = false;
    _isDraggingEv = false;
    _zoomCollapseTimer?.cancel();
    _quickToolsDrawerAnim.value = 0.0;
    unawaited(_syncVolumeShutter(forceEnabled: false));
    if (_countdownRemaining > 0) _cancelCountdown();
    if (_isIntervalRunning) _stopIntervalometer(silent: true);
    if (_isRecordingVideo) await _quietly(_stopVideoRecording);
    LocationService.instance.stopLevelMonitoring();
    _wasSensorDataEnabled = false;
    LocationService.instance.stopEnvironmentMonitoring();
    if (!_isRoutePaused) {
      LocationService.instance.stopCompass();
      LocationService.instance.stopGnssMonitoring();
    }

    final prev = _controller;
    _controller = null;
    await _stopScanImageStream(controllerOverride: prev);
    if (mounted) {
      setState(() => _isCameraInitialized = false);
    } else {
      _isCameraInitialized = false;
    }
    prev?.removeListener(_onCameraControllerChanged);
    await prev?.dispose();
  }

  Future<void> _handleAppResumed() async {
    _isAppPaused = false;
    final pendingPause = _pauseFuture;
    if (pendingPause != null) {
      await _quietly(() => pendingPause);
      if (!mounted || _isAppPaused) return;
    }
    if (!mounted) return;
    if (_subscribedRoute?.isCurrent ?? true) _lockPortrait();
    _syncHardwareSensors();
    unawaited(_syncVolumeShutter());
    LocationService.instance.checkAndRequestPermission();
    unawaited(_verifyAndEnforceDeviceSecurity());

    if (!_isCameraInitialized || _controller == null) {
      if (_isInitializingCamera || _isFindingCameras || _isDemoMode) return;
      if (!kIsWeb) {
        try {
          if (!(await Permission.camera.status).isGranted) return;
        } catch (_) {}
      }
      if (!mounted || _isAppPaused) return;
      setState(() => _cameraErrorMessage = null);
      await _quietly(() => _cameras.isNotEmpty
          ? _setupCameraController(_cameras[_selectedCameraIndex])
          : _initCameras());
    }
  }

  @override
  void dispose() {
    fulookRouteObserver.unsubscribe(this);
    _subscribedRoute = null;
    unawaited(_syncVolumeShutter(forceEnabled: false));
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
      _countdownTimer,
      _intervalTimer,
      _toastTimer,
      _scanSavedToastTimer,
    ]) {
      t?.cancel();
    }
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
    _scanQuadAnim.dispose();
    _scanDetectFadeAnim.dispose();
    _modeSwitchAnim.dispose();
    _quickToolsDrawerAnim.dispose();
    _bottomQuickMenuAnim.dispose();
    _recordingSecondsNotifier.dispose();
    _timestampNotifier.dispose();
    _compassHeadingNotifier.dispose();
    _levelReadingNotifier.dispose();
    _securityNotifier.dispose();
    _securityCheckingNotifier.dispose();
    _controller?.removeListener(_onCameraControllerChanged);
    if (_controller?.value.isStreamingImages == true) {
      unawaited(_quietly(() => _controller!.stopImageStream()));
    }
    _controller?.dispose();
    SettingsController.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  Future<void> _applyCaptureOrientationLock() async {
    if (!mounted || kIsWeb || _controller == null || !_isCameraInitialized) {
      return;
    }
    final size = MediaQuery.sizeOf(context);
    if (size.width > size.height) {
      if (_lastLockedCaptureOrientation != null) {
        _lastLockedCaptureOrientation = null;
        await _quietly(() => _controller!.unlockCaptureOrientation());
      }
      return;
    }
    final target = switch (_effectiveQuarterTurnsFor(false)) {
      1 => DeviceOrientation.landscapeLeft,
      3 => DeviceOrientation.landscapeRight,
      2 => DeviceOrientation.portraitDown,
      _ => DeviceOrientation.portraitUp,
    };
    if (target == _lastLockedCaptureOrientation) return;
    await _quietly(() async {
      await _controller!.lockCaptureOrientation(target);
      _lastLockedCaptureOrientation = target;
    });
  }

  // ===========================================================================
  // Top Bar, Quick-Tools Drawer & Navigation Actions
  // ===========================================================================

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
        _isBottomQuickMenuOpen = false;
        _bottomQuickMenuAnim.reverse();
        _isQuickToolsOpen = false;
        _isZoomDialExpanded = false;
        _quickToolsDrawerAnim.reverse();
      }
    });
  }

  Future<void> _toggleFlash() async {
    if (_isRecordingVideo || _cameraMode == CameraMode.video) {
      await _toggleVideoTorch();
      return;
    }
    if (_isCapturing || _isBurstRunning) return;
    if (!_hasFlash) {
      if (_isFrontCameraActive) {
        _toggleSelfieFillLight();
      } else {
        _showMicroToast('Camera không có đèn Flash');
      }
      return;
    }
    HapticFeedback.selectionClick();
    final (nextMode, label) = switch (_currentFlashMode) {
      FlashMode.off => (FlashMode.auto, 'Flash: Tự động'),
      FlashMode.auto => (FlashMode.always, 'Flash: Bật'),
      FlashMode.always => (FlashMode.torch, 'Flash: Đèn sáng'),
      FlashMode.torch => (FlashMode.off, 'Flash: Tắt'),
    };
    if (_isDemoMode) {
      setState(() => _currentFlashMode = nextMode);
      _showMicroToast(label);
      return;
    }
    if (_controller == null || !_isCameraInitialized) return;
    try {
      await _controller!.setFlashMode(nextMode);
      if (mounted) {
        setState(() => _currentFlashMode = nextMode);
        _showMicroToast(label);
      }
    } catch (e) {
      debugPrint('Flash error ($nextMode): $e');
      // Try sensible fallback if device rejects a specific flash mode (e.g. auto/torch)
      final fallbackMode = switch (nextMode) {
        FlashMode.auto => FlashMode.always,
        FlashMode.torch => FlashMode.off,
        _ => FlashMode.off,
      };
      try {
        await _controller!.setFlashMode(fallbackMode);
        if (mounted) {
          setState(() => _currentFlashMode = fallbackMode);
          _showMicroToast(
            fallbackMode == FlashMode.always ? 'Flash: Bật' : 'Flash: Tắt',
          );
        }
      } catch (_) {
        if (mounted) {
          setState(() => _currentFlashMode = FlashMode.off);
          _showMicroToast('Thiết bị không hỗ trợ chế độ Flash này');
        }
      }
    }
  }

  Future<void> _toggleVideoTorch() async {
    if (!_hasFlash) {
      if (_isFrontCameraActive) {
        _toggleSelfieFillLight();
      } else {
        _showMicroToast('Camera trước không có Đèn');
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
      _showMicroToast(nextTorch ? 'Đèn trợ sáng: Bật' : 'Đèn trợ sáng: Tắt');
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
        _showMicroToast(nextTorch ? 'Đèn trợ sáng: Bật' : 'Đèn trợ sáng: Tắt');
      }
    } catch (e) {
      debugPrint('Torch toggle error: $e');
      if (mounted) {
        setState(() {
          _isVideoTorchOn = false;
          _currentFlashMode = FlashMode.off;
        });
        _showMicroToast('Không thể bật đèn trợ sáng trên thiết bị này');
      }
    }
  }

  Future<void> _setTimerSeconds(int seconds) async {
    if (_isRecordingVideo) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.selectionClick();
    await SettingsController.instance.updateSettings(timerSeconds: seconds);
    _showMicroToast(seconds == 0 ? 'Hẹn giờ: Tắt' : 'Hẹn giờ: ${seconds}s');
  }

  Future<void> _setIntervalSeconds(int seconds) async {
    if (_isRecordingVideo) return;
    if (_isIntervalRunning && seconds != SettingsController.instance.settings.intervalSeconds) {
      _stopIntervalometer(silent: true);
    }
    HapticFeedback.selectionClick();
    await SettingsController.instance.updateSettings(intervalSeconds: seconds);
    _showMicroToast(
      seconds == 0 ? 'Tự động chụp: Tắt' : 'Tự động chụp: mỗi ${seconds}s',
    );
  }

  Future<void> _setGridType(GridOverlayType type) async {
    HapticFeedback.selectionClick();
    await SettingsController.instance.updateSettings(gridType: type);
    _showMicroToast('Lưới: ${type.displayName}');
  }

  Future<void> _setColorFilter(CameraFilterPreset preset) async {
    HapticFeedback.selectionClick();
    await SettingsController.instance.updateSettings(colorFilter: preset);
    if (mounted) _showMicroToast('Bộ lọc: ${preset.displayName}');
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
          ? 'Đã đặt mốc 0m tại vị trí hiện tại'
          : 'Chưa có tọa độ GPS để đặt mốc 0m',
    );
  }

  void _toggleSelfieFillLight() {
    HapticFeedback.selectionClick();
    setState(() => _selfieFillLight = !_selfieFillLight);
    if (_selfieFillLight) {
      _showMicroToast(
        _isFrontCameraActive
            ? 'Đèn selfie: Bật'
            : 'Đèn selfie: Bật (khi dùng camera trước)',
      );
    } else {
      _showMicroToast('Đèn selfie: Tắt');
    }
  }

  Future<void> _cycleAspectRatio() async {
    if (_isRecordingVideo || _isCapturing || _isBurstRunning) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.selectionClick();
    final next = switch (SettingsController.instance.settings.aspectRatio) {
      CameraAspectRatio.ratio4_3 => CameraAspectRatio.ratio16_9,
      CameraAspectRatio.ratio16_9 => CameraAspectRatio.ratio1_1,
      CameraAspectRatio.ratio1_1 => CameraAspectRatio.ratioFull,
      CameraAspectRatio.ratioFull => CameraAspectRatio.ratio4_3,
    };
    await SettingsController.instance.updateSettings(aspectRatio: next);
    _showMicroToast('Tỷ lệ: ${next.displayName}');
  }

  Future<void> _toggleWatermark() async {
    if (_isRecordingVideo) return;
    HapticFeedback.selectionClick();
    final next = !SettingsController.instance.settings.showWatermark;
    await SettingsController.instance.updateSettings(showWatermark: next);
    _showMicroToast(next ? 'Đã bật tem GPS' : 'Đã tắt tem GPS');
  }

  Future<void> _setVideoQuality(VideoQualityPreset preset) async {
    if (_isRecordingVideo) {
      _showMicroToast('Không thể đổi chất lượng khi đang quay');
      return;
    }
    if (!SettingsController.instance.isVideoQualitySupported(preset)) {
      HapticFeedback.selectionClick();
      final best = SettingsController.instance.maxSupportedVideoQuality;
      _showMicroToast(
        'Camera này không hỗ trợ ${preset.displayName} (tối đa ${best.displayName})',
      );
      return;
    }
    HapticFeedback.selectionClick();
    await SettingsController.instance.updateSettings(videoQuality: preset);
    _showMicroToast('Chất lượng Video: ${preset.displayName}');
  }

  void _exitCompareMode() {
    if (_isRecordingVideo) return;
    HapticFeedback.selectionClick();
    setState(() {
      _ghostEnabled = false;
      if (_cameraMode == CameraMode.compare) {
        _cameraMode = CameraMode.photo;
      }
    });
    _showMicroToast('Đã tắt đối chiếu');
  }

  Future<void> _switchCamera() async {
    if (_isDemoMode) {
      HapticFeedback.lightImpact();
      setState(() => _flipIconTurns += 0.5);
      _showMicroToast('Đổi ống kính (Demo)');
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
    if (_isIntervalRunning) _stopIntervalometer(silent: true);
    if (_currentFlashMode == FlashMode.torch) {
      _currentFlashMode = FlashMode.off;
    }
    setState(() {
      _flipIconTurns += 0.5;
      _showFocusEvOverlay = false;
      _isAeAfLocked = false;
      _isZoomDialExpanded = false;
      _isQuickToolsOpen = false;
      _quickToolsDrawerAnim.reverse();
    });
    _zoomCollapseTimer?.cancel();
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

  Future<void> _openStampStudio({int initialTab = 0}) => _pushRoute<void>(
        StampStudioScreen(
          previewPhotoFile:
              _latestPhotoOnlyPath != null ? File(_latestPhotoOnlyPath!) : null,
          initialTab: initialTab,
          heroTag: FulookHeroTags.cameraToStudioCard,
        ),
        reloadSettings: true,
      );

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
    if (_sessionUnseenCaptures > 0 && mounted) {
      setState(() => _sessionUnseenCaptures = 0);
    } else {
      _sessionUnseenCaptures = 0;
    }
    final path =
        await _pushRoute<String>(const GalleryScreen(), reloadMedia: true);
    if (path != null && path.trim().isNotEmpty && !StorageService.isVideo(path)) {
      final exists = kIsWeb
          ? StorageService.instance.peekWebPhotoBytes(path) != null
          : await File(path).exists();
      if (exists && mounted) {
        setState(() {
          _ghostPhotoPath = path;
          _ghostEnabled = true;
          _cameraMode = CameraMode.compare;
        });
        _showMicroToast('Đã nạp ảnh đối chiếu');
      }
    }
  }

  // ===========================================================================
  // Tap-to-Focus, AE/AF Lock, EV Exposure & Zoom / Vernier Dial
  // ===========================================================================

  Size _resolvedPreviewSize(Size vfSize, bool isLandscape) {
    final p = _controller?.value.previewSize;
    if (_controller == null ||
        !_controller!.value.isInitialized ||
        p == null ||
        p.width <= 0 ||
        p.height <= 0) {
      return vfSize;
    }
    if (kIsWeb) return p;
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
          if (!_isAeAfLocked && _hasCustomTapFocusPoint) {
            _hasCustomTapFocusPoint = false;
            final c = _controller;
            if (c != null &&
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

    lockAeAf
        ? HapticFeedback.mediumImpact()
        : HapticFeedback.selectionClick();

    setState(() {
      _focusPoint = Offset(
        local.dx.clamp(38.0, math.max(38.0, vfSize.width - 38.0)).toDouble(),
        local.dy.clamp(58.0, math.max(58.0, vfSize.height - 58.0)).toDouble(),
      );
      _showFocusEvOverlay = true;
      _isDraggingEv = false;
      _isAeAfLocked = lockAeAf;
      _hasCustomTapFocusPoint = !lockAeAf;
      if (!lockAeAf) _evValue = 0.0;
    });
    _focusAnim.forward(from: 0.0);
    _focusFadeAnim.forward();
    _scheduleFocusAutoHide();

    if (_controller == null || !_isCameraInitialized || _isDemoMode) {
      if (lockAeAf) _showMicroToast('Khóa nét/sáng (AE/AF)');
    } else {
      final c = _controller!;
      final dim = _resolvedPreviewSize(vfSize, isLandscape);
      final scale = math.max(
        vfSize.width / math.max(1.0, dim.width),
        vfSize.height / math.max(1.0, dim.height),
      );
      final rw = math.max(1.0, dim.width * scale);
      final rh = math.max(1.0, dim.height * scale);
      final pt = Offset(
        ((local.dx + (rw - vfSize.width) / 2.0) / rw).clamp(0.0, 1.0),
        ((local.dy + (rh - vfSize.height) / 2.0) / rh).clamp(0.0, 1.0),
      );

      bool activeController() =>
          mounted && c == _controller && _isCameraInitialized && c.value.isInitialized;

      if (lockAeAf) {
        if (activeController()) await _quietly(() => c.setFocusPoint(pt));
        if (activeController()) await _quietly(() => c.setExposurePoint(pt));
        if (activeController()) await _quietly(() => c.setFocusMode(FocusMode.locked));
        if (activeController()) await _quietly(() => c.setExposureMode(ExposureMode.locked));
        _showMicroToast('Khóa nét/sáng (AE/AF)');
      } else {
        if (activeController()) await _quietly(() => c.setFocusMode(FocusMode.auto));
        if (activeController()) await _quietly(() => c.setFocusPoint(pt));
        if (activeController()) await _quietly(() => c.setExposureMode(ExposureMode.auto));
        if (activeController()) await _quietly(() => c.setExposurePoint(pt));
        if (activeController() && _supportsExposureOffset) {
          await _applyExposureOffset(0.0);
        }
      }
    }

    if (triggerTouchCapture &&
        !lockAeAf &&
        mounted &&
        SettingsController.instance.settings.touchToCapture &&
        _cameraMode != CameraMode.video &&
        !_isRecordingVideo &&
        !_isCapturing &&
        !_isBurstRunning &&
        !_isIntervalRunning) {
      _onShutterPressed();
    }
  }

  Future<void> _unlockAeAf() async {
    if (!_isAeAfLocked) return;
    HapticFeedback.selectionClick();
    setState(() {
      _isAeAfLocked = false;
      _hasCustomTapFocusPoint = false;
    });
    if (_controller != null && _isCameraInitialized && !_isDemoMode) {
      await _quietly(() => _controller!.setFocusPoint(null));
      await _quietly(() => _controller!.setFocusMode(FocusMode.auto));
      await _quietly(() => _controller!.setExposurePoint(null));
      await _quietly(() => _controller!.setExposureMode(ExposureMode.auto));
    }
    _showMicroToast('Đã mở khóa AE/AF');
  }

  Future<void> _toggleQuickAeAfLock(
    Size vfSize,
    bool isLandscape, {
    bool closeQuickTools = false,
  }) async {
    if (_isAeAfLocked) {
      await _unlockAeAf();
      return;
    }
    final target =
        _focusPoint ?? Offset(vfSize.width / 2.0, vfSize.height / 2.0);
    await _setFocusPoint(
      target,
      vfSize,
      isLandscape,
      lockAeAf: true,
      triggerTouchCapture: false,
      closeQuickToolsOnTap: closeQuickTools,
    );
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

  List<double> _getQuickZoomStops() {
    if (!_canZoom) return const [1.0];
    final minZ = _dialMinZoom;
    final maxZ = _dialMaxZoom;
    final stops = <double>[];
    if (minZ < 0.85) {
      stops.add((minZ <= 0.55 ? 0.5 : double.parse(minZ.toStringAsFixed(1)))
          .clamp(minZ, maxZ));
    }
    if (minZ <= 1.0 && maxZ >= 1.0) {
      stops.add(1.0);
    } else if (stops.isEmpty) {
      stops.add(double.parse(minZ.toStringAsFixed(1)));
    }
    if (maxZ >= 2.0) stops.add(2.0);
    if (maxZ >= 5.0) stops.add(5.0);
    return stops;
  }

  int _nearestQuickStopIndex(List<double> stops) {
    int best = 0;
    double bestDist = double.infinity;
    final curLog = math.log(math.max(0.1, _currentZoomLevel));
    for (int i = 0; i < stops.length; i++) {
      final d = (math.log(math.max(0.1, stops[i])) - curLog).abs();
      if (d < bestDist) {
        bestDist = d;
        best = i;
      }
    }
    return best;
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

  void _scheduleZoomDialCollapse() {
    _zoomCollapseTimer?.cancel();
    _zoomCollapseTimer = Timer(const Duration(milliseconds: 2000), () {
      if (mounted &&
          !_isDraggingZoomDial &&
          !_isPinchZooming &&
          !_zoomFlingAnim.isAnimating) {
        setState(() => _isZoomDialExpanded = false);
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
      _maybeSwitchPhysicalBackLens(settled);
    }
  }

  void _animateZoomTo(
    double targetZoom, {
    bool expandDial = false,
    bool emitTick = true,
  }) {
    if (!_canZoom) return;
    _zoomFlingAnim.stop();
    final clamped = targetZoom.clamp(_dialMinZoom, _dialMaxZoom);
    if (emitTick) {
      HapticFeedback.selectionClick();
    }
    if ((clamped - _currentZoomLevel).abs() < 0.008) {
      _zoomGlideAnim.stop();
      _setZoomLevelLive(
        clamped,
        expandDial: expandDial,
        emitTick: false,
        cancelGlide: false,
        forceHardware: true,
      );
      return;
    }
    _zoomGlideFrom = _currentZoomLevel;
    _zoomGlideTo = clamped;
    if (expandDial) {
      setState(() => _isZoomDialExpanded = true);
      if (!_isDraggingZoomDial) _scheduleZoomDialCollapse();
    }
    _zoomGlideAnim.forward(from: 0.0);
  }

  void _setZoomLevelLive(
    double targetZoom, {
    bool expandDial = false,
    bool emitTick = true,
    bool cancelGlide = true,
    bool forceHardware = false,
  }) {
    if (!_canZoom) return;
    if (cancelGlide) {
      if (_zoomGlideAnim.isAnimating) _zoomGlideAnim.stop();
      if (_zoomFlingAnim.isAnimating) _zoomFlingAnim.stop();
    }
    final clamped = targetZoom.clamp(_dialMinZoom, _dialMaxZoom);
    final octaves = math.log(_dialMaxZoom / _dialMinZoom) / math.ln2;
    final tickIdx =
        (_zoomToLogNorm(clamped) * math.max(20, (octaves * 20).round()))
            .round();
    if (emitTick && tickIdx != _lastVernierTickIndex) {
      _lastVernierTickIndex = tickIdx;
      _playTickAudio();
    }
    setState(() {
      _currentZoomLevel = clamped;
      if (expandDial) {
        _isZoomDialExpanded = true;
        _isFilterBarOpen = false;
      }
    });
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
        !_zoomGlideAnim.isAnimating) {
      _maybeSwitchPhysicalBackLens(clamped);
    }
    if (_hasHardwareZoom &&
        _controller != null &&
        _isCameraInitialized &&
        !_isInitializingCamera) {
      _applyHardwareZoom(
        _hardwareZoomFor(clamped),
        force: forceHardware,
      );
    }
  }

  void _maybeSwitchPhysicalBackLens(double targetZoom) {
    if (!_hasHardwareZoom ||
        _ultrawideBackCameraIndex == null ||
        _mainBackCameraIndex == null ||
        _isFrontCameraActive ||
        _mainBackMinZoom < 0.85 ||
        _isRecordingVideo ||
        _isInitializingCamera ||
        _isCameraBusy) {
      return;
    }
    if (targetZoom < 0.88 && !_isUltrawideLensActive) {
      _pendingLensSwitchZoom = targetZoom;
      _selectedCameraIndex = _ultrawideBackCameraIndex!;
      unawaited(_setupCameraController(
        _cameras[_selectedCameraIndex],
        isLensSwitch: true,
      ));
    } else if (targetZoom >= 0.94 && _isUltrawideLensActive) {
      _pendingLensSwitchZoom = targetZoom;
      _selectedCameraIndex = _mainBackCameraIndex!;
      unawaited(_setupCameraController(
        _cameras[_selectedCameraIndex],
        isLensSwitch: true,
      ));
    }
  }

  Future<void> _applyHardwareZoom(
    double hwZoom, {
    bool force = false,
  }) async {
    final c = _controller;
    if (c == null ||
        !_isCameraInitialized ||
        _isCameraBusy ||
        !c.value.isInitialized) {
      return;
    }
    final safeZoom = hwZoom.clamp(_minZoomLevel, _maxZoomLevel);
    final now = DateTime.now();
    if (_isSettingZoom ||
        (!force && now.difference(_lastHardwareZoomAt).inMilliseconds < 18)) {
      _pendingZoomTarget = safeZoom;
      return;
    }
    _isSettingZoom = true;
    _lastHardwareZoomAt = now;
    await _quietly(() => c.setZoomLevel(safeZoom));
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
    _baseScale = _currentZoomLevel;
    _pinchStartScale = 1.0;
    if (details.pointerCount >= 2) {
      _zoomCollapseTimer?.cancel();
      if (!_isPinchZooming && mounted) {
        setState(() => _isPinchZooming = true);
      }
    }
  }

  void _handleViewfinderScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount >= 2) {
      if (_activeGesturePointers < 2) {
        _zoomGlideAnim.stop();
        _baseScale = _currentZoomLevel;
        _pinchStartScale = details.scale > 0.01 ? details.scale : 1.0;
      }
      _activeGesturePointers = details.pointerCount;
      _pinchOccurredInGesture = true;
      if (!_canZoom) return;
      _zoomCollapseTimer?.cancel();
      if (!_isPinchZooming && mounted) {
        setState(() => _isPinchZooming = true);
      }
      final relScale = details.scale / math.max(0.01, _pinchStartScale);
      final next = (_baseScale * relScale).clamp(_dialMinZoom, _dialMaxZoom);
      if ((next - _currentZoomLevel).abs() > 0.004 ||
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
    if (_isPinchZooming && mounted) {
      setState(() => _isPinchZooming = false);
    }
    if (hadPinch) {
      _maybeSwitchPhysicalBackLens(_currentZoomLevel);
      if (_isZoomDialExpanded) {
        _scheduleZoomDialCollapse();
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
      CameraMode.compare,
      CameraMode.photo,
      CameraMode.video,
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
    _zoomCollapseTimer?.cancel();
    _isDraggingZoomDial = true;
    _vernierRawZoom = _currentZoomLevel;
    if (!_isZoomDialExpanded || _isFilterBarOpen) {
      HapticFeedback.selectionClick();
      setState(() {
        _isZoomDialExpanded = true;
        _isFilterBarOpen = false;
      });
    }
  }

  void _handleZoomDialDragUpdate(DragUpdateDetails details) {
    if (!_canZoom) return;
    final nextU =
        (_zoomToLogNorm(_vernierRawZoom) - details.delta.dx / _vernierTrackWidth)
            .clamp(0.0, 1.0);
    _vernierRawZoom = _logNormToZoom(nextU);
    var nextZoom = _vernierRawZoom;
    final stops = _getQuickZoomStops();
    for (final s in stops) {
      if ((nextZoom - s).abs() / math.max(0.5, s) < 0.016 &&
          details.delta.dx.abs() < 4.0) {
        nextZoom = s;
        break;
      }
    }
    _setZoomLevelLive(nextZoom, expandDial: true, emitTick: true);
  }

  void _handleZoomDialDragEnd(DragEndDetails details) {
    final vx = details.velocity.pixelsPerSecond.dx;
    if (_canZoom && vx.abs() > 90.0 && mounted) {
      _isDraggingZoomDial = false;
      final startU = _zoomToLogNorm(_vernierRawZoom);
      final velU = (-vx / _vernierTrackWidth).clamp(-2.8, 2.8);
      final sim = FrictionSimulation(
        0.045,
        startU,
        velU,
        tolerance: const Tolerance(distance: 0.002, velocity: 0.02),
      );
      _zoomCollapseTimer?.cancel();
      _zoomFlingAnim.animateWith(sim);
      return;
    }
    _finishZoomDialDrag();
  }

  void _handleZoomDialDragCancel() {
    _finishZoomDialDrag();
  }

  void _finishZoomDialDrag() {
    if (!_isDraggingZoomDial && !_isZoomDialExpanded) return;
    _isDraggingZoomDial = false;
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
    if (_isIntervalRunning) _stopIntervalometer(silent: true);
    if (_cameraMode == mode || _isRecordingVideo || _isCapturing || _isBurstRunning) {
      return;
    }
    final prevMode = _cameraMode;
    _closeQuickTools();
    _zoomCollapseTimer?.cancel();
    HapticFeedback.selectionClick();
    setState(() {
      _cameraMode = mode;
      _ghostEnabled = mode == CameraMode.compare;
      _isFilterBarOpen = false;
      _isZoomDialExpanded = false;
      if (prevMode == CameraMode.video &&
          (_isVideoTorchOn || _currentFlashMode == FlashMode.torch)) {
        _isVideoTorchOn = false;
        _currentFlashMode = FlashMode.off;
      }
    });
    if (prevMode == CameraMode.video &&
        _controller != null &&
        _isCameraInitialized &&
        !_isDemoMode) {
      unawaited(_quietly(() => _controller!.setFlashMode(FlashMode.off)));
    }
    if (prevMode == CameraMode.scan && mode != CameraMode.scan) {
      unawaited(_stopScanImageStream());
      _dismissScanSavedToast();
      _scanMissStreak = 0;
      _liveScanQuad = null;
      _liveScanSensorQuad = null;
      _scanAnimFromQuad = null;
      _scanAnimTargetQuad = null;
      _scanDetectFadeAnim.value = 0.0;
    }
    _modeSwitchAnim.forward(from: 0.0);
    if (mode == CameraMode.compare) {
      _showMicroToast((_ghostPhotoPath == null && _latestPhotoOnlyPath == null)
          ? 'Chụp 1 ảnh hoặc chọn từ Thư viện'
          : 'Chế độ đối chiếu');
    } else if (mode == CameraMode.scan) {
      _showMicroToast(
        _pendingScanPages.isEmpty
            ? 'Căn tài liệu vào khung để quét'
            : 'Đang quét: ${_pendingScanPages.length} trang',
      );
      _syncScanImageStream();
    }
    if (mode == CameraMode.video &&
        !kIsWeb &&
        !_isDemoMode &&
        !_isRequestingMicPermission) {
      _isRequestingMicPermission = true;
      try {
        bool hasAudio = _controller?.enableAudio ?? false;
        if (!hasAudio) {
          final mic = await Permission.microphone.request();
          hasAudio = mic.isGranted;
        }
        if (_cameraMode == CameraMode.video &&
            !_isRecordingVideo &&
            !_isAppPaused &&
            mounted) {
          final desiredQuality = SettingsController.instance.clampVideoQuality(
            SettingsController.instance.settings.videoQuality,
          );
          final targetPreset = desiredQuality.resolutionPreset;
          final needsAudioReinit =
              hasAudio && _controller != null && !_controller!.enableAudio;
          final needsVideoQualityReinit = _controller != null &&
              desiredQuality == VideoQualityPreset.hd720 &&
              _activeAppliedPreset != ResolutionPreset.high &&
              _activeAppliedPreset != ResolutionPreset.medium;
          if (_isInitializingCamera) {
            if (needsAudioReinit) _pendingAudioEnableAfterInit = true;
          } else if ((needsAudioReinit || needsVideoQualityReinit) &&
              _cameras.isNotEmpty) {
            await _setupCameraController(
              _cameras[_selectedCameraIndex],
              forceEnableAudio: hasAudio ? true : null,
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
                forceEnableAudio: hasAudio ? true : null,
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
        (_activeAppliedPreset == ResolutionPreset.high ||
            _activeAppliedPreset == ResolutionPreset.medium)) {
      unawaited(_setupCameraController(
        _cameras[_selectedCameraIndex],
        softReinit: true,
      ));
    }
  }

  void _applyDeviceSecurityResult(DeviceSecurityCheckResult res) {
    if (!mounted) return;
    _securityNotifier.value = res;
    if (!res.isCompliant) {
      if (_countdownRemaining > 0) _cancelCountdown();
      if (_isIntervalRunning) _stopIntervalometer(silent: true);
      _showSecurityBlockDialog();
    } else if (_isSecurityDialogOpen) {
      final dlgCtx = _securityDialogContext;
      if (dlgCtx != null && dlgCtx.mounted) {
        Navigator.of(dlgCtx).pop();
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
              : 'Thiết bị chưa đạt chuẩn giờ/GPS tự động',
        );
      }
      return res;
    } finally {
      _securityCheckingNotifier.value = false;
    }
  }

  Future<bool> _ensureCompliantBeforeCapture() async {
    final res = await _verifyAndEnforceDeviceSecurity();
    if (!mounted) return false;
    if (!res.isCompliant) {
      _showSecurityBlockDialog();
      return false;
    }
    return true;
  }

  void _showSecurityBlockDialog() {
    if (_isSecurityDialogOpen || !mounted) return;
    _isSecurityDialogOpen = true;
    unawaited(
      showDialog<void>(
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
                          'Chặn chụp để bảo toàn xác thực',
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
                          'Ứng dụng yêu cầu bật Ngày & Giờ tự động, GPS tự động và không dùng giả lập vị trí mới được phép chụp ảnh hoặc quay video.',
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
                              label: const Text('Mở Cài đặt Ngày & Giờ'),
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
                              label: const Text('Mở Cài đặt GPS / Vị trí'),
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
                              label: const Text('Mở Tùy chọn nhà phát triển'),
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
                                    ? 'Đang kiểm tra...'
                                    : 'Kiểm tra lại',
                              ),
                            ),
                          ),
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
      }),
    );
  }

  void _onShutterPressed() {
    _closeQuickTools();
    if (_cameraMode == CameraMode.video) {
      if (_isRecordingVideo) {
        _toggleVideoRecording();
      } else {
        unawaited(_onShutterPressedGuarded());
      }
      return;
    }
    if (_isIntervalRunning) {
      _stopIntervalometer();
      return;
    }
    if (_countdownRemaining > 0) {
      _cancelCountdown();
      return;
    }
    if (_isBurstRunning) return;
    unawaited(_onShutterPressedGuarded());
  }

  Future<void> _onShutterPressedGuarded() async {
    if (_isSecurityCheckPending) return;
    _isSecurityCheckPending = true;
    try {
      final sec = LocationService.instance.currentDeviceSecurity;
      final canFastPath = sec.isCompliant &&
          DateTime.now().difference(sec.checkedAt).inSeconds < 5;
      if (!canFastPath && !await _ensureCompliantBeforeCapture()) return;
      if (!mounted) return;
      if (_cameraMode == CameraMode.video) {
        await _toggleVideoRecording();
        return;
      }
      final settings = SettingsController.instance.settings;
      if (settings.intervalSeconds > 0 && _cameraMode != CameraMode.scan) {
        _startIntervalometer(settings.intervalSeconds);
        return;
      }
      final secs = settings.timerSeconds;
      if (secs > 0) {
        _startCountdown(secs);
      } else {
        await _executePhotoCapture(skipSecurityPreCheck: canFastPath);
      }
    } finally {
      _isSecurityCheckPending = false;
    }
  }

  void _startCountdown(int seconds) {
    _closeQuickTools();
    setState(() => _countdownRemaining = seconds);
    _playTickAudio();
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_countdownRemaining <= 1) {
        t.cancel();
        _countdownTimer = null;
        setState(() => _countdownRemaining = 0);
        if (!_isAppPaused &&
            !_isRoutePaused &&
            _cameraMode != CameraMode.video &&
            !_isRecordingVideo) {
          unawaited(_executePhotoCapture());
        }
      } else {
        setState(() => _countdownRemaining--);
        _playTickAudio();
      }
    });
  }

  Future<void> _executePhotoCapture({bool skipSecurityPreCheck = false}) async {
    if (_cameraMode == CameraMode.scan) {
      await _captureScanPhoto(skipSecurityCheck: skipSecurityPreCheck);
      return;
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
    final imgObj = await picture.toImage(320, 440);
    final data = await imgObj.toByteData(format: ui.ImageByteFormat.png);
    imgObj.dispose();
    return data!.buffer.asUint8List();
  }

  void _syncScanImageStream() {
    if (!mounted) return;
    final shouldStream = _cameraMode == CameraMode.scan &&
        _isCameraInitialized &&
        !_isAppPaused &&
        !_isRoutePaused &&
        !_isCapturing &&
        !kIsWeb &&
        !_isDemoMode &&
        _controller != null &&
        _controller!.value.isInitialized;
    if (shouldStream && !_isScanStreamActive) {
      unawaited(_startScanImageStream());
    } else if (!shouldStream && _isScanStreamActive) {
      unawaited(_stopScanImageStream());
    }
  }

  Future<void> _startScanImageStream() {
    final prevOp = _scanStreamOp ?? Future<void>.value();
    final op = prevOp.then((_) async {
      final c = _controller;
      if (!mounted ||
          _cameraMode != CameraMode.scan ||
          !_isCameraInitialized ||
          _isAppPaused ||
          _isRoutePaused ||
          _isCapturing ||
          kIsWeb ||
          _isDemoMode ||
          c == null ||
          !c.value.isInitialized ||
          _isScanStreamActive) {
        return;
      }
      if (c.value.isStreamingImages) {
        _isScanStreamActive = true;
        return;
      }
      try {
        _isScanStreamActive = true;
        await c.startImageStream(_onScanCameraImage);
      } catch (_) {
        _isScanStreamActive = false;
      }
    });
    _scanStreamOp = op.catchError((_) {});
    return _scanStreamOp!;
  }

  Future<void> _stopScanImageStream({CameraController? controllerOverride}) {
    final prevOp = _scanStreamOp ?? Future<void>.value();
    final op = prevOp.then((_) async {
      final c = controllerOverride ?? _controller;
      _isScanStreamActive = false;
      _isDetectingScanQuad = false;
      if (c != null && c.value.isInitialized && c.value.isStreamingImages) {
        await _quietly(() => c.stopImageStream());
      }
    });
    _scanStreamOp = op.catchError((_) {});
    return _scanStreamOp!;
  }

  ({Uint8List lumaBytes, int width, int height})? _extractDownsampledLuma(
    CameraImage image,
  ) {
    if (image.planes.isEmpty || image.width <= 0 || image.height <= 0) {
      return null;
    }
    final plane = image.planes[0];
    final bytes = plane.bytes;
    if (bytes.isEmpty) return null;

    final srcW = image.width;
    final srcH = image.height;
    final scale = math.max(1.0, math.max(srcW, srcH) / 120.0);
    final dstW = math.max(8, (srcW / scale).round());
    final dstH = math.max(8, (srcH / scale).round());
    final stride = plane.bytesPerRow;
    final pixelStride = plane.bytesPerPixel ??
        (image.format.group == ImageFormatGroup.bgra8888 ? 4 : 1);
    final isBgra = image.format.group == ImageFormatGroup.bgra8888;
    final out = Uint8List(dstW * dstH);

    for (int y = 0; y < dstH; y++) {
      final sy = ((y * srcH) ~/ dstH).clamp(0, srcH - 1);
      final rowOff = sy * stride;
      final outRow = y * dstW;
      for (int x = 0; x < dstW; x++) {
        final sx = ((x * srcW) ~/ dstW).clamp(0, srcW - 1);
        final idx = rowOff + sx * pixelStride;
        if (isBgra) {
          if (idx + 2 < bytes.length) {
            final b = bytes[idx];
            final g = bytes[idx + 1];
            final r = bytes[idx + 2];
            out[outRow + x] = (b * 29 + g * 150 + r * 77) >> 8;
          }
        } else if (idx < bytes.length) {
          out[outRow + x] = bytes[idx];
        }
      }
    }
    return (lumaBytes: out, width: dstW, height: dstH);
  }

  void _onScanCameraImage(CameraImage image) {
    if (!_isScanStreamActive ||
        _cameraMode != CameraMode.scan ||
        _isDetectingScanQuad ||
        _isCapturing ||
        _isAppPaused ||
        _isRoutePaused ||
        !mounted) {
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastScanDetectAt).inMilliseconds < 380) return;

    final luma = _extractDownsampledLuma(image);
    if (luma == null) return;

    _isDetectingScanQuad = true;
    _lastScanDetectAt = now;

    final hasCamDesc =
        _cameras.isNotEmpty && _selectedCameraIndex < _cameras.length;
    final sensorOrientation =
        hasCamDesc ? _cameras[_selectedCameraIndex].sensorOrientation : 90;
    final isFront = hasCamDesc &&
        _cameras[_selectedCameraIndex].lensDirection ==
            CameraLensDirection.front;
    final uprightSwap = sensorOrientation == 90 || sensorOrientation == 270;
    final uprightW = (uprightSwap ? image.height : image.width).toDouble();
    final uprightH = (uprightSwap ? image.width : image.height).toDouble();

    unawaited(
      ScanService.instance
          .detectDocumentCornersFromLuma(
        lumaBytes: luma.lumaBytes,
        width: luma.width,
        height: luma.height,
        rotationDegrees: sensorOrientation,
      )
          .then((detected) {
        if (!mounted || !_isScanStreamActive || _cameraMode != CameraMode.scan) {
          return;
        }
        if (detected.autoDetected) {
          final sensorQuad = isFront
              ? ScanQuad(
                  topLeft: Offset(1.0 - detected.topRight.dx, detected.topRight.dy),
                  topRight: Offset(1.0 - detected.topLeft.dx, detected.topLeft.dy),
                  bottomRight:
                      Offset(1.0 - detected.bottomLeft.dx, detected.bottomLeft.dy),
                  bottomLeft:
                      Offset(1.0 - detected.bottomRight.dx, detected.bottomRight.dy),
                  autoDetected: true,
                ).clamped()
              : detected;
          _liveScanSensorQuad = sensorQuad;
          final vfQuad = _mapCameraQuadToViewfinder(
            sensorQuad,
            uprightW: uprightW,
            uprightH: uprightH,
          );
          _applyDetectedScanQuad(vfQuad);
        } else {
          _applyScanDetectionMiss();
        }
      }).catchError((_) {}).whenComplete(() {
        _isDetectingScanQuad = false;
      }),
    );
  }

  ScanQuad _mapCameraQuadToViewfinder(
    ScanQuad sensorQuad, {
    required double uprightW,
    required double uprightH,
  }) {
    final vfSize = _lastViewfinderSize;
    if (vfSize == null ||
        vfSize.width <= 1 ||
        vfSize.height <= 1 ||
        uprightW <= 1 ||
        uprightH <= 1) {
      return sensorQuad;
    }
    final dim = _lastViewfinderLandscape
        ? Size(math.max(uprightW, uprightH), math.min(uprightW, uprightH))
        : Size(math.min(uprightW, uprightH), math.max(uprightW, uprightH));
    final scale = math.max(
      vfSize.width / math.max(1.0, dim.width),
      vfSize.height / math.max(1.0, dim.height),
    );
    final rw = dim.width * scale;
    final rh = dim.height * scale;
    Offset mapPt(Offset p) => Offset(
          ((p.dx * rw - (rw - vfSize.width) * 0.5) / vfSize.width)
              .clamp(0.0, 1.0),
          ((p.dy * rh - (rh - vfSize.height) * 0.5) / vfSize.height)
              .clamp(0.0, 1.0),
        );
    return ScanQuad(
      topLeft: mapPt(sensorQuad.topLeft),
      topRight: mapPt(sensorQuad.topRight),
      bottomRight: mapPt(sensorQuad.bottomRight),
      bottomLeft: mapPt(sensorQuad.bottomLeft),
      autoDetected: sensorQuad.autoDetected,
    );
  }

  ScanQuad? _currentAnimatedScanQuad() {
    if (_scanAnimFromQuad != null && _scanAnimTargetQuad != null) {
      final t = Curves.easeOutCubic.transform(_scanQuadAnim.value);
      return ScanQuad.lerp(_scanAnimFromQuad!, _scanAnimTargetQuad!, t);
    }
    return _liveScanQuad;
  }

  void _applyDetectedScanQuad(ScanQuad vfQuad) {
    _scanMissStreak = 0;
    final prev = _currentAnimatedScanQuad();
    _scanAnimFromQuad = prev ?? vfQuad;
    _scanAnimTargetQuad = vfQuad;
    _liveScanQuad = vfQuad;
    _scanQuadAnim.forward(from: 0.0);
    if (_scanDetectFadeAnim.status != AnimationStatus.completed &&
        _scanDetectFadeAnim.status != AnimationStatus.forward) {
      _scanDetectFadeAnim.forward();
    }
    if (mounted) setState(() {});
  }

  void _applyScanDetectionMiss() {
    _scanMissStreak += 1;
    if (_scanMissStreak < 2) return;
    _liveScanSensorQuad = null;
    if (_scanDetectFadeAnim.value > 0.01 &&
        _scanDetectFadeAnim.status != AnimationStatus.reverse) {
      _scanDetectFadeAnim.reverse().then((_) {
        if (mounted && _scanDetectFadeAnim.status == AnimationStatus.dismissed) {
          setState(() {
            _liveScanQuad = null;
            _scanAnimFromQuad = null;
            _scanAnimTargetQuad = null;
          });
        }
      });
    }
  }

  Future<void> _captureScanPhoto({bool skipSecurityCheck = false}) async {
    _closeQuickTools();
    if (!skipSecurityCheck && !await _ensureCompliantBeforeCapture()) {
      return;
    }
    final loc = LocationService.instance;
    final settings = SettingsController.instance.settings;
    final pos = _currentPosition ?? loc.currentPosition;
    final addr = _currentAddress ?? loc.currentAddress;
    final heading = _compassHeadingNotifier.value ?? loc.effectiveHeading(pos);
    final gnss = _currentGnss;
    final zoomLevel = _currentZoomLevel;
    final hintedQuad = _liveScanSensorQuad ?? _liveScanQuad;
    final enhanceMode = _scanEnhanceMode;

    if (_isDemoMode) {
      if (_isCapturing) return;
      setState(() => _isCapturing = true);
      HapticFeedback.heavyImpact();
      unawaited(_playShutterAudio());
      _shutterFlashAnim.forward(from: 0.0);
      try {
        final demoBytes = await _buildDemoScanSampleBytes();
        await _finalizeAndSaveScanBytes(
          rawBytes: demoBytes,
          isDemo: true,
          hintedQuad: hintedQuad,
          enhanceMode: enhanceMode,
          settings: settings,
          position: pos,
          address: addr,
          compassHeading: heading,
          gnss: gnss,
          zoomLevel: zoomLevel,
          timestamp: DateTime.now(),
        );
      } catch (e) {
        if (mounted) {
          _showMicroToast('Không thể quét tài liệu: $e');
        }
      } finally {
        if (mounted) {
          setState(() => _isCapturing = false);
        } else {
          _isCapturing = false;
        }
      }
      return;
    }
    if (_controller == null ||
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
      await _stopScanImageStream();
      await _applyCaptureOrientationLock();
      final c = _controller!;
      if (!_isAeAfLocked && !_showFocusEvOverlay && _hasCustomTapFocusPoint) {
        _hasCustomTapFocusPoint = false;
        await _quietly(() => c.setFocusPoint(null));
        await _quietly(() => c.setFocusMode(FocusMode.auto));
      }
      if (_hasFlash) {
        await _quietly(() => c.setFlashMode(_currentFlashMode));
      }
      final XFile rawFile = await c.takePicture();
      if (!kIsWeb) rawTemp = File(rawFile.path);
      final bytes = await rawFile.readAsBytes();
      if (mounted) {
        setState(() => _isCapturing = false);
      } else {
        _isCapturing = false;
      }
      if (skipSecurityCheck && !await _ensureCompliantBeforeCapture()) {
        return;
      }
      unawaited(
        _finalizeAndSaveScanBytes(
          rawBytes: bytes,
          isDemo: false,
          hintedQuad: hintedQuad,
          enhanceMode: enhanceMode,
          settings: settings,
          position: pos,
          address: addr,
          compassHeading: heading,
          gnss: gnss,
          zoomLevel: zoomLevel,
          timestamp: DateTime.now(),
        ).catchError((Object e) {
          debugPrint('Background 1-tap scan failed: $e');
          if (mounted) {
            _showMicroToast('Không thể quét tài liệu: $e');
          }
        }),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _isCapturing = false);
        _showMicroToast('Không thể quét tài liệu: $e');
      } else {
        _isCapturing = false;
      }
    } finally {
      await _deleteQuietly(rawTemp);
      _syncScanImageStream();
    }
  }

  Future<void> _finalizeAndSaveScanBytes({
    required Uint8List rawBytes,
    required bool isDemo,
    required ScanQuad? hintedQuad,
    required ScanEnhanceMode enhanceMode,
    required SettingsModel settings,
    required Position? position,
    required String? address,
    required double? compassHeading,
    required GnssSnapshot gnss,
    required double zoomLevel,
    required DateTime timestamp,
  }) async {
    final scanResult = await ScanService.instance.autoScanDocument(
      imageBytes: rawBytes,
      hintedQuad: hintedQuad,
      mode: enhanceMode,
    );
    final shortHash = (settings.showWatermark && settings.showHash)
        ? StorageService.shortSha256(
            StorageService.computeBytesSha256(scanResult.processedBytes),
          )
        : null;
    final stampedBytes =
        await WatermarkService.instance.applyScanFooterToBytes(
      scanResult.processedBytes,
      settings: settings,
      timestamp: timestamp,
      position: position,
      address: address,
      compassHeading: compassHeading,
      shortHash: shortHash,
      projectName: settings.projectName,
      inspectorName: settings.inspectorName,
    );

    File? savedFile;
    if (!isDemo || kIsWeb) {
      savedFile = await StorageService.instance.saveScannedPhotoBytes(
        stampedBytes,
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
        originalRawBytes: settings.saveOriginal ? rawBytes : null,
      );
    }

    if (!mounted) return;
    setState(() {
      _lastScanRawBytes = rawBytes;
      _lastScanCleanBytes = scanResult.processedBytes;
      _lastScanProcessedBytes = stampedBytes;
      _lastScanQuad = scanResult.quadUsed;
      _lastScanSavedFile = savedFile;
      _lastScanEnhanceMode = enhanceMode;
      _hasValidThumbnail = true;
      _sessionUnseenCaptures += 1;
      if (savedFile != null) {
        _latestThumbnailPath = savedFile.path;
        _latestPhotoOnlyPath = savedFile.path;
      }
    });
    _launchFlyToGalleryAnimation(
      imagePath: (!isDemo && !kIsWeb) ? savedFile?.path : null,
      memoryBytes: (isDemo || kIsWeb) ? stampedBytes : null,
      isDemo: isDemo,
    );
    _showScanSavedPill();
  }

  Future<void> _openLastScanInReview() async {
    final raw = _lastScanRawBytes ?? _lastScanProcessedBytes;
    if (raw == null || raw.isEmpty) return;
    _dismissScanSavedToast();
    await _openScanReviewWithBytes(
      raw,
      preProcessedBytes: _lastScanCleanBytes,
      initialEnhanceMode: _lastScanEnhanceMode,
      existingSavedFile: _lastScanSavedFile,
      hintedQuad: _lastScanQuad,
    );
  }

  Future<void> _openScanReviewWithBytes(
    Uint8List imageBytes, {
    Uint8List? preProcessedBytes,
    ScanEnhanceMode initialEnhanceMode = ScanEnhanceMode.colorEnhanced,
    File? existingSavedFile,
    ScanQuad? hintedQuad,
  }) async {
    if (!mounted) return;
    final loc = LocationService.instance;
    final pos = _currentPosition ?? loc.currentPosition;
    final addr = _currentAddress ?? loc.currentAddress;
    final heading = _compassHeadingNotifier.value ?? loc.effectiveHeading(pos);
    final env = loc.currentEnvironment.hasData ? loc.currentEnvironment : _currentEnv;
    final handoffQuad = hintedQuad ?? _liveScanSensorQuad ?? _liveScanQuad;

    final result = await _pushRoute<ScanReviewResult>(
      ScanReviewScreen(
        initialImageBytes: imageBytes,
        existingPages: List<Uint8List>.unmodifiable(_pendingScanPages),
        initialQuad: (handoffQuad != null && handoffQuad.autoDetected)
            ? handoffQuad
            : null,
        preProcessedBytes: preProcessedBytes,
        initialEnhanceMode: initialEnhanceMode,
        existingSavedFile: existingSavedFile,
        position: pos,
        address: addr,
        compassHeading: heading,
        gnss: _currentGnss,
        env: env,
      ),
      beginOffset: const Offset(0.0, 1.0),
      reloadMedia: true,
    );
    if (!mounted || result == null) return;

    switch (result.outcome) {
      case ScanReviewOutcome.addMorePages:
        setState(() {
          _cameraMode = CameraMode.scan;
          _pendingScanPages
            ..clear()
            ..addAll(result.scannedPages);
        });
        _showMicroToast(
          _pendingScanPages.isEmpty
              ? 'Chụp trang tài liệu tiếp theo'
              : 'Đang quét: ${_pendingScanPages.length} trang · Chụp tiếp',
        );
      case ScanReviewOutcome.savedImages:
        setState(() {
          _pendingScanPages.clear();
          if (result.savedFiles.isNotEmpty) {
            final lastPath = result.savedFiles.last.path;
            _latestThumbnailPath = lastPath;
            _latestPhotoOnlyPath = lastPath;
            _hasValidThumbnail = true;
            _sessionUnseenCaptures += result.savedFiles.length;
          }
        });
        if (result.savedFiles.isNotEmpty) {
          _launchFlyToGalleryAnimation(
            imagePath: kIsWeb ? null : result.savedFiles.last.path,
            isDemo: kIsWeb,
          );
          _showMicroToast('Đã lưu ${result.savedFiles.length} ảnh quét');
        }
      case ScanReviewOutcome.exportedPdf:
        setState(() => _pendingScanPages.clear());
        _showMicroToast('Đã xuất PDF tài liệu');
      case ScanReviewOutcome.cancelled:
        break;
    }
  }

  void _startIntervalometer(int intervalSeconds) {
    if (_isIntervalRunning || intervalSeconds <= 0) return;
    _intervalTimer?.cancel();
    HapticFeedback.mediumImpact();
    setState(() {
      _isIntervalRunning = true;
      _intervalShotCount = 0;
      _intervalNextIn = intervalSeconds;
    });
    unawaited(_fireIntervalShot());
    _intervalTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted ||
          !_isIntervalRunning ||
          _isAppPaused ||
          _isRoutePaused ||
          _cameraMode == CameraMode.video ||
          _isRecordingVideo) {
        t.cancel();
        _intervalTimer = null;
        if (mounted && _isIntervalRunning) {
          setState(() => _isIntervalRunning = false);
        }
        return;
      }
      final activeInterval =
          SettingsController.instance.settings.intervalSeconds;
      if (activeInterval <= 0) {
        _stopIntervalometer(silent: true);
        return;
      }
      if (_intervalNextIn <= 1) {
        setState(() => _intervalNextIn = activeInterval);
        unawaited(_fireIntervalShot());
      } else {
        setState(() => _intervalNextIn -= 1);
      }
    });
  }

  Future<void> _fireIntervalShot() async {
    if (!_isIntervalRunning ||
        !mounted ||
        _isAppPaused ||
        _isRoutePaused ||
        _cameraMode == CameraMode.video ||
        _isRecordingVideo) {
      return;
    }
    final ok = await _captureSinglePhoto(showDemoToast: false);
    if (ok && mounted && _isIntervalRunning) {
      setState(() => _intervalShotCount += 1);
    }
  }

  void _stopIntervalometer({bool silent = false}) {
    _intervalTimer?.cancel();
    _intervalTimer = null;
    if (!_isIntervalRunning) return;
    final count = _intervalShotCount;
    if (mounted) {
      setState(() {
        _isIntervalRunning = false;
        _intervalNextIn = 0;
      });
      if (!silent) {
        HapticFeedback.lightImpact();
        _showMicroToast('Đã dừng chụp tự động ($count ảnh)');
      }
    } else {
      _isIntervalRunning = false;
      _intervalNextIn = 0;
    }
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
        _showMicroToast('Đang chụp liên tiếp $i/3...');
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
          captured == 3 ? 'Đã chụp 3 ảnh' : 'Đã chụp $captured ảnh',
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
    if (mounted && _countdownRemaining != 0) {
      setState(() => _countdownRemaining = 0);
      HapticFeedback.lightImpact();
      _showMicroToast('Đã hủy hẹn giờ');
    }
  }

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
    return StorageService.shortSha256(
      StorageService.computeBytesSha256(Uint8List.fromList(utf8.encode(seed))),
    );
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
    final vf = geo?.vfRect ?? const Rect.fromLTWH(20, 120, 280, 360);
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
    final stackBox =
        _stageStackKey.currentContext?.findRenderObject() as RenderBox?;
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
      _launchFlyToGalleryAnimation(isDemo: true);
      if (showDemoToast) _showMicroToast('Đã chụp (Demo)');
      return true;
    }
    if (_controller == null ||
        !_isCameraInitialized ||
        _isCapturing ||
        _isCameraBusy) {
      return false;
    }

    setState(() => _isCapturing = true);
    HapticFeedback.heavyImpact();
    unawaited(_playShutterAudio());
    _shutterFlashAnim.forward(from: 0.0);

    try {
      await _stopScanImageStream();
      await _applyCaptureOrientationLock();
      final c = _controller!;
      if (!_isAeAfLocked && !_showFocusEvOverlay && _hasCustomTapFocusPoint) {
        _hasCustomTapFocusPoint = false;
        await _quietly(() => c.setFocusPoint(null));
        await _quietly(() => c.setFocusMode(FocusMode.auto));
      }
      if (_hasFlash) {
        await _quietly(() => c.setFlashMode(_currentFlashMode));
      }
      final isFront = _isFrontCameraActive;
      final XFile rawFile = await c.takePicture();
      HapticFeedback.mediumImpact();

      final loc = LocationService.instance;
      final position = _currentPosition ?? loc.currentPosition;
      final address = _currentAddress ?? loc.currentAddress;
      final compassHeading =
          _compassHeadingNotifier.value ?? loc.effectiveHeading(position);
      final gnss = _currentGnss;
      final latestEnv = loc.currentEnvironment;
      final env = latestEnv.hasData ? latestEnv : _currentEnv;
      final settings = SettingsController.instance.settings;
      final Future<int?> photoNumberFuture = settings.showCounter
          ? SettingsController.instance.consumeNextPhotoNumber()
          : Future<int?>.value(null);
      final Future<bool> securityVerifyFuture = skipSecurityCheck
          ? _ensureCompliantBeforeCapture()
          : Future<bool>.value(true);
      final timestamp = DateTime.now();
      final zoomLevel = _currentZoomLevel;
      final seq = ++_captureSeq;
      final shouldMirror = isFront && settings.mirrorFrontCamera;

      if (mounted) {
        setState(() {
          _isCapturing = false;
          if (!kIsWeb) {
            _latestThumbnailPath = rawFile.path;
            _hasValidThumbnail = true;
          }
        });
        if (!kIsWeb) {
          _launchFlyToGalleryAnimation(imagePath: rawFile.path);
        }
      } else {
        _isCapturing = false;
      }

      if (kIsWeb) {
        final okSec = await securityVerifyFuture;
        if (!okSec) return false;
        final photoNumber = await photoNumberFuture;
        final webBytes = await rawFile.readAsBytes();
        if (mounted) {
          _launchFlyToGalleryAnimation(memoryBytes: webBytes);
        }
        final stampedWebBytes =
            await WatermarkService.instance.applyWatermarkToBytes(
          imageBytes: webBytes,
          settings: settings,
          position: position,
          address: address,
          compassHeading: compassHeading,
          gnss: gnss,
          env: env,
          shortHash: (settings.showWatermark && settings.showHash)
              ? StorageService.shortSha256(
                  StorageService.computeBytesSha256(webBytes))
              : null,
          photoNumber: photoNumber,
          timestamp: timestamp,
          mirrorPhoto: shouldMirror,
        );
        final savedWebFile = await StorageService.instance.savePhotoBytesForWeb(
          stampedWebBytes,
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
        );
        if (mounted) {
          setState(() {
            if (seq >= _latestSavedSeq) {
              _latestSavedSeq = seq;
              _latestPhotoOnlyPath = savedWebFile.path;
              _latestThumbnailPath = savedWebFile.path;
              _hasValidThumbnail = true;
            }
            _sessionUnseenCaptures += 1;
          });
          _thumbPopAnim.forward(from: 0.0);
          if (showDemoToast) _showMicroToast('Đã chụp ảnh (Web)');
        }
        return true;
      }

      unawaited(_processAndSavePhotoInBackground(
        seq: seq,
        rawFilePath: rawFile.path,
        settings: settings,
        position: position,
        address: address,
        compassHeading: compassHeading,
        gnss: gnss,
        env: env,
        photoNumberFuture: photoNumberFuture,
        securityVerifyFuture: securityVerifyFuture,
        timestamp: timestamp,
        zoomLevel: zoomLevel,
        mirrorPhoto: shouldMirror,
      ));
      return true;
    } catch (e) {
      if (mounted) {
        setState(() => _isCapturing = false);
        _showMicroToast('Không thể chụp ảnh: $e');
      } else {
        _isCapturing = false;
      }
      return false;
    }
  }

  Future<void> _processAndSavePhotoInBackground({
    required int seq,
    required String rawFilePath,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    required GnssSnapshot gnss,
    required EnvironmentData env,
    required Future<int?> photoNumberFuture,
    required Future<bool> securityVerifyFuture,
    required DateTime timestamp,
    required double zoomLevel,
    required bool mirrorPhoto,
  }) async {
    final rawFile = File(rawFilePath);
    File? stampedTempFile;
    try {
      final results = await Future.wait([
        securityVerifyFuture,
        photoNumberFuture,
        rawFile.readAsBytes(),
      ]);
      final isCompliant = results[0] as bool;
      if (!isCompliant) return;
      final photoNumber = results[1] as int?;
      final rawBytes = results[2] as Uint8List;
      final previewHash = (settings.showWatermark && settings.showHash)
          ? StorageService.shortSha256(
              StorageService.computeBytesSha256(rawBytes),
            )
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
        photoNumber: photoNumber,
        timestamp: timestamp,
        mirrorPhoto: mirrorPhoto,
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
        originalRawFile:
            (settings.saveOriginal && settings.showWatermark) ? rawFile : null,
      );

      if (mounted) {
        setState(() {
          if (seq >= _latestSavedSeq) {
            _latestSavedSeq = seq;
            _latestPhotoOnlyPath = savedFile.path;
            if (seq == _captureSeq || _latestThumbnailPath == rawFilePath) {
              _latestThumbnailPath = savedFile.path;
              _hasValidThumbnail = true;
            }
          }
          _sessionUnseenCaptures += 1;
        });
      }
    } catch (e) {
      debugPrint('Background photo save failed: $e');
      if (mounted) {
        if (_latestThumbnailPath == rawFilePath) {
          setState(() {
            _latestThumbnailPath = null;
            _hasValidThumbnail = false;
          });
          unawaited(_loadMediaSummary());
        }
        _showMicroToast('Lỗi lưu ảnh: $e');
      }
    } finally {
      if (!kIsWeb) {
        await _deleteQuietly(stampedTempFile);
        await _deleteQuietly(rawFile);
      }
    }
  }

  Future<void> _toggleVideoRecording() async {
    _closeQuickTools();
    _closeFilterBar();
    if (!_isRecordingVideo && !await _ensureCompliantBeforeCapture()) return;
    if (_isDemoMode) {
      HapticFeedback.mediumImpact();
      _showMicroToast('Quay video không khả dụng ở Demo');
      return;
    }
    if (_controller == null || !_isCameraInitialized || _isCameraBusy) return;
    _isRecordingVideo
        ? await _stopVideoRecording()
        : await _startVideoRecording();
  }

  Future<void> _restorePreviewFlash() async {
    if (!_hasFlash || _controller == null || !_isCameraInitialized) return;
    await _quietly(() => _controller!.setFlashMode(_currentFlashMode));
  }

  int _computeCurrentRecordingSeconds() {
    final activeMs = (_isVideoPaused || _recordingLastResumedAt == null)
        ? 0
        : DateTime.now().difference(_recordingLastResumedAt!).inMilliseconds;
    return math.max(0, (_recordingElapsedMs + activeMs) ~/ 1000);
  }

  Future<void> _startVideoRecording() async {
    if (!await _ensureCompliantBeforeCapture()) return;
    if (_controller == null ||
        !_isCameraInitialized ||
        _isRecordingVideo ||
        _isCameraBusy) {
      return;
    }
    try {
      await _applyCaptureOrientationLock();
      final torchInitiallyOn = _hasFlash &&
          (_currentFlashMode == FlashMode.always ||
              _currentFlashMode == FlashMode.torch);
      if (torchInitiallyOn) {
        await _quietly(() => _controller!.setFlashMode(FlashMode.torch));
      }

      final loc = LocationService.instance;
      final pos = _currentPosition ?? loc.currentPosition;
      _videoStart = _VideoSnapshot(
        position: pos,
        address: _currentAddress ?? loc.currentAddress,
        heading: _compassHeadingNotifier.value ?? loc.effectiveHeading(pos),
        gnss: _currentGnss,
        env: loc.currentEnvironment.hasData
            ? loc.currentEnvironment
            : _currentEnv,
        timestamp: DateTime.now(),
        settings: SettingsController.instance.settings,
        zoom: _currentZoomLevel,
      );

      HapticFeedback.heavyImpact();
      await _controller!.startVideoRecording();
      if (!mounted || _isAppPaused) {
        if (_controller != null && _controller!.value.isRecordingVideo) {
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
      await _restorePreviewFlash();
      if (mounted) _showMicroToast('Không thể quay video: $e');
    }
  }

  Future<void> _togglePauseVideoRecording() async {
    if (_controller == null || !_isRecordingVideo || _isCameraBusy) return;
    HapticFeedback.selectionClick();
    if (_isVideoPaused) {
      try {
        await _controller!.resumeVideoRecording();
        _recordingLastResumedAt = DateTime.now();
        _recPulseAnim.repeat(reverse: true);
        if (mounted) setState(() => _isVideoPaused = false);
      } catch (e) {
        if (mounted) _showMicroToast('Không thể tiếp tục quay: $e');
      }
    } else {
      try {
        await _controller!.pauseVideoRecording();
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
        if (mounted) _showMicroToast('Thiết bị không hỗ trợ tạm dừng');
      }
    }
  }

  Future<void> _stopVideoRecording() async {
    if (_controller == null || !_isRecordingVideo) return;
    HapticFeedback.heavyImpact();
    _recordingTimer?.cancel();
    _recordingTimer = null;
    _recordingLastResumedAt = null;
    _recordingElapsedMs = 0;
    _recPulseAnim.stop();
    _recPulseAnim.value = 1.0;
    if (mounted) setState(() => _isCameraBusy = true);

    XFile? recordedFile;
    try {
      recordedFile = await _controller!.stopVideoRecording();
    } catch (e) {
      if (mounted) _showMicroToast('Không thể dừng video: $e');
    } finally {
      _isVideoTorchOn = false;
      _isVideoPaused = false;
      await _restorePreviewFlash();
      _recordingSecondsNotifier.value = 0;
      if (mounted) {
        setState(() {
          _isRecordingVideo = false;
          _isCameraBusy = false;
        });
      } else {
        _isRecordingVideo = false;
        _isCameraBusy = false;
      }
    }
    if (recordedFile == null) return;

    final loc = LocationService.instance;
    final snap = _videoStart;
    _videoStart = null;
    final pos = snap?.position ?? _currentPosition ?? loc.currentPosition;
    unawaited(_processAndSaveVideoInBackground(
      rawVideoPath: recordedFile.path,
      settings: snap?.settings ?? SettingsController.instance.settings,
      position: pos,
      address: snap?.address ?? _currentAddress ?? loc.currentAddress,
      compassHeading: snap?.heading ??
          _compassHeadingNotifier.value ??
          loc.effectiveHeading(pos),
      gnss: snap?.gnss ?? _currentGnss,
      env: (snap?.env.hasData ?? false)
          ? snap!.env
          : (loc.currentEnvironment.hasData
              ? loc.currentEnvironment
              : _currentEnv),
      timestamp: snap?.timestamp ?? DateTime.now(),
      zoomLevel: snap?.zoom ?? _currentZoomLevel,
    ));
  }

  Future<void> _processAndSaveVideoInBackground({
    required String rawVideoPath,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    required GnssSnapshot gnss,
    required EnvironmentData env,
    required DateTime timestamp,
    required double zoomLevel,
  }) async {
    if (kIsWeb) {
      if (mounted) _showMicroToast('Đã quay video (Web)');
      return;
    }
    if (mounted) {
      setState(() => _activeVideoProcessingCount += 1);
    } else {
      _activeVideoProcessingCount += 1;
    }

    File? overlayPng;
    File? tempOutFile;
    File? burnedTempFile;
    File finalVideoFile = File(rawVideoPath);
    bool didBurnIn = false;

    try {
      if (_isAndroid && settings.showWatermark) {
        try {
          overlayPng =
              await WatermarkService.instance.renderWatermarkOverlayPng(
            settings: settings,
            position: position,
            address: address,
            compassHeading: compassHeading,
            gnss: gnss,
            env: env,
            shortHash: settings.showHash
                ? _computePreviewShortHash(settings, position, timestamp)
                : null,
            timestamp: timestamp,
            width: 720,
          );
          if (overlayPng != null && await overlayPng.exists()) {
            final tempOutPath =
                '${overlayPng.parent.path}/fulook_vid_wm_${DateTime.now().millisecondsSinceEpoch}.mp4';
            tempOutFile = File(tempOutPath);
            final resultPath = await _videoWmCh.invokeMethod<String>(
              'burnWatermark',
              {
                'inputPath': rawVideoPath,
                'outputPath': tempOutPath,
                'watermarkPngPath': overlayPng.path,
                'position': settings.watermarkPosition.name,
                'marginFraction': FulookWatermarkFormatter.marginFraction,
                'referenceWidth': 720.0,
              },
            );
            if (resultPath != null && resultPath.isNotEmpty) {
              final candidate = File(resultPath);
              if (await candidate.exists() && await candidate.length() > 0) {
                burnedTempFile = candidate;
                finalVideoFile = candidate;
                didBurnIn = true;
              }
            }
          }
        } catch (e) {
          debugPrint('Video watermark burn-in fallback: $e');
          didBurnIn = false;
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
          burnedIn: didBurnIn,
        ),
      );
      if (rawVideoPath != savedVideo.path) {
        await _deleteQuietly(File(rawVideoPath));
      }

      if (mounted) {
        setState(() {
          _latestThumbnailPath = savedVideo.path;
          _hasValidThumbnail = true;
          _sessionUnseenCaptures += 1;
        });
        _thumbPopAnim.forward(from: 0.0);
        _showMicroToast(didBurnIn ? 'Đã lưu video có tem GPS' : 'Đã lưu video');
      }
      HapticFeedback.mediumImpact();
    } catch (e) {
      if (mounted) _showMicroToast('Không thể lưu video: $e');
    } finally {
      await _deleteQuietly(overlayPng);
      await _deleteQuietly(tempOutFile);
      if (burnedTempFile != null && burnedTempFile.path != tempOutFile?.path) {
        await _deleteQuietly(burnedTempFile);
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

    return Scaffold(
      backgroundColor: colors.bgChrome,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final targetGeo = _CameraGeometry.compute(
            constraints: constraints,
            padding: mediaPadding,
            aspectRatio: settings.aspectRatio,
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
              final statusOverDark =
                  geo.isLandscape ? geo.vfRect.top < geo.safeTop : geo.anyOver;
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

              final Widget mainCameraCanvas = Stack(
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

                  // Layer 3: Dismiss scrim when filter strip is open (below top bar)
                  if (_isFilterBarOpen)
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: _closeFilterBar,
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
                      child: _buildLandscapeBottomZoomBar(colors, geo),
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

              final blockBack = _isQuickToolsOpen ||
                  _isFilterBarOpen ||
                  _isBottomQuickMenuOpen ||
                  _isZoomDialExpanded ||
                  _countdownRemaining > 0 ||
                  _isRecordingVideo;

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

              return PopScope(
                canPop: !blockBack,
                onPopInvokedWithResult: (didPop, _) {
                  if (didPop) return;
                  if (_isQuickToolsOpen) {
                    _closeQuickTools();
                  } else if (_isBottomQuickMenuOpen) {
                    _closeBottomQuickMenu();
                  } else if (_isFilterBarOpen) {
                    _closeFilterBar();
                  } else if (_isZoomDialExpanded) {
                    _zoomCollapseTimer?.cancel();
                    setState(() => _isZoomDialExpanded = false);
                  } else if (_countdownRemaining > 0) {
                    _cancelCountdown();
                  } else if (_isRecordingVideo) {
                    unawaited(_stopVideoRecording());
                  }
                },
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
        settings.touchToCapture ||
        settings.burstMode ||
        settings.showCompassHud ||
        _selfieFillLight ||
        settings.showLevel ||
        _ghostEnabled ||
        settings.colorFilter != CameraFilterPreset.none ||
        settings.showCounter ||
        settings.showAnchorDistance ||
        _isAeAfLocked;

    final baseInk = Color.lerp(
      colors.ink2,
      Colors.white.withValues(alpha: 0.92),
      t,
    )!;
    final activeInk = Color.lerp(colors.skyDeep, colors.sky, t)!;

    return [
      _buildTopIconSlot(
        tooltip: 'Công cụ nhanh',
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
      _buildTopIconSlot(
        tooltip: (_isRecordingVideo || _cameraMode == CameraMode.video)
            ? 'Đèn trợ sáng'
            : (_isFrontCameraActive && !_hasFlash
                ? 'Đèn màn hình selfie'
                : 'Đèn Flash'),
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
        tooltip: 'Bộ lọc màu',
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
        tooltip: 'Tỷ lệ khung hình',
        onTap: _isRecordingVideo ? null : _cycleAspectRatio,
        iconTurns: iconTurns,
        enabled: !_isRecordingVideo,
        slotSize: slotSize,
        child: Text(
          ratioLabel,
          style: TextStyle(
            color: ratioActive ? activeInk : baseInk,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
      _buildTopIconSlot(
        tooltip: 'Cài đặt',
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
            height: geo.topChromeEnd + (showFilterTray ? 68.0 : 22.0),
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
        child: _TactilePressScale(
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
        'Chụp ảnh · ${_currentZoomLevel.toStringAsFixed(1)}×',
      CameraMode.video =>
        'Quay video · ${SettingsController.instance.clampVideoQuality(settings.videoQuality).displayName}',
      CameraMode.compare => 'Đối chiếu trước / sau',
      CameraMode.scan => _pendingScanPages.isEmpty
          ? 'Quét tài liệu'
          : 'Quét tài liệu · ${_pendingScanPages.length} trang',
    };
    final hPad = drawerWidth < 260 ? 12.0 : 16.0;

    final captureTiles = <Widget>[
      _drawerGridTile(
        colors: colors,
        icon: Icons.burst_mode_outlined,
        label: 'Chụp 3×',
        active: settings.burstMode,
        onTap: () {
          HapticFeedback.selectionClick();
          final next = !settings.burstMode;
          SettingsController.instance.updateSettings(burstMode: next);
          _showMicroToast(next ? 'Chụp 3×: Bật' : 'Chụp 3×: Tắt');
        },
      ),
      _drawerGridTile(
        colors: colors,
        icon: Icons.touch_app_outlined,
        label: 'Chạm để chụp',
        active: settings.touchToCapture,
        onTap: () {
          HapticFeedback.selectionClick();
          final next = !settings.touchToCapture;
          SettingsController.instance.updateSettings(touchToCapture: next);
          _showMicroToast(next ? 'Chạm để chụp: Bật' : 'Chạm để chụp: Tắt');
        },
      ),
      _drawerGridTile(
        colors: colors,
        icon: _isAeAfLocked ? Icons.lock_rounded : Icons.lock_open_rounded,
        label: 'Khóa nét & sáng',
        active: _isAeAfLocked,
        onTap: () => _toggleQuickAeAfLock(
          geo.vfRect.size,
          geo.isLandscape,
          closeQuickTools: false,
        ),
      ),
      _drawerGridTile(
        colors: colors,
        icon: Icons.straighten_rounded,
        label: 'Thước cân bằng',
        active: settings.showLevel,
        onTap: () {
          HapticFeedback.selectionClick();
          final next = !settings.showLevel;
          SettingsController.instance.updateSettings(showLevel: next);
          _showMicroToast(next ? 'Thước cân bằng: Bật' : 'Thước cân bằng: Tắt');
        },
      ),
      if (_isFrontCameraActive)
        _drawerGridTile(
          colors: colors,
          icon: Icons.wb_incandescent_outlined,
          label: 'Đèn selfie',
          active: _selfieFillLight,
          onTap: _toggleSelfieFillLight,
        ),
    ];

    final fieldTiles = <Widget>[
      _drawerGridTile(
        colors: colors,
        icon: settings.showWatermark
            ? Icons.location_on_outlined
            : Icons.location_off_outlined,
        label: 'Hiện tem ảnh',
        active: settings.showWatermark,
        onTap: _toggleWatermark,
      ),
      _drawerGridTile(
        colors: colors,
        icon: Icons.my_location_rounded,
        label: 'Hiện tọa độ',
        active: settings.showCoordinates,
        onTap: () {
          HapticFeedback.selectionClick();
          final next = !settings.showCoordinates;
          SettingsController.instance.updateSettings(showCoordinates: next);
          _showMicroToast(next ? 'Hiện tọa độ: Bật' : 'Hiện tọa độ: Tắt');
        },
      ),
      _drawerGridTile(
        colors: colors,
        icon: Icons.format_list_numbered_rounded,
        label: 'Số thứ tự #001',
        active: settings.showCounter,
        onTap: () {
          HapticFeedback.selectionClick();
          final next = !settings.showCounter;
          SettingsController.instance.updateSettings(showCounter: next);
          _showMicroToast(next ? 'Số thứ tự: Bật' : 'Số thứ tự: Tắt');
        },
      ),
      _drawerGridTile(
        colors: colors,
        icon: Icons.explore_outlined,
        label: 'La bàn nổi',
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
                  'Thiết bị không có cảm biến la bàn',
            );
          } else {
            _showMicroToast(next ? 'La bàn nổi: Bật' : 'La bàn nổi: Tắt');
          }
        },
      ),
      if (settings.showCompassHud)
        _drawerGridTile(
          colors: colors,
          icon: settings.compassHudBackground
              ? Icons.layers_rounded
              : Icons.layers_clear_outlined,
          label: 'Nền tối la bàn',
          active: settings.compassHudBackground,
          onTap: () {
            HapticFeedback.selectionClick();
            final next = !settings.compassHudBackground;
            SettingsController.instance.updateSettings(
              compassHudBackground: next,
            );
            _showMicroToast(
              next ? 'La bàn: Có nền tối' : 'La bàn: Không nền',
            );
          },
        ),
      _drawerGridTile(
        colors: colors,
        icon: Icons.thermostat_rounded,
        label: 'Áp suất / Nhiệt độ',
        active: settings.showSensorData,
        onTap: () {
          HapticFeedback.selectionClick();
          final next = !settings.showSensorData;
          SettingsController.instance.updateSettings(showSensorData: next);
          if (next) {
            LocationService.instance.startEnvironmentMonitoring(force: true);
            _showMicroToast('Áp suất & Nhiệt độ: Bật');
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
                        'Máy không có cảm biến áp kế/nhiệt độ — cần mạng để lấy thời tiết',
                  );
                }
              }),
            );
          } else {
            _showMicroToast('Áp suất & Nhiệt độ: Tắt');
          }
        },
      ),
    ];

    final noteSubtitle = settings.showCustomNote &&
            settings.customNote.trim().isNotEmpty
        ? settings.customNote.trim()
        : (settings.showProject && settings.projectName.trim().isNotEmpty
            ? settings.projectName.trim()
            : 'Thêm tên công trình hoặc ghi chú hiện trường');
    final savedPlaceSubtitle = hasSavedPlaceActive
        ? 'Đang dùng mốc GPS tham chiếu (địa chỉ vẫn tự động)'
        : 'Chọn mốc tham chiếu đo khoảng cách';
    final loc = LocationService.instance;
    final anchorDist = loc
        .distanceFromAnchor(_currentPosition ?? loc.currentPosition)
        ?.formatted;
    final anchorSubtitle = loc.hasDistanceAnchor
        ? (anchorDist != null
            ? 'Đang bật · Cách điểm gốc $anchorDist'
            : 'Đã đặt điểm gốc 0m')
        : 'Chưa đặt điểm gốc để đo khoảng cách';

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
                              'Bảng điều khiển',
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
                        label: 'Đóng công cụ',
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
                        _drawerSectionHeader(colors, 'CHỤP & KHUNG HÌNH'),
                        const SizedBox(height: 10),
                        _drawerSegmentedControl(
                          colors: colors,
                          label: 'Hẹn giờ chụp',
                          items: [
                            for (final s in const [0, 3, 5, 10])
                              _DrawerSegItem(
                                label: s == 0 ? 'Tắt' : '${s}s',
                                active: settings.timerSeconds == s,
                                onTap: () => _setTimerSeconds(s),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _drawerSegmentedControl(
                          colors: colors,
                          label: 'Chụp định kỳ (liên tiếp)',
                          items: [
                            for (final s in const [0, 3, 5, 10])
                              _DrawerSegItem(
                                label: s == 0 ? 'Tắt' : '${s}s',
                                active: settings.intervalSeconds == s,
                                onTap: () => _setIntervalSeconds(s),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _drawerSegmentedControl(
                          colors: colors,
                          label: 'Lưới căn khung',
                          items: [
                            for (final g in GridOverlayType.values)
                              _DrawerSegItem(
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
                            label: 'Chất lượng Video',
                            items: [
                              for (final preset in VideoQualityPreset.values)
                                _DrawerSegItem(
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
                        _drawerSectionHeader(colors, 'TEM ẢNH & HIỆN TRƯỜNG'),
                        const SizedBox(height: 10),
                        _drawerTileGrid(fieldTiles),
                        if (settings.showWatermark) ...[
                          const SizedBox(height: 12),
                          _drawerSegmentedControl(
                            colors: colors,
                            label: 'Vị trí đặt tem',
                            items: [
                              for (final pos in const [
                                (WatermarkPosition.topLeft, 'T.Trái'),
                                (WatermarkPosition.topRight, 'T.Phải'),
                                (WatermarkPosition.bottomLeft, 'D.Trái'),
                                (WatermarkPosition.bottomRight, 'D.Phải'),
                              ])
                                _DrawerSegItem(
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
                            label: 'Nền khung tem',
                            items: [
                              for (final opt in const [
                                ('Không nền', 0.0),
                                ('Mờ nhẹ', 0.35),
                                ('Đậm', 0.65),
                              ])
                                _DrawerSegItem(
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
                            title: 'Ảnh logo & Giao diện tem',
                            subtitle: settings.customLogoBase64.trim().isNotEmpty
                                ? 'Đang dùng logo tùy chỉnh · Chạm để đổi'
                                : 'Đang dùng logo mặc định · Chạm để đổi ảnh',
                            active: settings.customLogoBase64.trim().isNotEmpty,
                            trailingLabel:
                                settings.customLogoBase64.trim().isNotEmpty
                                    ? 'Đặt lại'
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
                              _showMicroToast('Đã đặt lại logo mặc định');
                            },
                          ),
                        ],
                        const SizedBox(height: 12),
                        _drawerActionCard(
                          colors: colors,
                          icon: Icons.edit_note_rounded,
                          title: 'Ghi chú / Dự án',
                          subtitle: noteSubtitle,
                          active: hasQuickNote,
                          trailingLabel: hasQuickNote ? 'Đặt lại' : null,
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
                            _showMicroToast('Đã đặt lại ghi chú & dự án');
                          },
                        ),
                        const SizedBox(height: 8),
                        _drawerActionCard(
                          colors: colors,
                          icon: hasSavedPlaceActive
                              ? Icons.bookmark_rounded
                              : Icons.bookmark_border_rounded,
                          title: 'Mốc vị trí tham chiếu',
                          subtitle: savedPlaceSubtitle,
                          active: hasSavedPlaceActive,
                          trailingLabel:
                              hasSavedPlaceActive ? 'Đặt lại' : null,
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
                              _showMicroToast('Đã bỏ chọn mốc tham chiếu');
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        _drawerActionCard(
                          colors: colors,
                          icon: Icons.pin_drop_outlined,
                          title: 'Đo khoảng cách từ mốc 0m',
                          subtitle: anchorSubtitle,
                          active: settings.showAnchorDistance &&
                              loc.hasDistanceAnchor,
                          trailingLabel:
                              loc.hasDistanceAnchor ? 'Đặt lại' : 'Đặt mốc',
                          onTap: () {
                            HapticFeedback.selectionClick();
                            final next = !settings.showAnchorDistance;
                            SettingsController.instance.updateSettings(
                              showAnchorDistance: next,
                            );
                            _showMicroToast(
                              next
                                  ? 'Hiện khoảng cách mốc 0m: Bật'
                                  : 'Hiện khoảng cách mốc 0m: Tắt',
                            );
                          },
                          onTrailingTap: _handleSetDistanceAnchor,
                        ),
                        const SizedBox(height: 8),
                        _drawerActionCard(
                          colors: colors,
                          icon: Icons.satellite_alt_rounded,
                          title: 'Vệ tinh GNSS & Thực địa',
                          subtitle:
                              'Xem tín hiệu vệ tinh, mốc & công cụ offline',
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
                            label: const Text(
                              'Đặt lại mặc định',
                              style: TextStyle(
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
                          label: 'Sửa mẫu tem',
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
                          label: 'Cài đặt',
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
          'Đặt lại mặc định?',
          style: TextStyle(
            color: c.ink,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          'Khôi phục tem ảnh, logo, cỡ chữ, màu sắc và tùy chọn máy ảnh về mặc định ban đầu.',
          style: TextStyle(color: c.ink2, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text('Hủy', style: TextStyle(color: c.ink2)),
          ),
          TextButton(
            key: const ValueKey('quick_reset_all_confirm'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: c.skyDeep),
            child: const Text(
              'Đặt lại',
              style: TextStyle(fontWeight: FontWeight.w700),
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
      _isAeAfLocked = false;
    });
    _showMicroToast('Đã khôi phục cài đặt mặc định');
  }

  Widget _buildQuickScaleControl(
    FulookColors colors,
    SettingsModel settings,
  ) {
    final scaleVal = settings.fontScalePercent.clamp(60.0, 180.0);
    return _buildQuickPercentSliderControl(
      colors: colors,
      title: 'Cỡ tem',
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
        _showMicroToast('Cỡ tem: 100%');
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
      title: 'Cỡ logo',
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
        _showMicroToast('Cỡ logo: 100%');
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
                    'Đặt lại',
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
      label: 'Bộ lọc ${preset.displayName}',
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
    required List<_DrawerSegItem> items,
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
            !_isRecordingVideo;
    final isTopWm = settings.showWatermark &&
        (settings.watermarkPosition == WatermarkPosition.topLeft ||
            settings.watermarkPosition == WatermarkPosition.topRight);
    final (wmIsLeft, wmIsTop) =
        _watermarkCorner(settings.watermarkPosition, quarterTurns);
    final safeTopInVf = math.max(10.0, geo.vfInsetTop - 4.0);
    final safeSideLeft = math.max(10.0, geo.vfInsetLeft - 4.0);
    final safeSideRight = math.max(10.0, geo.vfInsetRight - 4.0);

    return ColoredBox(
      color: Colors.black,
      child: ClipRect(
        child: LayoutBuilder(
          builder: (context, stageConstraints) {
            final vfSize = Size(
              math.max(1.0, stageConstraints.maxWidth),
              math.max(1.0, stageConstraints.maxHeight),
            );
            _lastViewfinderSize = vfSize;
            _lastViewfinderLandscape = geo.isLandscape;
            // Compass & Watermark stay strictly fixed in their exact configured
            // positions — NEVER displaced by filter bar, zoom dial, or banners.
            final double? compassTopY =
                settings.showCompassHud ? safeTopInVf : null;
            final bool compassOnLeft =
                settings.showWatermark && wmIsTop && !wmIsLeft;

            double nextTopY = safeTopInVf;
            final double? compareTopY = showCompareControls ? nextTopY : null;
            if (showCompareControls) nextTopY += 42.0;
            final double? scanBatchTopY =
                (_cameraMode == CameraMode.scan && _pendingScanPages.isNotEmpty)
                    ? nextTopY
                    : null;
            if (scanBatchTopY != null) nextTopY += 36.0;
            final double? scanDetectedTopY = (_cameraMode == CameraMode.scan &&
                    _liveScanQuad != null &&
                    _liveScanQuad!.autoDetected)
                ? nextTopY
                : null;
            if (scanDetectedTopY != null) nextTopY += 32.0;
            final double? scanEnhanceTopY = (_cameraMode == CameraMode.scan &&
                    !_showScanSavedToast &&
                    !_isRecordingVideo)
                ? nextTopY
                : null;
            if (scanEnhanceTopY != null) nextTopY += 32.0;
            final double? videoRecTopY = _isRecordingVideo ? nextTopY : null;
            if (_isRecordingVideo) nextTopY += 36.0;
            final double? intervalTopY =
                (_isIntervalRunning && !_isRecordingVideo) ? nextTopY : null;
            if (intervalTopY != null) nextTopY += 36.0;
            final double? processingTopY =
                (_isProcessingVideo && !_isRecordingVideo) ? nextTopY : null;
            if (processingTopY != null) nextTopY += 36.0;
            final double? aeAfTopY =
                (_isAeAfLocked && !_isRecordingVideo) ? nextTopY : null;
            if (aeAfTopY != null) nextTopY += 36.0;
            final double toastTopY =
                (compassTopY != null && nextTopY < safeTopInVf + 34.0)
                    ? safeTopInVf + 34.0
                    : nextTopY;

            return Stack(
              fit: StackFit.expand,
              children: [
                _buildLiveCameraFeed(colors, vfSize, geo.isLandscape),
                if (_selfieFillLight && _isFrontCameraActive)
                  _buildSelfieFillLightOverlay(),
                if (_ghostEnabled || _cameraMode == CameraMode.compare)
                  _buildGhostOverlayImage(colors, vfSize, geo),
                if (_cameraMode == CameraMode.scan)
                  _buildScanFramingGuide(geo),
                if (settings.gridType == GridOverlayType.thirds)
                  const IgnorePointer(
                    child: CustomPaint(painter: RuleOfThirdsGridPainter()),
                  )
                else if (settings.gridType == GridOverlayType.crosshair)
                  const IgnorePointer(
                    child: CustomPaint(painter: CrosshairGridPainter()),
                  ),
                if (settings.showLevel) _buildHorizonSpiritLevel(colors, geo),
                if (settings.showWatermark && geo.bottomOverT < 0.99)
                  _buildScrim(
                    isTop: false,
                    height: math.min(150.0, vfSize.height * 0.5),
                    opacity: 1.0 - geo.bottomOverT,
                  ),
                if (isTopWm && geo.topOverT < 0.99)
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
                    (_ghostPhotoPath ?? _latestPhotoOnlyPath) != null &&
                    (!kIsWeb ||
                        StorageService.instance.peekWebPhotoBytes(
                                _ghostPhotoPath ?? _latestPhotoOnlyPath!) !=
                            null))
                  _buildSplitCurtainHandle(colors, vfSize, geo),
                if (settings.showWatermark)
                  _buildLiveWatermarkOverlay(
                    settings,
                    vfSize,
                    quarterTurns,
                    geo,
                  ),
                if (_showFocusEvOverlay && _focusPoint != null)
                  _buildFocusAndEvOverlay(colors, vfSize, geo),
                if (aeAfTopY != null)
                  Positioned(
                    top: aeAfTopY,
                    left: safeSideLeft,
                    right: safeSideRight,
                    child: Center(
                      child: GestureDetector(
                        onTap: _unlockAeAf,
                        child: _hudPill(
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.lock_rounded,
                                size: 13,
                                color: Colors.amberAccent,
                              ),
                              SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  'Khóa nét/sáng (AE/AF)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.amberAccent,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (compareTopY != null)
                  Positioned(
                    top: compareTopY,
                    left: (compassTopY != null && compassOnLeft)
                        ? safeSideLeft + 92.0
                        : safeSideLeft,
                    right: (compassTopY != null && !compassOnLeft)
                        ? safeSideRight + 92.0
                        : safeSideRight,
                    child: _buildCompareControlBar(
                      colors,
                      math.max(
                        120.0,
                        vfSize.width -
                            safeSideLeft -
                            safeSideRight -
                            (compassTopY != null ? 92.0 : 0.0),
                      ),
                    ),
                  ),
                if (scanBatchTopY != null)
                  Positioned(
                    top: scanBatchTopY,
                    left: safeSideLeft,
                    right: safeSideRight,
                    child: Center(child: _buildScanBatchPill(colors)),
                  ),
                if (scanDetectedTopY != null)
                  Positioned(
                    top: scanDetectedTopY,
                    left: safeSideLeft,
                    right: safeSideRight,
                    child: IgnorePointer(
                      child: Center(
                        child: FadeTransition(
                          opacity: _scanDetectFadeAnim,
                          child: _hudPill(
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.document_scanner_rounded,
                                  size: 13,
                                  color: Colors.white,
                                ),
                                SizedBox(width: 6),
                                Text(
                                  'Đã nhận diện tài liệu',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (scanEnhanceTopY != null)
                  Positioned(
                    top: scanEnhanceTopY,
                    left: safeSideLeft,
                    right: safeSideRight,
                    child: Center(child: _buildScanEnhanceToggleChip(colors)),
                  ),
                if (videoRecTopY != null)
                  Positioned(
                    top: videoRecTopY,
                    left: safeSideLeft,
                    right: safeSideRight,
                    child: Center(child: _buildVideoRecordingPill()),
                  ),
                if (intervalTopY != null)
                  Positioned(
                    top: intervalTopY,
                    left: safeSideLeft,
                    right: safeSideRight,
                    child: Center(
                      child: _buildIntervalometerPill(colors, settings),
                    ),
                  ),
                if (processingTopY != null)
                  Positioned(
                    top: processingTopY,
                    left: safeSideLeft + 6,
                    right: safeSideRight + 6,
                    child: Center(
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
                            const Flexible(
                              child: Text(
                                'Đang xử lý video...',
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
                if (compassTopY != null)
                  Positioned(
                    top: compassTopY,
                    left: (settings.showWatermark && wmIsTop && !wmIsLeft)
                        ? safeSideLeft
                        : null,
                    right: (settings.showWatermark && wmIsTop && !wmIsLeft)
                        ? null
                        : safeSideRight,
                    child: _buildCompassHudPill(
                      colors,
                      alignLeft: settings.showWatermark && wmIsTop && !wmIsLeft,
                      maxExpandedHeight: math.max(
                        96.0,
                        vfSize.height - compassTopY - 24.0,
                      ),
                    ),
                  ),
                if (_showScanSavedToast)
                  Positioned(
                    top: toastTopY,
                    left: safeSideLeft + 6,
                    right: safeSideRight + 6,
                    child: Center(child: _buildScanSavedToastPill(colors)),
                  ),
                if (_microToastMessage != null)
                  Positioned(
                    top: toastTopY,
                    left: safeSideLeft + 10,
                    right: safeSideRight + 10,
                    child: IgnorePointer(
                      child: Center(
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
                  ),
                if (_canZoom)
                  Positioned(
                    top: toastTopY +
                        ((_microToastMessage != null || _showScanSavedToast)
                            ? 38.0
                            : 0.0),
                    left: safeSideLeft + 10,
                    right: safeSideRight + 10,
                    child: IgnorePointer(
                      child: Center(
                        child: AnimatedOpacity(
                          opacity: (!_isZoomDialExpanded &&
                                  (_isPinchZooming ||
                                      _isDraggingZoomDial ||
                                      _zoomGlideAnim.isAnimating))
                              ? 1.0
                              : 0.0,
                          duration: const Duration(milliseconds: 150),
                          curve: Curves.easeOutCubic,
                          child: _hudPill(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${_currentZoomLevel.toStringAsFixed(1)}×',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${(_baseFocalMm * _currentZoomLevel).round()}mm',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.72),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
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
        builder: (_) => _QuickSurveyNoteSheet(
          onSaved: () {
            if (mounted) {
              _showMicroToast('Đã cập nhật ghi chú thực địa');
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
                          'Mốc vị trí tham chiếu',
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(sheetCtx).pop(),
                        tooltip: 'Đóng',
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
                        _showMicroToast('Đã tắt mốc tham chiếu');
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
                              'Không chọn mốc (chỉ GPS tự động)',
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
                        'Chưa có địa điểm đã lưu. Bạn có thể ghim địa điểm trong Studio.',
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
                          'Quản lý trong Studio →',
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
          _showMicroToast('Mốc tham chiếu: ${place.name}');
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
    final inset = EdgeInsets.fromLTRB(
      geo.vfInsetLeft + 18.0,
      geo.vfInsetTop + 22.0,
      geo.vfInsetRight + 18.0,
      geo.vfInsetBottom + 22.0,
    );
    return Positioned.fill(
      key: const ValueKey('scan_framing_guide'),
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: Listenable.merge([_scanQuadAnim, _scanDetectFadeAnim]),
          builder: (_, _) {
            final detectAlpha =
                Curves.easeOutCubic.transform(_scanDetectFadeAnim.value);
            final animQuad = _currentAnimatedScanQuad();
            return CustomPaint(
              painter: ScanGuidePainter(
                bracketInset: inset,
                detectedQuad: (animQuad != null && detectAlpha > 0.01)
                    ? animQuad
                    : null,
                detectAlpha: detectAlpha,
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildScanBatchPill(FulookColors colors) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_lastScanRawBytes != null || _lastScanProcessedBytes != null) {
          unawaited(_openLastScanInReview());
        }
      },
      child: _hudPill(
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
              'Đang quét: ${_pendingScanPages.length} trang',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              key: const ValueKey('scan_batch_clear_btn'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _pendingScanPages.clear());
                _showMicroToast('Đã xóa trang quét tạm');
              },
              child: const Icon(
                Icons.close_rounded,
                size: 15,
                color: Colors.white70,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScanEnhanceToggleChip(FulookColors colors) {
    final isBw = _scanEnhanceMode == ScanEnhanceMode.bwDocument;
    return GestureDetector(
      key: const ValueKey('scan_enhance_toggle'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() {
          _scanEnhanceMode = isBw
              ? ScanEnhanceMode.colorEnhanced
              : ScanEnhanceMode.bwDocument;
        });
      },
      child: _hudPill(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isBw ? Icons.contrast_rounded : Icons.auto_fix_high_rounded,
              size: 13,
              color: isBw ? Colors.white : colors.sky,
            ),
            const SizedBox(width: 5),
            Text(
              isBw ? 'Đen trắng' : 'Rõ nét',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScanSavedToastPill(FulookColors colors) {
    return Padding(
      key: const ValueKey('scan_saved_toast'),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: _hudPill(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.check_circle_rounded,
              size: 14,
              color: colors.sky,
            ),
            const SizedBox(width: 6),
            const Flexible(
              child: Text(
                'Đã lưu ảnh scan',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              key: const ValueKey('scan_edit_pdf_btn'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                unawaited(_openLastScanInReview());
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: colors.sky.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: colors.sky.withValues(alpha: 0.72),
                    width: 1,
                  ),
                ),
                child: const Text(
                  'Chỉnh / PDF',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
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
      child: _LiveCompassHud(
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
            next ? 'Nền la bàn: Có nền' : 'Nền la bàn: Không nền',
          );
        },
      ),
    );
  }

  Widget _buildIntervalometerPill(FulookColors colors, SettingsModel settings) =>
      GestureDetector(
        onTap: _stopIntervalometer,
        child: _hudPill(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: colors.sky,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  'Tự động ${settings.intervalSeconds}s • $_intervalShotCount ảnh • Dừng',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      );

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
          child: Transform.scale(
            scale: _digitalPreviewScale,
            child: const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.photo_camera_outlined,
                    color: Color(0xFF64748B),
                    size: 34,
                  ),
                  SizedBox(height: 6),
                  Text(
                    'Xem trước (Demo)',
                    style: TextStyle(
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
    if (!_isCameraInitialized || _controller == null) {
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
    Widget preview = RepaintBoundary(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: dim.width,
          height: dim.height,
          child: CameraPreview(_controller!),
        ),
      ),
    );
    if ((_digitalPreviewScale - 1.0).abs() > 0.005) {
      preview = ClipRect(
        child: Transform.scale(
          scale: _digitalPreviewScale,
          child: preview,
        ),
      );
    }
    final filterMatrix =
        SettingsController.instance.settings.colorFilter.colorMatrix;
    if (filterMatrix != null) {
      preview = ColorFiltered(
        colorFilter: ColorFilter.matrix(filterMatrix),
        child: preview,
      );
    }
    return AnimatedBuilder(
      animation: _modeSwitchAnim,
      builder: (_, child) {
        final m = Curves.easeOutCubic.transform(_modeSwitchAnim.value);
        return Opacity(opacity: 0.84 + 0.16 * m, child: child);
      },
      child: preview,
    );
  }

  Widget _buildGhostOverlayImage(
    FulookColors colors,
    Size vfSize,
    _CameraGeometry geo,
  ) {
    final path = _ghostPhotoPath ?? _latestPhotoOnlyPath;
    final webGhostBytes = (kIsWeb && path != null && path.isNotEmpty)
        ? StorageService.instance.peekWebPhotoBytes(path)
        : null;
    if (path != null &&
        path.isNotEmpty &&
        (!kIsWeb || webGhostBytes != null)) {
      final refImage = kIsWeb
          ? Image.memory(
              webGhostBytes!,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => IgnorePointer(
                child: _buildGhostEmptyNotice(colors, geo),
              ),
            )
          : Image.file(
              File(path),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => IgnorePointer(
                child: _buildGhostEmptyNotice(colors, geo),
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
    return _buildGhostEmptyPlaceholder(colors, geo);
  }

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

  Widget _buildGhostEmptyNotice(FulookColors colors, _CameraGeometry geo) =>
      Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.only(
            top: math.max(10.0, geo.vfInsetTop - 4.0) + 46,
            left: math.max(16.0, geo.vfInsetLeft),
            right: math.max(16.0, geo.vfInsetRight),
          ),
          child: _hudPill(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.layers_outlined, size: 14, color: colors.sky),
                const SizedBox(width: 6),
                const Flexible(
                  child: Text(
                    'Chụp 1 ảnh hoặc chọn từ Thư viện để đối chiếu',
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white, fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _buildGhostEmptyPlaceholder(FulookColors colors, _CameraGeometry geo) =>
      Positioned.fill(
        child: IgnorePointer(
          child: _buildGhostEmptyNotice(colors, geo),
        ),
      );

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
                label: 'Mờ',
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
                label: compact ? 'Đôi' : 'Chia đôi',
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
  ) {
    return Positioned(
      top: geo.vfInsetTop,
      bottom: geo.vfInsetBottom,
      left: geo.vfInsetLeft,
      right: geo.vfInsetRight,
      child: IgnorePointer(
        child: Center(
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
    final margin = (shortEdge * FulookWatermarkFormatter.marginFraction)
        .clamp(8.0, math.max(8.0, shortEdge * 0.25));
    final overlapTop = math.max(0.0, geo.vfInsetTop - _CameraGeometry.wmMargin);
    final overlapBottom =
        math.max(0.0, geo.vfInsetBottom - _CameraGeometry.wmMargin);
    final overlapLeft =
        math.max(0.0, geo.vfInsetLeft - _CameraGeometry.wmMargin);
    final overlapRight =
        math.max(0.0, geo.vfInsetRight - _CameraGeometry.wmMargin);

    final insetTop = overlapTop + margin;
    final insetBottom = overlapBottom + margin;
    final insetLeft = overlapLeft + margin;
    final insetRight = overlapRight + margin;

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
    final maxWidth = math.min(
      availSpan,
      shortEdge * FulookWatermarkFormatter.maxWidthFraction,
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
                      builder: (context, now, _) =>
                          ValueListenableBuilder<double?>(
                        valueListenable: _compassHeadingNotifier,
                        builder: (context, heading, _) => FulookWatermarkWidget(
                          settings: settings,
                          timestamp: now,
                          position: _currentPosition,
                          address: _currentAddress ??
                              LocationService.instance.currentAddress,
                          compassHeading: heading ??
                              LocationService.instance
                                  .effectiveHeading(_currentPosition),
                          gnss: _currentGnss,
                          env: _currentEnv.hasData
                              ? _currentEnv
                              : LocationService.instance.currentEnvironment,
                          shortHash: settings.showHash
                              ? _computePreviewShortHash(
                                  settings, _currentPosition, now)
                              : null,
                          photoNumber: settings.photoCounter,
                          previewScale: previewScale,
                          rightAligned: pos == WatermarkPosition.bottomRight ||
                              pos == WatermarkPosition.topRight,
                          maxWidth: maxWidth,
                        ),
                      ),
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
    final reticleColor = _isAeAfLocked
        ? const Color(0xFFFBBF24)
        : Colors.white;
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
                      isLocked: _isAeAfLocked,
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
                  _isVideoPaused ? '$mins:$secs • TẠM DỪNG' : '$mins:$secs',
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
                          child: const Text(
                            'Chạm để hủy',
                            style: TextStyle(color: Colors.white70, fontSize: 12),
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

  // ===========================================================================
  // Band C: Bottom Control Deck & Responsive Landscape Rails
  // ===========================================================================

  Widget _buildBottomControlDeck({
    required FulookColors colors,
    required _CameraGeometry geo,
    required double iconTurns,
  }) {
    final overlayT = geo.anyOverT.clamp(0.0, 1.0);
    final thumbSide = (geo.shutterSize * 0.68).clamp(42.0, 48.0);
    return Stack(
      children: [
        if (overlayT > 0.01)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: geo.bottomDeckTotalH + 26.0,
            child: IgnorePointer(
              child: Opacity(
                opacity: overlayT,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.24),
                        Colors.black.withValues(alpha: 0.10),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.68, 1.0],
                    ),
                  ),
                ),
              ),
            ),
          ),
        Container(
          color: Color.lerp(colors.bgChrome, Colors.transparent, overlayT),
          padding: EdgeInsets.only(bottom: geo.safeBottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildZoomDialRow(
                colors,
                iconTurns,
                height: geo.zoomRowH,
                overlayT: overlayT,
                quickButtonRightPad: geo.screenW < 340 ? 20.0 : 32.0,
                geo: geo,
              ),
              SizedBox(
                height: geo.shutterRowH,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: geo.screenW < 340 ? 20.0 : 32.0,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _isRecordingVideo
                          ? _buildPauseResumeVideoButton(
                              colors,
                              iconTurns,
                              size: thumbSide,
                              overlayT: overlayT,
                            )
                          : _buildThumbnailButton(
                              colors,
                              iconTurns,
                              size: thumbSide,
                              overlayT: overlayT,
                            ),
                      _buildShutterButton(
                        colors,
                        size: geo.shutterSize,
                        overlayT: overlayT,
                      ),
                      _isRecordingVideo
                          ? _buildVideoTorchRowButton(
                              colors,
                              iconTurns,
                              size: thumbSide,
                              overlayT: overlayT,
                            )
                          : _buildFlipCameraButton(
                              colors,
                              iconTurns,
                              size: thumbSide,
                              overlayT: overlayT,
                            ),
                    ],
                  ),
                ),
              ),
              _buildModeSwitcherRow(
                colors,
                height: geo.modeRowH,
                overlayT: overlayT,
              ),
              SizedBox(height: geo.bottomPad),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildZoomDialRow(
    FulookColors colors,
    double iconTurns, {
    required double height,
    double overlayT = 0.0,
    double? quickButtonRightPad,
    _CameraGeometry? geo,
  }) {
    final hideCompact =
        _isZoomDialExpanded && _canZoom && !_isQuickToolsOpen;
    final t = overlayT.clamp(0.0, 1.0);
    final btnColor = Color.lerp(
      colors.isDark ? Colors.white : colors.ink,
      Colors.white,
      t,
    )!;
    final showQuickBtn = quickButtonRightPad != null && !_isRecordingVideo;
    final Widget? quickMenuStrip = (showQuickBtn && geo != null)
        ? RepaintBoundary(
            child: _buildInlineQuickActionsStrip(
              colors,
              SettingsController.instance.settings,
              geo,
              overlayT: overlayT,
            ),
          )
        : null;
    final Widget compactZoomControl = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: _handleZoomDialDragStart,
      onHorizontalDragUpdate: _handleZoomDialDragUpdate,
      onHorizontalDragEnd: _handleZoomDialDragEnd,
      onHorizontalDragCancel: _handleZoomDialDragCancel,
      child: _buildCompactZoomStops(
        colors,
        iconTurns,
        overlayT: overlayT,
      ),
    );

    return SizedBox(
      height: height,
      width: double.infinity,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(anim),
            child: child,
          ),
        ),
        child: hideCompact
            ? _buildExpandedArcZoomDial(
                colors,
                geo: geo,
                height: height,
                overlayT: overlayT,
              )
            : AnimatedBuilder(
                key: const ValueKey('compact_zoom_stops'),
                animation: _bottomQuickMenuCurve,
                builder: (context, child) {
                  final openT = showQuickBtn
                      ? _bottomQuickMenuCurve.value.clamp(0.0, 1.0)
                      : 0.0;
                  final zoomOpacity = (1.0 - openT * 1.35).clamp(0.0, 1.0);
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      if (zoomOpacity > 0.01)
                        IgnorePointer(
                          ignoring: _isBottomQuickMenuOpen,
                          child: Opacity(
                            opacity: zoomOpacity,
                            child: Transform.translate(
                              offset: Offset(-18.0 * openT, 0),
                              child: child,
                            ),
                          ),
                        ),
                      if (openT > 0.005 &&
                          quickMenuStrip != null &&
                          quickButtonRightPad != null &&
                          geo != null)
                        Positioned(
                          left: quickButtonRightPad,
                          right: quickButtonRightPad + 40.0,
                          top: 0,
                          bottom: 0,
                          child: IgnorePointer(
                            ignoring: !_isBottomQuickMenuOpen,
                            child: ClipRect(
                              child: Opacity(
                                opacity: openT,
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  widthFactor: openT,
                                  child: SizedBox(
                                    width: math.max(
                                      180.0,
                                      geo.screenW -
                                          quickButtonRightPad -
                                          (quickButtonRightPad + 40.0),
                                    ),
                                    height: height,
                                    child: quickMenuStrip,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (showQuickBtn)
                        Positioned(
                          right: quickButtonRightPad,
                          top: 0,
                          bottom: 0,
                          child: Center(
                            child: _TactilePressScale(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _toggleBottomQuickMenu,
                                child: Semantics(
                                  button: true,
                                  toggled: _isBottomQuickMenuOpen,
                                  label: 'Chức năng nhanh',
                                  child: SizedBox(
                                    key: const ValueKey('zoom_row_quick_btn'),
                                    width: 34,
                                    height: 32,
                                    child: AnimatedRotation(
                                      turns:
                                          _isBottomQuickMenuOpen ? 0.5 : 0.0,
                                      duration: const Duration(
                                        milliseconds: 240,
                                      ),
                                      curve: Curves.easeOutCubic,
                                      child: Icon(
                                        Icons.chevron_left_rounded,
                                        size: 22,
                                        color: _isBottomQuickMenuOpen
                                            ? btnColor
                                            : btnColor.withValues(alpha: 0.85),
                                        shadows: t > 0.3
                                            ? const [
                                                Shadow(
                                                  color: Color(0x88000000),
                                                  blurRadius: 6,
                                                  offset: Offset(0, 1),
                                                ),
                                              ]
                                            : null,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
                child: compactZoomControl,
              ),
      ),
    );
  }

  Widget _buildInlineQuickActionsStrip(
    FulookColors colors,
    SettingsModel settings,
    _CameraGeometry geo, {
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final activeInk = Color.lerp(
      colors.isDark ? Colors.white : colors.ink,
      Colors.white,
      t,
    )!;
    final inactiveInk = Color.lerp(
      colors.ink2.withValues(alpha: 0.68),
      Colors.white.withValues(alpha: 0.56),
      t,
    )!;
    final List<Shadow>? iconShadows = t > 0.3
        ? const [
            Shadow(
              color: Color(0x88000000),
              blurRadius: 6,
              offset: Offset(0, 1),
            ),
          ]
        : null;

    Widget quickItem({
      required IconData icon,
      required String tooltip,
      required bool active,
      required VoidCallback onTap,
    }) {
      return _TactilePressScale(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Semantics(
            button: true,
            toggled: active,
            label: tooltip,
            child: SizedBox(
              width: 36,
              height: 32,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Icon(
                    icon,
                    size: 19,
                    color: active ? activeInk : inactiveInk,
                    shadows: iconShadows,
                  ),
                  if (active)
                    Positioned(
                      bottom: 1.5,
                      child: Container(
                        width: 3.5,
                        height: 3.5,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: activeInk,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final nextGrid = switch (settings.gridType) {
      GridOverlayType.none => GridOverlayType.thirds,
      GridOverlayType.thirds => GridOverlayType.crosshair,
      GridOverlayType.crosshair => GridOverlayType.none,
    };
    final nextTimer = switch (settings.timerSeconds) {
      0 => 3,
      3 => 5,
      5 => 10,
      _ => 0,
    };

    return SizedBox.expand(
      key: const ValueKey('bottom_quick_menu_panel'),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
            quickItem(
              icon: _isAeAfLocked ? Icons.lock_rounded : Icons.lock_open_rounded,
              tooltip: 'Khóa nét & sáng',
              active: _isAeAfLocked,
              onTap: () => _toggleQuickAeAfLock(
                geo.vfRect.size,
                geo.isLandscape,
                closeQuickTools: false,
              ),
            ),
            quickItem(
              icon: settings.gridType == GridOverlayType.crosshair
                  ? Icons.center_focus_weak_rounded
                  : (settings.gridType == GridOverlayType.thirds
                      ? Icons.grid_3x3_rounded
                      : Icons.grid_off_rounded),
              tooltip: 'Lưới căn khung',
              active: settings.gridType != GridOverlayType.none,
              onTap: () => _setGridType(nextGrid),
            ),
            quickItem(
              icon: settings.timerSeconds > 0
                  ? Icons.timer_rounded
                  : Icons.timer_off_outlined,
              tooltip: 'Hẹn giờ chụp',
              active: settings.timerSeconds > 0,
              onTap: () => _setTimerSeconds(nextTimer),
            ),
            quickItem(
              icon: settings.showWatermark
                  ? Icons.location_on_rounded
                  : Icons.location_off_outlined,
              tooltip: 'Tem GPS',
              active: settings.showWatermark,
              onTap: _toggleWatermark,
            ),
          ],
        ),
      );
  }

  Widget _buildCompactZoomStops(
    FulookColors colors,
    double iconTurns, {
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final stops = _getQuickZoomStops();
    final activeIdx = _nearestQuickStopIndex(stops);
    const double itemW = 40.0;
    const double rowH = 32.0;
    final activeColor = Color.lerp(
      colors.isDark ? Colors.white : colors.ink,
      Colors.white,
      t,
    )!;
    final inactiveColor = Color.lerp(
      colors.ink2.withValues(alpha: 0.72),
      Colors.white.withValues(alpha: 0.62),
      t,
    )!;
    final List<Shadow>? labelShadows = t > 0.3
        ? const [
            Shadow(
              color: Color(0x88000000),
              blurRadius: 6,
              offset: Offset(0, 1),
            ),
          ]
        : null;

    return Center(
      key: const ValueKey('compact_zoom'),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: stops.length * itemW,
          height: rowH,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(stops.length, (i) {
              final stop = stops[i];
              final active = i == activeIdx;
              final isExactStop = (_currentZoomLevel - stop).abs() <= 0.08;
              final z = active && !isExactStop ? _currentZoomLevel : stop;
              final label =
                  '${(z - z.roundToDouble()).abs() < 0.05 ? z.round() : z.toStringAsFixed(1)}${active ? '×' : ''}';
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (!_canZoom) return;
                  if (active && isExactStop) {
                    HapticFeedback.selectionClick();
                    setState(() => _isZoomDialExpanded = true);
                    _scheduleZoomDialCollapse();
                  } else {
                    _animateZoomTo(stop, expandDial: false, emitTick: true);
                  }
                },
                onLongPress: _canZoom
                    ? () {
                        HapticFeedback.selectionClick();
                        setState(() => _isZoomDialExpanded = true);
                        _scheduleZoomDialCollapse();
                      }
                    : null,
                child: SizedBox(
                  width: itemW,
                  height: rowH,
                  child: Center(
                    child: AnimatedRotation(
                      turns: iconTurns,
                      duration: _snapDur,
                      curve: _snapCurve,
                      child: SizedBox(
                        width: itemW - 2.0,
                        height: 30,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Text(
                              label,
                              maxLines: 1,
                              softWrap: false,
                              style: TextStyle(
                                color: active ? activeColor : inactiveColor,
                                fontSize: active ? 13.0 : 12.0,
                                fontWeight:
                                    active ? FontWeight.w700 : FontWeight.w600,
                                letterSpacing: -0.2,
                                shadows: labelShadows,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                            if (active)
                              Positioned(
                                bottom: 2,
                                child: Container(
                                  width: 3.5,
                                  height: 3.5,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: activeColor,
                                    boxShadow: t > 0.3
                                        ? const [
                                            BoxShadow(
                                              color: Color(0x88000000),
                                              blurRadius: 6,
                                              offset: Offset(0, 1),
                                            ),
                                          ]
                                        : null,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedArcZoomDial(
    FulookColors colors, {
    _CameraGeometry? geo,
    required double height,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final availW = geo != null
        ? (geo.isLandscape
            ? math.max(200.0, geo.rightChromeStart - geo.leftChromeEnd - 16.0)
            : math.max(220.0, geo.screenW - 24.0))
        : 300.0;
    final dialW = math.min(332.0, availW);
    final wheelInk = (t > 0.35 || colors.isDark) ? Colors.white : colors.ink;
    final wheelShadows = t > 0.35 ? _compareHudShadows : null;
    final stops = _getQuickZoomStops();
    final wheelH = math.max(24.0, height - 13.0);

    return Center(
      key: const ValueKey('expanded_vernier'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: _handleZoomDialDragStart,
        onHorizontalDragUpdate: _handleZoomDialDragUpdate,
        onHorizontalDragEnd: _handleZoomDialDragEnd,
        onHorizontalDragCancel: _handleZoomDialDragCancel,
        child: SizedBox(
          width: dialW,
          height: height,
          child: Column(
            mainAxisSize: MainAxisSize.max,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  _zoomCollapseTimer?.cancel();
                  _zoomFlingAnim.stop();
                  setState(() => _isZoomDialExpanded = false);
                },
                child: SizedBox(
                  height: 13.0,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        '${_currentZoomLevel.toStringAsFixed(1)}×',
                        style: TextStyle(
                          color: wheelInk,
                          fontSize: 11.0,
                          height: 1.0,
                          fontWeight: FontWeight.w800,
                          shadows: wheelShadows,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        ' · ${(_baseFocalMm * _currentZoomLevel).round()}mm',
                        style: TextStyle(
                          color: wheelInk.withValues(alpha: 0.70),
                          fontSize: 10.0,
                          height: 1.0,
                          fontWeight: FontWeight.w600,
                          shadows: wheelShadows,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: dialW,
                height: wheelH,
                child: ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Colors.transparent,
                      Colors.white,
                      Colors.white,
                      Colors.transparent,
                    ],
                    stops: [0.0, 0.12, 0.88, 1.0],
                  ).createShader(bounds),
                  blendMode: BlendMode.dstIn,
                  child: CustomPaint(
                    painter: ArcZoomWheelPainter(
                      currentZoom: _currentZoomLevel,
                      minZoom: _dialMinZoom,
                      maxZoom: _dialMaxZoom,
                      bandThickness: math.max(20.0, wheelH - 4.0),
                      anchorStops: stops,
                      domeColor: Colors.transparent,
                      rimColor: Colors.transparent,
                      majorTickColor: wheelInk.withValues(alpha: 0.94),
                      minorTickColor: wheelInk.withValues(alpha: 0.45),
                      needleColor: wheelInk,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModeSwitcherRow(
    FulookColors colors, {
    required double height,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final activeInk = Color.lerp(
      colors.isDark ? Colors.white : colors.ink,
      Colors.white,
      t,
    )!;
    final inactiveInk = Color.lerp(
      colors.ink2.withValues(alpha: 0.72),
      Colors.white.withValues(alpha: 0.54),
      t,
    )!;
    final List<Shadow>? textShadows = t > 0.3
        ? const [
            Shadow(
              color: Color(0x88000000),
              blurRadius: 6,
              offset: Offset(0, 1),
            ),
          ]
        : null;

    Widget buildModeTab(CameraMode mode, String label, double width, double fontSize) {
      final selected = _cameraMode == mode;
      return SizedBox(
        width: width,
        child: GestureDetector(
          key: ValueKey('mode_tab_${mode.name}'),
          behavior: HitTestBehavior.opaque,
          onTap: _isRecordingVideo ? null : () => _switchCameraMode(mode),
          child: _TactilePressScale(
            enabled: !_isRecordingVideo,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4.0, left: 3.0, right: 3.0),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      color: selected ? activeInk : inactiveInk,
                      fontSize: fontSize,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      letterSpacing: 0.55,
                      shadows: textShadows,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: height,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => _modeBarDragDx = 0.0,
        onHorizontalDragUpdate: (d) => _modeBarDragDx += d.delta.dx,
        onHorizontalDragEnd: (d) {
          if (_isRecordingVideo || _isCapturing || _isBurstRunning) return;
          final vx = d.velocity.pixelsPerSecond.dx;
          if (_modeBarDragDx.abs() >= 22.0) {
            unawaited(_stepCameraMode(_modeBarDragDx < 0 ? 1 : -1));
          } else if (vx.abs() >= 260.0) {
            unawaited(_stepCameraMode(vx < 0 ? 1 : -1));
          }
          _modeBarDragDx = 0.0;
        },
        onHorizontalDragCancel: () => _modeBarDragDx = 0.0,
        child: LayoutBuilder(
          builder: (_, c) {
            final rowW = c.maxWidth;
            final compact = rowW < 350.0;
            final double centerTabW = compact ? 54.0 : 62.0;
            final double pairW = centerTabW * 2.0;
            final double flankW = math.max(0.0, (rowW - pairW) / 2.0);
            final double wCompare = math.min(compact ? 94.0 : 106.0, flankW);
            final double wScan = math.min(compact ? 64.0 : 72.0, flankW);
            final double fontSize = compact ? 10.6 : 11.2;

            final double activeCenter = switch (_cameraMode) {
              CameraMode.compare => math.max(0.0, flankW - wCompare) + wCompare / 2.0,
              CameraMode.photo => flankW + centerTabW / 2.0,
              CameraMode.video => flankW + centerTabW * 1.5,
              CameraMode.scan => flankW + pairW + wScan / 2.0,
            };

            return AnimatedOpacity(
              opacity: _isRecordingVideo ? 0.45 : 1.0,
              duration: _snapDur,
              child: SizedBox(
                width: rowW,
                height: math.max(24.0, height - 2.0),
                child: Stack(
                  children: [
                    AnimatedPositioned(
                      duration: _snapDur,
                      curve: _snapCurve,
                      left: (activeCenter - 9.0).clamp(0.0, math.max(0.0, rowW - 18.0)),
                      bottom: 1.5,
                      width: 18.0,
                      height: 2.2,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: activeInk,
                          borderRadius: BorderRadius.circular(2.0),
                          boxShadow: textShadows != null
                              ? const [
                                  BoxShadow(
                                    color: Color(0x80000000),
                                    blurRadius: 4,
                                  ),
                                ]
                              : null,
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: buildModeTab(
                              CameraMode.compare,
                              'TRƯỚC-SAU',
                              wCompare,
                              fontSize,
                            ),
                          ),
                        ),
                        buildModeTab(CameraMode.photo, 'ẢNH', centerTabW, fontSize),
                        buildModeTab(CameraMode.video, 'VIDEO', centerTabW, fontSize),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: buildModeTab(
                              CameraMode.scan,
                              'SCAN',
                              wScan,
                              fontSize,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildVideoDeckCircleButton({
    required FulookColors colors,
    required double iconTurns,
    required String tooltip,
    required IconData icon,
    required bool active,
    required VoidCallback? onTap,
    bool enabled = true,
    double iconSize = 24,
    double size = 48.0,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final fg = Color.lerp(
      active ? colors.ink : colors.ink2,
      active ? Colors.white : Colors.white.withValues(alpha: 0.78),
      t,
    );

    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: enabled ? onTap : null,
        radius: 26,
        highlightShape: BoxShape.circle,
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: AnimatedOpacity(
              opacity: enabled ? 1.0 : 0.35,
              duration: _snapDur,
              child: AnimatedRotation(
                turns: iconTurns,
                duration: _snapDur,
                curve: _snapCurve,
                child: Icon(
                  icon,
                  size: iconSize,
                  color: fg,
                  shadows: t > 0.25
                      ? const [
                          Shadow(
                            color: Color(0x88000000),
                            blurRadius: 6,
                          ),
                        ]
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPauseResumeVideoButton(
    FulookColors colors,
    double iconTurns, {
    double size = 48.0,
    double overlayT = 0.0,
  }) =>
      _buildVideoDeckCircleButton(
        colors: colors,
        iconTurns: iconTurns,
        tooltip: _isVideoPaused ? 'Tiếp tục quay' : 'Tạm dừng quay',
        icon: _isVideoPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
        active: _isVideoPaused,
        onTap: _togglePauseVideoRecording,
        iconSize: 24,
        size: size,
        overlayT: overlayT,
      );

  Widget _buildVideoTorchRowButton(
    FulookColors colors,
    double iconTurns, {
    double size = 48.0,
    double overlayT = 0.0,
  }) =>
      _buildVideoDeckCircleButton(
        colors: colors,
        iconTurns: iconTurns,
        tooltip: 'Đèn trợ sáng',
        icon: _isVideoTorchOn
            ? Icons.flashlight_on_rounded
            : Icons.flashlight_off_rounded,
        active: _isVideoTorchOn,
        enabled: _hasFlash,
        onTap: _toggleVideoTorch,
        iconSize: 22,
        size: size,
        overlayT: overlayT,
      );

  Widget _buildThumbnailButton(
    FulookColors colors,
    double iconTurns, {
    double size = 48.0,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final isVideoThumb = _latestThumbnailPath != null &&
        StorageService.isVideo(_latestThumbnailPath!);
    final webThumbBytes = (_hasValidThumbnail &&
            _latestThumbnailPath != null &&
            kIsWeb &&
            !isVideoThumb)
        ? StorageService.instance.peekWebPhotoBytes(_latestThumbnailPath!)
        : null;
    final boxSide = size + 6.0;
    final placeholderIconColor = Color.lerp(colors.muted, Colors.white70, t);
    final Widget thumbCore = _hasValidThumbnail && _latestThumbnailPath != null
        ? (isVideoThumb
            ? ColoredBox(
                color: const Color(0xFF1B2633),
                child: Center(
                  child: Icon(
                    Icons.play_arrow_rounded,
                    color: colors.sky,
                    size: 24,
                  ),
                ),
              )
            : (kIsWeb
                ? (webThumbBytes != null
                    ? Image.memory(
                        webThumbBytes,
                        fit: BoxFit.cover,
                        cacheWidth: 144,
                        errorBuilder: (_, _, _) => Icon(
                          Icons.photo_outlined,
                          color: placeholderIconColor,
                          size: 22,
                        ),
                      )
                    : Icon(
                        Icons.photo_library_outlined,
                        color: placeholderIconColor,
                        size: 22,
                      ))
                : Image.file(
                    File(_latestThumbnailPath!),
                    fit: BoxFit.cover,
                    cacheWidth: 144,
                    errorBuilder: (_, _, _) => Icon(
                      Icons.photo_outlined,
                      color: placeholderIconColor,
                      size: 22,
                    ),
                  )))
        : (_hasValidThumbnail && _lastScanProcessedBytes != null)
            ? Image.memory(
                _lastScanProcessedBytes!,
                fit: BoxFit.cover,
                cacheWidth: 144,
                errorBuilder: (_, _, _) => Icon(
                  Icons.photo_outlined,
                  color: placeholderIconColor,
                  size: 22,
                ),
              )
            : Icon(
                Icons.photo_library_outlined,
                color: placeholderIconColor,
                size: 22,
              );
    final Widget heroThumbCore = (_hasValidThumbnail &&
            _latestThumbnailPath != null &&
            !isVideoThumb &&
            _latestThumbnailPath!.isNotEmpty)
        ? Hero(
            tag: FulookHeroTags.photoHeroTag(_latestThumbnailPath!),
            child: Material(
              type: MaterialType.transparency,
              child: thumbCore,
            ),
          )
        : thumbCore;

    return GestureDetector(
      key: _galleryThumbKey,
      onTap: _isRecordingVideo ? null : _openGallery,
      behavior: HitTestBehavior.opaque,
      child: AnimatedOpacity(
        opacity: _isRecordingVideo ? 0.35 : 1.0,
        duration: _snapDur,
        child: ScaleTransition(
          scale: _thumbPopScale,
          child: _TactilePressScale(
            enabled: !_isRecordingVideo,
            child: SizedBox(
              width: boxSide,
              height: boxSide,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  AnimatedRotation(
                    turns: iconTurns,
                    duration: _snapDur,
                    curve: _snapCurve,
                    child: Container(
                      width: size,
                      height: size,
                      decoration: _hasValidThumbnail &&
                              _latestThumbnailPath != null
                          ? BoxDecoration(
                              color: Colors.transparent,
                              borderRadius: BorderRadius.circular(13),
                            )
                          : null,
                      clipBehavior: _hasValidThumbnail &&
                              _latestThumbnailPath != null
                          ? Clip.antiAlias
                          : Clip.none,
                      child: heroThumbCore,
                    ),
                  ),
                  if (_sessionUnseenCaptures > 0)
                    Positioned(
                      key: const ValueKey('gallery_unseen_badge'),
                      top: -2,
                      right: -2,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 19),
                        height: 19,
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        decoration: BoxDecoration(
                          color: Color.lerp(colors.skyDeep, Colors.white, t),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Color.lerp(
                              colors.bgChrome,
                              const Color(0xCC0F172A),
                              t,
                            )!,
                            width: 1.5,
                          ),
                        ),
                        child: Center(
                          child: Text(
                            _sessionUnseenCaptures > 99
                                ? '99+'
                                : '$_sessionUnseenCaptures',
                            style: TextStyle(
                              color: (t > 0.5 || colors.isDark)
                                  ? const Color(0xFF0E141B)
                                  : Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              height: 1.0,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFlyingThumbnailsOverlay() {
    return Positioned.fill(
      child: IgnorePointer(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (final flight in _flyingThumbs)
              AnimatedBuilder(
                key: ValueKey('flying_thumb_${flight.id}'),
                animation: flight.controller,
                builder: (context, child) {
                  final rawT = flight.controller.value.clamp(0.0, 1.0);
                  final t = Curves.easeInOutCubic.transform(rawT);
                  final startC = flight.startRect.center;
                  final endC = flight.endRect.center;
                  final ctrlPt = Offset(
                    math.min(startC.dx, endC.dx) - 22.0,
                    (startC.dy + endC.dy) * 0.5 - 32.0,
                  );
                  final inv = 1.0 - t;
                  final center = Offset(
                    inv * inv * startC.dx +
                        2 * inv * t * ctrlPt.dx +
                        t * t * endC.dx,
                    inv * inv * startC.dy +
                        2 * inv * t * ctrlPt.dy +
                        t * t * endC.dy,
                  );
                  final w = ui.lerpDouble(
                      flight.startRect.width, flight.endRect.width, t)!;
                  final h = ui.lerpDouble(
                      flight.startRect.height, flight.endRect.height, t)!;
                  final radius = ui.lerpDouble(16.0, 13.0, t)!;
                  final opacity =
                      rawT <= 0.80 ? 1.0 : (1.0 - (rawT - 0.80) / 0.20);
                  return Positioned(
                    left: center.dx - w / 2.0,
                    top: center.dy - h / 2.0,
                    width: w,
                    height: h,
                    child: Opacity(
                      opacity: opacity.clamp(0.0, 1.0),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(radius),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.92),
                            width: 1.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.36),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(
                            math.max(2.0, radius - 1.0),
                          ),
                          child: child,
                        ),
                      ),
                    ),
                  );
                },
                child: flight.memoryBytes != null
                    ? Image.memory(
                        flight.memoryBytes!,
                        fit: BoxFit.cover,
                        cacheWidth: 180,
                      )
                    : (flight.imagePath != null && !flight.isDemo
                        ? Image.file(
                            File(flight.imagePath!),
                            fit: BoxFit.cover,
                            cacheWidth: 180,
                            errorBuilder: (_, _, _) => const ColoredBox(
                              color: Color(0xFF1E293B),
                              child: Icon(
                                Icons.photo_outlined,
                                color: Colors.white70,
                              ),
                            ),
                          )
                        : const ColoredBox(
                            color: Color(0xFF1E293B),
                            child: Center(
                              child: Icon(
                                Icons.photo_camera_outlined,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                          )),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildShutterButton(
    FulookColors colors, {
    double size = 72.0,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final isVideo = _cameraMode == CameraMode.video;
    final isStopSquare = _isRecordingVideo || _isIntervalRunning;
    final coreSize = isStopSquare
        ? (size * 0.34).roundToDouble()
        : (size - 13.0);
    return GestureDetector(
      key: const ValueKey('camera_shutter_btn'),
      onTap: _onShutterPressed,
      child: _TactilePressScale(
        child: Container(
          width: size,
          height: size,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Color.lerp(colors.ink, Colors.white, t)!,
              width: 2.5,
            ),
          ),
          child: Center(
            child: AnimatedContainer(
              duration: _drawerDur,
              curve: _snapCurve,
              width: coreSize,
              height: coreSize,
              decoration: BoxDecoration(
                color: isVideo
                    ? const Color(0xFFEF4444)
                    : (_isIntervalRunning
                        ? Color.lerp(colors.skyDeep, Colors.white, t)
                        : Color.lerp(
                            colors.shutterCore,
                            Colors.white.withValues(alpha: 0.94),
                            t,
                          )),
                borderRadius: BorderRadius.circular(
                  isStopSquare ? 6 : size / 2,
                ),
                border: (isVideo || _isIntervalRunning)
                    ? null
                    : Border.all(
                        color: Color.lerp(colors.shutterBorder, Colors.white, t)!,
                        width: 1.5,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFlipCameraButton(
    FulookColors colors,
    double iconTurns, {
    double size = 48.0,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    final canFlip =
        !_isRecordingVideo && (_isDemoMode || _cameras.length >= 2);
    return Tooltip(
      message: 'Đổi camera trước/sau',
      child: InkResponse(
        onTap: canFlip ? _switchCamera : null,
        radius: 26,
        highlightShape: BoxShape.circle,
        child: _TactilePressScale(
          enabled: canFlip,
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: AnimatedOpacity(
                opacity: canFlip ? 1.0 : 0.35,
                duration: _snapDur,
                child: AnimatedRotation(
                  turns: _flipIconTurns + iconTurns,
                  duration: const Duration(milliseconds: 120),
                  curve: _snapCurve,
                  child: Icon(
                    Icons.cameraswitch_outlined,
                    size: 26,
                    color: Color.lerp(colors.ink, Colors.white, t),
                    shadows: t > 0.25
                        ? const [
                            Shadow(
                              color: Color(0x88000000),
                              blurRadius: 6,
                            ),
                          ]
                        : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // Unified Landscape Rails & Permission Recovery
  // ===========================================================================

  Widget _buildLandscapeLeftRail(
    FulookColors colors,
    SettingsModel settings,
    _CameraGeometry geo,
  ) {
    final overlayT = geo.anyOverT.clamp(0.0, 1.0);
    final slotSize = math.min(42.0, geo.leftRailW - 4.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (overlayT > 0.01)
          IgnorePointer(
            child: Opacity(
              opacity: overlayT,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Colors.black.withValues(alpha: 0.38),
                      Colors.black.withValues(alpha: 0.14),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.65, 1.0],
                  ),
                ),
              ),
            ),
          ),
        Container(
          color: Color.lerp(colors.bgChrome, Colors.transparent, overlayT),
          padding: EdgeInsets.only(
            left: geo.safeLeft,
            top: geo.safeTop,
            bottom: geo.safeBottom,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: _buildTopActionSlots(
              colors,
              settings,
              0,
              overlayT: overlayT,
              slotSize: slotSize,
            ).map((w) => Flexible(child: w)).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildLandscapeBottomZoomBar(
    FulookColors colors,
    _CameraGeometry geo,
  ) {
    final overlayT = geo.anyOverT.clamp(0.0, 1.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (overlayT > 0.01)
          IgnorePointer(
            child: Opacity(
              opacity: overlayT,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.42),
                      Colors.black.withValues(alpha: 0.16),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.65, 1.0],
                  ),
                ),
              ),
            ),
          ),
        Container(
          color: Color.lerp(colors.bgChrome, Colors.transparent, overlayT),
          padding: EdgeInsets.only(bottom: geo.safeBottom),
          child: _buildZoomDialRow(
            colors,
            0,
            height: geo.zoomRowH,
            overlayT: overlayT,
          ),
        ),
      ],
    );
  }

  Widget _buildLandscapeRightRail(
    FulookColors colors,
    _CameraGeometry geo,
  ) {
    const compactModes = <(CameraMode, String)>[
      (CameraMode.compare, 'SO'),
      (CameraMode.photo, 'ẢNH'),
      (CameraMode.video, 'VID'),
      (CameraMode.scan, 'SCAN'),
    ];
    final overlayT = geo.anyOverT.clamp(0.0, 1.0);
    final thumbSide = (geo.shutterSize * 0.68).clamp(42.0, 48.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (overlayT > 0.01)
          IgnorePointer(
            child: Opacity(
              opacity: overlayT,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerRight,
                    end: Alignment.centerLeft,
                    colors: [
                      Colors.black.withValues(alpha: 0.46),
                      Colors.black.withValues(alpha: 0.20),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.65, 1.0],
                  ),
                ),
              ),
            ),
          ),
        Container(
          color: Color.lerp(colors.bgChrome, Colors.transparent, overlayT),
          padding: EdgeInsets.only(
            right: geo.safeRight,
            top: geo.safeTop,
            bottom: geo.safeBottom,
          ),
          child: LayoutBuilder(
            builder: (_, railC) => FittedBox(
              fit: BoxFit.scaleDown,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: math.max(1.0, railC.maxHeight),
                  minWidth: geo.rightRailW,
                  maxWidth: geo.rightRailW,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _isRecordingVideo
                          ? _buildPauseResumeVideoButton(
                              colors,
                              0,
                              size: thumbSide,
                              overlayT: overlayT,
                            )
                          : _buildThumbnailButton(
                              colors,
                              0,
                              size: thumbSide,
                              overlayT: overlayT,
                            ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildShutterButton(
                            colors,
                            size: geo.shutterSize,
                            overlayT: overlayT,
                          ),
                          const SizedBox(height: 8),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: compactModes.map((e) {
                                final active = _cameraMode == e.$1;
                                return GestureDetector(
                                  onTap: _isRecordingVideo
                                      ? null
                                      : () => _switchCameraMode(e.$1),
                                  child: Container(
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 2,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: active
                                          ? Color.lerp(
                                              colors.skyTint,
                                              Colors.white
                                                  .withValues(alpha: 0.20),
                                              overlayT,
                                            )
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      e.$2,
                                      style: TextStyle(
                                        color: active
                                            ? Color.lerp(
                                                colors.skyText,
                                                colors.sky,
                                                overlayT,
                                              )
                                            : Color.lerp(
                                                colors.muted,
                                                Colors.white70,
                                                overlayT,
                                              ),
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ],
                      ),
                      _isRecordingVideo
                          ? _buildVideoTorchRowButton(
                              colors,
                              0,
                              size: thumbSide,
                              overlayT: overlayT,
                            )
                          : _buildFlipCameraButton(
                              colors,
                              0,
                              size: thumbSide,
                              overlayT: overlayT,
                            ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPermissionRecoveryView(
    FulookColors colors,
    SettingsModel settings,
  ) =>
      Scaffold(
        backgroundColor: colors.bgChrome,
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: fulookSystemUiOverlay(settings.themeMode),
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        onPressed: _openStampStudio,
                        tooltip: 'Studio Chỉnh sửa Ghim',
                        icon: Icon(Icons.style_outlined, color: colors.ink2),
                      ),
                      IconButton(
                        onPressed: _openGallery,
                        tooltip: 'Thư viện',
                        icon: Icon(
                          Icons.photo_library_outlined,
                          color: colors.ink2,
                        ),
                      ),
                      IconButton(
                        onPressed: _openSettings,
                        tooltip: 'Cài đặt',
                        icon:
                            Icon(Icons.settings_outlined, color: colors.ink2),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(28, 12, 28, 32),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: colors.bgControl,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Icon(
                                Icons.camera_alt_outlined,
                                size: 34,
                                color: colors.skyDeep,
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              'Cấp quyền máy ảnh',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colors.ink,
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _cameraErrorMessage ??
                                  'Ứng dụng cần quyền máy ảnh để chụp ảnh và quay video.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colors.ink2,
                                fontSize: 14,
                                height: 1.45,
                              ),
                            ),
                            const SizedBox(height: 22),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton(
                                onPressed: () async {
                                  if (kIsWeb) {
                                    setState(() {
                                      _isDemoMode = false;
                                      _cameraErrorMessage = null;
                                    });
                                    await _initCameras();
                                    return;
                                  }
                                  if ((await Permission.camera.status)
                                      .isPermanentlyDenied) {
                                    await openAppSettings();
                                    return;
                                  }
                                  if (!mounted) return;
                                  setState(() => _cameraErrorMessage = null);
                                  final status =
                                      await Permission.camera.request();
                                  if (status.isGranted) {
                                    await _initCameras();
                                  } else if (status.isPermanentlyDenied) {
                                    await openAppSettings();
                                  } else if (mounted) {
                                    setState(() => _cameraErrorMessage =
                                        'Quyền máy ảnh chưa được cấp.');
                                  }
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: colors.skyDeep,
                                  foregroundColor: colors.onAccent,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  elevation: 0,
                                ),
                                child: Text(
                                  kIsWeb
                                      ? 'Thử lại máy ảnh'
                                      : 'Cấp quyền máy ảnh',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                              ),
                            ),
                            if (!kIsWeb) ...[
                              const SizedBox(height: 10),
                              SizedBox(
                                width: double.infinity,
                                child: TextButton(
                                  onPressed: openAppSettings,
                                  style: TextButton.styleFrom(
                                    backgroundColor: colors.bgControl,
                                    foregroundColor: colors.ink2,
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 14),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  child: const Text('Mở Cài đặt thiết bị'),
                                ),
                              ),
                            ] else ...[
                              const SizedBox(height: 10),
                              TextButton.icon(
                                onPressed: () => setState(() {
                                  _isDemoMode = true;
                                  _cameraErrorMessage = null;
                                }),
                                icon: const Icon(
                                  Icons.remove_red_eye_outlined,
                                  size: 18,
                                ),
                                label: const Text('Xem thử giao diện (Demo)'),
                                style: TextButton.styleFrom(
                                  foregroundColor: colors.skyText,
                                ),
                              ),
                            ],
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
}

// =============================================================================
// Responsive Camera Geometry Engine
// =============================================================================

@immutable
class _CameraGeometry {
  static const double wmMargin = 14.0;
  final bool isLandscape;
  final double screenW;
  final double screenH;
  final double safeTop;
  final double safeBottom;
  final double safeLeft;
  final double safeRight;
  final double topBarH;
  final double zoomRowH;
  final double modeRowH;
  final double shutterSize;
  final double shutterRowH;
  final double bottomPad;
  final double leftRailW;
  final double rightRailW;
  final double topChromeEnd;
  final double bottomDeckTotalH;
  final double bottomChromeStart;
  final double leftChromeEnd;
  final double rightRailTotalW;
  final double rightChromeStart;
  final Rect vfRect;
  final bool topOver;
  final bool bottomOver;
  final bool leftOver;
  final bool rightOver;
  final double topOverT;
  final double bottomOverT;
  final double leftOverT;
  final double rightOverT;
  final double vfInsetTop;
  final double vfInsetBottom;
  final double vfInsetLeft;
  final double vfInsetRight;

  bool get anyOver => topOver || bottomOver || leftOver || rightOver;
  double get anyOverT => math.max(
        math.max(topOverT, bottomOverT),
        math.max(leftOverT, rightOverT),
      );

  const _CameraGeometry({
    required this.isLandscape,
    required this.screenW,
    required this.screenH,
    required this.safeTop,
    required this.safeBottom,
    required this.safeLeft,
    required this.safeRight,
    required this.topBarH,
    required this.zoomRowH,
    required this.modeRowH,
    required this.shutterSize,
    required this.shutterRowH,
    required this.bottomPad,
    required this.leftRailW,
    required this.rightRailW,
    required this.topChromeEnd,
    required this.bottomDeckTotalH,
    required this.bottomChromeStart,
    required this.leftChromeEnd,
    required this.rightRailTotalW,
    required this.rightChromeStart,
    required this.vfRect,
    required this.topOver,
    required this.bottomOver,
    required this.leftOver,
    required this.rightOver,
    required this.topOverT,
    required this.bottomOverT,
    required this.leftOverT,
    required this.rightOverT,
    required this.vfInsetTop,
    required this.vfInsetBottom,
    required this.vfInsetLeft,
    required this.vfInsetRight,
  });

  factory _CameraGeometry.lerp(
    _CameraGeometry a,
    _CameraGeometry b,
    double t,
  ) {
    final ct = t.clamp(0.0, 1.0);
    final topOverT = ui.lerpDouble(a.topOverT, b.topOverT, ct)!;
    final bottomOverT = ui.lerpDouble(a.bottomOverT, b.bottomOverT, ct)!;
    final leftOverT = ui.lerpDouble(a.leftOverT, b.leftOverT, ct)!;
    final rightOverT = ui.lerpDouble(a.rightOverT, b.rightOverT, ct)!;
    return _CameraGeometry(
      isLandscape: b.isLandscape,
      screenW: b.screenW,
      screenH: b.screenH,
      safeTop: b.safeTop,
      safeBottom: b.safeBottom,
      safeLeft: b.safeLeft,
      safeRight: b.safeRight,
      topBarH: b.topBarH,
      zoomRowH: b.zoomRowH,
      modeRowH: b.modeRowH,
      shutterSize: b.shutterSize,
      shutterRowH: b.shutterRowH,
      bottomPad: b.bottomPad,
      leftRailW: b.leftRailW,
      rightRailW: b.rightRailW,
      topChromeEnd: ui.lerpDouble(a.topChromeEnd, b.topChromeEnd, ct)!,
      bottomDeckTotalH:
          ui.lerpDouble(a.bottomDeckTotalH, b.bottomDeckTotalH, ct)!,
      bottomChromeStart:
          ui.lerpDouble(a.bottomChromeStart, b.bottomChromeStart, ct)!,
      leftChromeEnd: ui.lerpDouble(a.leftChromeEnd, b.leftChromeEnd, ct)!,
      rightRailTotalW:
          ui.lerpDouble(a.rightRailTotalW, b.rightRailTotalW, ct)!,
      rightChromeStart:
          ui.lerpDouble(a.rightChromeStart, b.rightChromeStart, ct)!,
      vfRect: Rect.lerp(a.vfRect, b.vfRect, ct)!,
      topOver: topOverT >= 0.5,
      bottomOver: bottomOverT >= 0.5,
      leftOver: leftOverT >= 0.5,
      rightOver: rightOverT >= 0.5,
      topOverT: topOverT,
      bottomOverT: bottomOverT,
      leftOverT: leftOverT,
      rightOverT: rightOverT,
      vfInsetTop: ui.lerpDouble(a.vfInsetTop, b.vfInsetTop, ct)!,
      vfInsetBottom: ui.lerpDouble(a.vfInsetBottom, b.vfInsetBottom, ct)!,
      vfInsetLeft: ui.lerpDouble(a.vfInsetLeft, b.vfInsetLeft, ct)!,
      vfInsetRight: ui.lerpDouble(a.vfInsetRight, b.vfInsetRight, ct)!,
    );
  }

  factory _CameraGeometry.compute({
    required BoxConstraints constraints,
    required EdgeInsets padding,
    required CameraAspectRatio aspectRatio,
  }) {
    final screenW = math.max(1.0, constraints.maxWidth);
    final screenH = math.max(1.0, constraints.maxHeight);
    final isLandscape = screenW > screenH;
    final safeTop = padding.top;
    final safeBottom = padding.bottom;
    final safeLeft = padding.left;
    final safeRight = padding.right;

    if (!isLandscape) {
      final t = ((screenH - 540.0) / (720.0 - 540.0)).clamp(0.0, 1.0);
      final topBarH = ui.lerpDouble(42.0, 46.0, t)!;
      final zoomRowH = ui.lerpDouble(40.0, 46.0, t)!;
      final modeRowH = ui.lerpDouble(30.0, 34.0, t)!;
      final shutterSize = ui.lerpDouble(62.0, 72.0, t)!;
      final shutterRowH = shutterSize + ui.lerpDouble(10.0, 14.0, t)!;
      final bottomPad = ui.lerpDouble(6.0, 8.0, t)!;
      final bottomContentH = zoomRowH + modeRowH + shutterRowH + bottomPad;

      final topChromeEnd = safeTop + topBarH;
      final bottomDeckTotalH = bottomContentH + safeBottom;
      final bottomChromeStart =
          math.max(topChromeEnd + 1.0, screenH - bottomDeckTotalH);
      final middleH = math.max(1.0, bottomChromeStart - topChromeEnd);

      final Rect vfRect;
      final portraitRatio = aspectRatio.portraitRatio;
      if (portraitRatio == null) {
        vfRect = Rect.fromLTWH(0.0, 0.0, screenW, screenH);
      } else {
        final rawH = screenW / portraitRatio;
        if (rawH <= middleH + 1.0) {
          final vfH = math.min(rawH, middleH);
          final vfTop = topChromeEnd + (middleH - vfH) / 2.0;
          vfRect = Rect.fromLTWH(0.0, vfTop, screenW, vfH);
        } else if (rawH <= screenH + 1.0) {
          final vfH = math.min(rawH, screenH);
          final vfTop = ((screenH - vfH) / 2.0).clamp(0.0, topChromeEnd);
          vfRect = Rect.fromLTWH(0.0, vfTop, screenW, vfH);
        } else {
          final vfH = screenH;
          final vfW = math.min(screenW, screenH * portraitRatio);
          final vfLeft = (screenW - vfW) / 2.0;
          vfRect = Rect.fromLTWH(vfLeft, 0.0, vfW, vfH);
        }
      }

      final topOver = vfRect.top < topChromeEnd - 0.5;
      final bottomOver = vfRect.bottom > bottomChromeStart + 0.5;
      final vfInsetTop =
          (vfRect.top < topChromeEnd ? (topChromeEnd - vfRect.top) : 0.0) +
              wmMargin;
      final vfInsetBottom = (vfRect.bottom > bottomChromeStart
              ? (vfRect.bottom - bottomChromeStart)
              : 0.0) +
          wmMargin;

      return _CameraGeometry(
        isLandscape: false,
        screenW: screenW,
        screenH: screenH,
        safeTop: safeTop,
        safeBottom: safeBottom,
        safeLeft: safeLeft,
        safeRight: safeRight,
        topBarH: topBarH,
        zoomRowH: zoomRowH,
        modeRowH: modeRowH,
        shutterSize: shutterSize,
        shutterRowH: shutterRowH,
        bottomPad: bottomPad,
        leftRailW: 0.0,
        rightRailW: 0.0,
        topChromeEnd: topChromeEnd,
        bottomDeckTotalH: bottomDeckTotalH,
        bottomChromeStart: bottomChromeStart,
        leftChromeEnd: 0.0,
        rightRailTotalW: 0.0,
        rightChromeStart: screenW,
        vfRect: vfRect,
        topOver: topOver,
        bottomOver: bottomOver,
        leftOver: false,
        rightOver: false,
        topOverT: topOver ? 1.0 : 0.0,
        bottomOverT: bottomOver ? 1.0 : 0.0,
        leftOverT: 0.0,
        rightOverT: 0.0,
        vfInsetTop: vfInsetTop,
        vfInsetBottom: vfInsetBottom,
        vfInsetLeft: wmMargin,
        vfInsetRight: wmMargin,
      );
    }

    // Window-Landscape layout
    final isCompactH = screenH < 440.0;
    final leftRailW = isCompactH ? 46.0 : 54.0;
    final rightRailW = isCompactH ? 94.0 : 108.0;
    final zoomRowH = isCompactH ? 40.0 : 44.0;
    final shutterSize = isCompactH ? 62.0 : 72.0;

    final leftChromeEnd = safeLeft + leftRailW;
    final rightRailTotalW = safeRight + rightRailW;
    final rightChromeStart =
        math.max(leftChromeEnd + 1.0, screenW - rightRailTotalW);
    final topChromeEnd = safeTop;
    final bottomDeckTotalH = safeBottom + zoomRowH;
    final bottomChromeStart =
        math.max(topChromeEnd + 1.0, screenH - bottomDeckTotalH);
    final middleW = math.max(1.0, rightChromeStart - leftChromeEnd);
    final middleH = math.max(1.0, bottomChromeStart - topChromeEnd);

    final Rect vfRect;
    final portraitRatio = aspectRatio.portraitRatio;
    if (portraitRatio == null) {
      vfRect = Rect.fromLTWH(0.0, 0.0, screenW, screenH);
    } else {
      final landscapeRatio = 1.0 / portraitRatio;
      if (aspectRatio == CameraAspectRatio.ratio16_9) {
        final rawH = screenW / landscapeRatio;
        if (rawH <= screenH + 1.0) {
          final vfH = math.min(rawH, screenH);
          final vfTop = (screenH - vfH) / 2.0;
          vfRect = Rect.fromLTWH(0.0, vfTop, screenW, vfH);
        } else {
          final vfH = screenH;
          final vfW = math.min(screenW, screenH * landscapeRatio);
          final vfLeft = (screenW - vfW) / 2.0;
          vfRect = Rect.fromLTWH(vfLeft, 0.0, vfW, vfH);
        }
      } else {
        final fitW = math.min(middleW, middleH * landscapeRatio);
        final fitH = fitW / landscapeRatio;
        final vfLeft = leftChromeEnd + (middleW - fitW) / 2.0;
        final vfTop = topChromeEnd + (middleH - fitH) / 2.0;
        vfRect = Rect.fromLTWH(vfLeft, vfTop, fitW, fitH);
      }
    }

    final bottomOver = vfRect.bottom > bottomChromeStart + 0.5;
    final leftOver = vfRect.left < leftChromeEnd - 0.5;
    final rightOver = vfRect.right > rightChromeStart + 0.5;
    final vfInsetTop =
        (vfRect.top < topChromeEnd ? (topChromeEnd - vfRect.top) : 0.0) +
            wmMargin;
    final vfInsetBottom = (vfRect.bottom > bottomChromeStart
            ? (vfRect.bottom - bottomChromeStart)
            : 0.0) +
        wmMargin;
    final vfInsetLeft =
        (vfRect.left < leftChromeEnd ? (leftChromeEnd - vfRect.left) : 0.0) +
            wmMargin;
    final vfInsetRight = (vfRect.right > rightChromeStart
            ? (vfRect.right - rightChromeStart)
            : 0.0) +
        wmMargin;

    return _CameraGeometry(
      isLandscape: true,
      screenW: screenW,
      screenH: screenH,
      safeTop: safeTop,
      safeBottom: safeBottom,
      safeLeft: safeLeft,
      safeRight: safeRight,
      topBarH: 0.0,
      zoomRowH: zoomRowH,
      modeRowH: 0.0,
      shutterSize: shutterSize,
      shutterRowH: 0.0,
      bottomPad: 0.0,
      leftRailW: leftRailW,
      rightRailW: rightRailW,
      topChromeEnd: topChromeEnd,
      bottomDeckTotalH: bottomDeckTotalH,
      bottomChromeStart: bottomChromeStart,
      leftChromeEnd: leftChromeEnd,
      rightRailTotalW: rightRailTotalW,
      rightChromeStart: rightChromeStart,
      vfRect: vfRect,
      topOver: false,
      bottomOver: bottomOver,
      leftOver: leftOver,
      rightOver: rightOver,
      topOverT: 0.0,
      bottomOverT: bottomOver ? 1.0 : 0.0,
      leftOverT: leftOver ? 1.0 : 0.0,
      rightOverT: rightOver ? 1.0 : 0.0,
      vfInsetTop: vfInsetTop,
      vfInsetBottom: vfInsetBottom,
      vfInsetLeft: vfInsetLeft,
      vfInsetRight: vfInsetRight,
    );
  }
}

class _QuickSurveyNoteSheet extends StatefulWidget {
  final VoidCallback onSaved;

  const _QuickSurveyNoteSheet({required this.onSaved});

  @override
  State<_QuickSurveyNoteSheet> createState() => _QuickSurveyNoteSheetState();
}

class _QuickSurveyNoteSheetState extends State<_QuickSurveyNoteSheet> {
  late final TextEditingController _projectCtrl;
  late final TextEditingController _noteCtrl;
  late bool _showProject;
  late bool _showCustomNote;

  @override
  void initState() {
    super.initState();
    final s = SettingsController.instance.settings;
    _projectCtrl = TextEditingController(text: s.projectName);
    _noteCtrl = TextEditingController(text: s.customNote);
    _showProject = s.showProject;
    _showCustomNote = s.showCustomNote;
  }

  @override
  void dispose() {
    _projectCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveAndClose() async {
    HapticFeedback.selectionClick();
    final project = _projectCtrl.text.trim();
    final note = _noteCtrl.text.trim();
    await SettingsController.instance.updateSettings(
      showProject: _showProject,
      projectName: project,
      showCustomNote: _showCustomNote,
      customNote: note,
    );
    if (mounted) Navigator.of(context).pop();
    widget.onSaved();
  }

  Future<void> _clearAll() async {
    HapticFeedback.selectionClick();
    _projectCtrl.clear();
    _noteCtrl.clear();
    setState(() {
      _showProject = false;
      _showCustomNote = false;
    });
    await SettingsController.instance.updateSettings(
      showProject: false,
      projectName: '',
      showCustomNote: false,
      customNote: '',
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.85;

    InputDecoration fieldDecoration(String hint) => InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: c.muted, fontSize: 13),
          filled: true,
          fillColor: c.bgControl,
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: c.hairline, width: 0.8),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: c.skyDeep, width: 1.2),
          ),
        );

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets),
      child: SafeArea(
        top: false,
        child: Container(
          constraints: BoxConstraints(maxHeight: maxH),
          decoration: BoxDecoration(
            color: c.bgChrome,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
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
                        'Ghi chú & Dự án',
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      tooltip: 'Đóng',
                      icon: Icon(Icons.close_rounded, color: c.ink2),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Dự án',
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    FulookIosSwitch(
                      value: _showProject,
                      onChanged: (v) => setState(() => _showProject = v),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _projectCtrl,
                  style: TextStyle(color: c.ink, fontSize: 13.5),
                  decoration: fieldDecoration('VD: DA-01 Khảo sát tuyến'),
                  onChanged: (v) {
                    if (v.trim().isNotEmpty && !_showProject) {
                      setState(() => _showProject = true);
                    }
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Ghi chú thực địa',
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    FulookIosSwitch(
                      value: _showCustomNote,
                      onChanged: (v) => setState(() => _showCustomNote = v),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _noteCtrl,
                  maxLines: 2,
                  minLines: 1,
                  style: TextStyle(color: c.ink, fontSize: 13.5),
                  decoration: fieldDecoration('VD: Móng trụ T4 - Kiểm tra thép'),
                  onChanged: (v) {
                    if (v.trim().isNotEmpty && !_showCustomNote) {
                      setState(() => _showCustomNote = true);
                    }
                  },
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    TextButton(
                      onPressed: _clearAll,
                      style: TextButton.styleFrom(
                        foregroundColor: c.ink2,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      child: const Text('Xóa nhanh'),
                    ),
                    const Spacer(),
                    ElevatedButton(
                      onPressed: _saveAndClose,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: c.skyDeep,
                        foregroundColor: c.onAccent,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Lưu',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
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
}

class _LiveCompassHud extends StatefulWidget {
  final ValueListenable<double?> headingListenable;
  final double? fallbackHeading;
  final bool alignLeft;
  final double maxExpandedHeight;
  final bool showBackground;
  final VoidCallback? onToggleBackground;

  const _LiveCompassHud({
    required this.headingListenable,
    this.fallbackHeading,
    this.alignLeft = false,
    this.maxExpandedHeight = 154.0,
    this.showBackground = false,
    this.onToggleBackground,
  });

  @override
  State<_LiveCompassHud> createState() => _LiveCompassHudState();
}

class _LiveCompassHudState extends State<_LiveCompassHud>
    with SingleTickerProviderStateMixin {
  static const SpringDescription _compassSpring = SpringDescription(
    mass: 1.0,
    stiffness: 185.0,
    damping: 24.0,
  );
  static const List<String> _dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  static const Map<String, String> _dirVi = {
    'N': 'Bắc',
    'NE': 'Đông Bắc',
    'E': 'Đông',
    'SE': 'Đông Nam',
    'S': 'Nam',
    'SW': 'Tây Nam',
    'W': 'Tây',
    'NW': 'Tây Bắc',
  };

  late final AnimationController _dialCtrl;
  bool _expanded = false;
  bool _hasInitialized = false;
  bool _hadSensor = false;
  double _targetUnwrappedDeg = 0.0;
  double? _manualPreviewDeg;

  double? get _validWidgetHeading {
    final raw = widget.headingListenable.value ?? widget.fallbackHeading;
    if (raw == null || !raw.isFinite || raw < 0) return null;
    return ((raw % 360.0) + 360.0) % 360.0;
  }

  @override
  void initState() {
    super.initState();
    final initial = _validWidgetHeading ?? 0.0;
    _hadSensor = _validWidgetHeading != null;
    _hasInitialized = _hadSensor;
    _targetUnwrappedDeg = initial;
    _dialCtrl = AnimationController.unbounded(
      vsync: this,
      value: initial,
    );
    widget.headingListenable.addListener(_onHeadingChanged);
  }

  @override
  void didUpdateWidget(covariant _LiveCompassHud oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.headingListenable != widget.headingListenable) {
      oldWidget.headingListenable.removeListener(_onHeadingChanged);
      widget.headingListenable.addListener(_onHeadingChanged);
    }
    _onHeadingChanged();
  }

  void _onHeadingChanged() {
    final nextHeading = _validWidgetHeading;
    if (nextHeading != null) {
      _manualPreviewDeg = null;
      _animateToHeading(nextHeading);
      if (!_hadSensor) {
        _hadSensor = true;
        if (mounted) setState(() {});
      }
    } else if (_hadSensor) {
      _hadSensor = false;
      if (mounted) setState(() {});
    }
  }

  void _animateToHeading(double normalizedDeg) {
    final double norm = ((normalizedDeg % 360.0) + 360.0) % 360.0;
    if (!_hasInitialized) {
      _hasInitialized = true;
      _targetUnwrappedDeg = 0.0;
    }
    final double delta =
        (((norm - _targetUnwrappedDeg) % 360.0) + 540.0) % 360.0 - 180.0;
    if (delta.abs() < 0.02) return;
    _targetUnwrappedDeg += delta;
    final SpringSimulation sim = SpringSimulation(
      _compassSpring,
      _dialCtrl.value,
      _targetUnwrappedDeg,
      _dialCtrl.velocity,
      tolerance: const Tolerance(distance: 0.04, velocity: 0.4),
    );
    _dialCtrl.animateWith(sim);
  }

  void _toggleExpanded() {
    HapticFeedback.selectionClick();
    setState(() => _expanded = !_expanded);
  }

  void _onDialDragUpdate(DragUpdateDetails details) {
    if (_validWidgetHeading != null) return;
    final double base = _manualPreviewDeg ?? _targetUnwrappedDeg;
    final double next = (((base - details.delta.dx * 1.35) % 360.0) + 360.0) % 360.0;
    setState(() => _manualPreviewDeg = next);
    _animateToHeading(next);
  }

  @override
  void dispose() {
    widget.headingListenable.removeListener(_onHeadingChanged);
    _dialCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool hasSensor = _validWidgetHeading != null;
    final bool hasValue = hasSensor || _manualPreviewDeg != null;
    final double dialSize =
        (widget.maxExpandedHeight - 38.0).clamp(68.0, 118.0);
    final double cardWidth = math.max(dialSize + 24.0, 140.0);
    final AlignmentGeometry alignment =
        widget.alignLeft ? Alignment.topLeft : Alignment.topRight;

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: alignment,
      child: AnimatedBuilder(
        animation: _dialCtrl,
        builder: (context, _) {
          final double animDeg = _dialCtrl.value;
          final int displayDeg =
              (((animDeg.round() % 360) + 360) % 360);
          final String dir = _dirs[((displayDeg + 22.5) ~/ 45) % 8];
          final bool isNorth = dir == 'N';

          final bool showBg = widget.showBackground;
          const List<Shadow> hudShadows = [
            Shadow(
              color: Color(0xCC000000),
              blurRadius: 6,
              offset: Offset(0, 1),
            ),
          ];

          if (!_expanded) {
            return Semantics(
              button: true,
              label: hasValue ? 'La bàn $displayDeg độ $dir' : 'La bàn chờ cảm biến',
              child: GestureDetector(
                key: const ValueKey('compass_hud_compact'),
                behavior: HitTestBehavior.opaque,
                onTap: _toggleExpanded,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  padding: showBg
                      ? const EdgeInsets.fromLTRB(6, 4, 9, 4)
                      : const EdgeInsets.fromLTRB(2, 2, 4, 2),
                  decoration: showBg
                      ? BoxDecoration(
                          color: const Color(0xCC0F172A),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.16),
                            width: 0.9,
                          ),
                        )
                      : null,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: CustomPaint(
                          painter: CompassDialPainter(
                            unwrappedHeadingDeg: animDeg,
                            hasHeading: hasValue,
                            compact: true,
                            showWellBg: showBg,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        hasValue ? '$displayDeg°' : '--°',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          shadows: showBg ? null : hudShadows,
                        ),
                      ),
                      if (hasValue) ...[
                        const SizedBox(width: 3),
                        Text(
                          dir,
                          style: TextStyle(
                            color: isNorth
                                ? const Color(0xFFF87171)
                                : Colors.white.withValues(alpha: 0.84),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            shadows: showBg ? null : hudShadows,
                          ),
                        ),
                      ],
                      const SizedBox(width: 4),
                      Icon(
                        Icons.open_in_full_rounded,
                        size: 11,
                        color: Colors.white.withValues(alpha: showBg ? 0.55 : 0.72),
                        shadows: showBg ? null : hudShadows,
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          return Semantics(
            button: true,
            label: hasValue
                ? 'La bàn mở rộng $displayDeg độ ${_dirVi[dir] ?? dir}'
                : 'La bàn mở rộng chờ cảm biến',
            child: GestureDetector(
              key: const ValueKey('compass_hud_expanded'),
              behavior: HitTestBehavior.opaque,
              onTap: _toggleExpanded,
              onHorizontalDragUpdate: _onDialDragUpdate,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: cardWidth,
                padding: const EdgeInsets.fromLTRB(9, 8, 9, 6),
                decoration: showBg
                    ? BoxDecoration(
                        color: const Color(0xD90B1120),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.18),
                          width: 1.0,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.45),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      )
                    : null,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: dialSize,
                      height: dialSize,
                      child: CustomPaint(
                        painter: CompassDialPainter(
                          unwrappedHeadingDeg: animDeg,
                          hasHeading: hasValue,
                          compact: false,
                          showWellBg: showBg,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            hasValue
                                ? '$displayDeg° $dir · ${_dirVi[dir] ?? dir}'
                                : '--°',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [FontFeature.tabularFigures()],
                              shadows: showBg ? null : hudShadows,
                            ),
                          ),
                        ),
                        if (widget.onToggleBackground != null) ...[
                          const SizedBox(width: 2),
                          Tooltip(
                            message: showBg
                                ? 'Tắt nền la bàn'
                                : 'Bật nền la bàn',
                            child: GestureDetector(
                              key: const ValueKey('compass_bg_toggle'),
                              behavior: HitTestBehavior.opaque,
                              onTap: widget.onToggleBackground,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 4,
                                ),
                                child: Icon(
                                  showBg
                                      ? Icons.layers_rounded
                                      : Icons.layers_clear_outlined,
                                  size: 13,
                                  color: showBg
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.72),
                                  shadows: showBg ? null : hudShadows,
                                ),
                              ),
                            ),
                          ),
                        ],
                        Icon(
                          Icons.close_fullscreen_rounded,
                          size: 11,
                          color: Colors.white.withValues(
                            alpha: showBg ? 0.55 : 0.75,
                          ),
                          shadows: showBg ? null : hudShadows,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DrawerSegItem {
  final String label;
  final bool active;
  final bool enabled;
  final VoidCallback onTap;

  const _DrawerSegItem({
    required this.label,
    required this.active,
    this.enabled = true,
    required this.onTap,
  });
}

/// Snappy tactile press-scale feedback (0.92 -> 1.0, 85ms down / 160ms up)
/// that observes pointer events transparently without interfering with child gestures.
class _TactilePressScale extends StatefulWidget {
  final Widget child;
  final bool enabled;

  const _TactilePressScale({
    required this.child,
    this.enabled = true,
  });

  @override
  State<_TactilePressScale> createState() => _TactilePressScaleState();
}

class _TactilePressScaleState extends State<_TactilePressScale> {
  bool _pressed = false;

  void _setPressed(bool next) {
    if (_pressed == next) return;
    setState(() => _pressed = next);
  }

  @override
  void didUpdateWidget(covariant _TactilePressScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _pressed) {
      _pressed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: widget.enabled ? (_) => _setPressed(true) : null,
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: (widget.enabled && _pressed) ? 0.92 : 1.0,
        duration: _pressed
            ? const Duration(milliseconds: 85)
            : const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}
