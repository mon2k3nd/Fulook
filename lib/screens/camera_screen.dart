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
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/services/watermark_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';

enum CameraMode { photo, video, compare }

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

/// Minimalist, flagship field-camera screen for FULOOK.
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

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
  bool _isCameraInitialized = false;
  bool _isCameraBusy = false;
  bool _isInitializingCamera = false;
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
  bool get _hasFlash =>
      _isDemoMode ||
      _cameras.isEmpty ||
      _selectedCameraIndex >= _cameras.length ||
      _cameras[_selectedCameraIndex].lensDirection == CameraLensDirection.back;

  Offset? _focusPoint;
  bool _showFocusEvOverlay = false;
  bool _isDraggingEv = false;
  bool _isAeAfLocked = false;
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
  _CameraGeometry? _aspectFromGeo;
  _CameraGeometry? _aspectTargetGeo;
  CameraAspectRatio? _lastAspectRatio;

  String? _microToastMessage;
  String? _latestThumbnailPath;
  String? _latestPhotoOnlyPath;
  bool _hasValidThumbnail = false;
  int _mediaCount = 0;

  final ValueNotifier<DateTime> _timestampNotifier =
      ValueNotifier<DateTime>(DateTime.now());
  Position? _currentPosition;
  String? _currentAddress;
  final ValueNotifier<double?> _compassHeadingNotifier =
      ValueNotifier<double?>(null);
  GnssSnapshot _currentGnss = const GnssSnapshot();
  LevelReading _levelReading = const LevelReading();
  EnvironmentData _currentEnv = const EnvironmentData();
  bool _wasHorizonLevel = false;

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
    if (!mounted) return;
    setState(() => _microToastMessage = message);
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

  @override
  void initState() {
    super.initState();
    _zoomGlideAnim.addListener(_onZoomGlideTick);
    _zoomGlideAnim.addStatusListener(_onZoomGlideStatus);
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_syncVolumeShutter());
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
    LocationService.instance.stopEnvironmentMonitoring();
    unawaited(_syncVolumeShutter(forceEnabled: false));
  }

  void _resumeCameraSensorsForRoute() {
    _isRoutePaused = false;
    _syncHardwareSensors();
    unawaited(_syncVolumeShutter());
  }

  void _initServices() {
    final loc = LocationService.instance;
    _currentPosition = loc.currentPosition;
    _currentAddress = loc.currentAddress;
    _compassHeadingNotifier.value = loc.compassHeading;
    _currentGnss = loc.currentGnss;
    _levelReading = loc.currentLevel;
    _currentEnv = loc.currentEnvironment;

    _subs.addAll([
      loc.positionStream
          .listen((p) => mounted ? setState(() => _currentPosition = p) : null),
      loc.addressStream
          .listen((a) => mounted ? setState(() => _currentAddress = a) : null),
      loc.headingStream.listen((h) {
        if (mounted) _compassHeadingNotifier.value = h;
      }),
      loc.gnssStream
          .listen((g) => mounted ? setState(() => _currentGnss = g) : null),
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
        setState(() => _levelReading = r);
      }),
      loc.environmentStream
          .listen((e) => mounted ? setState(() => _currentEnv = e) : null),
      loc.anchorStream.listen((_) => mounted ? setState(() {}) : null),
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
    s.showSensorData
        ? loc.startEnvironmentMonitoring()
        : loc.stopEnvironmentMonitoring();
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
    if (_activeVideoQuality != null &&
        nextQuality != _activeVideoQuality &&
        !_isRecordingVideo &&
        !_isDemoMode &&
        !_isAppPaused &&
        !_isInitializingCamera &&
        _cameras.isNotEmpty) {
      unawaited(_setupCameraController(_cameras[_selectedCameraIndex]));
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
          _mediaCount = files.length;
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
      await _detectBackCameraLenses(cameras);
      await SettingsController.instance.probeHardwareVideoCapabilitiesIfNeeded();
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
  }) async {
    if (_isInitializingCamera || _isAppPaused) return;
    _isInitializingCamera = true;
    _pendingZoomTarget = null;
    _isSettingZoom = false;
    _pendingExposureOffset = null;
    _isApplyingExposure = false;
    _lastLockedCaptureOrientation = null;
    _isAeAfLocked = false;

    await SettingsController.instance.setActiveCameraId(desc.name);
    final targetQuality = SettingsController.instance
        .clampVideoQuality(SettingsController.instance.settings.videoQuality);
    _activeVideoQuality = targetQuality;

    try {
      final prev = _controller;
      _controller = null;
      if (mounted) {
        setState(() {
          _isCameraInitialized = false;
          _isCameraBusy = true;
        });
      }
      prev?.removeListener(_onCameraControllerChanged);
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
      final presets = _resolutionFallbacks(targetQuality);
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

      // Enforce actual hardware resolution ceiling if preset fell back or if
      // Web stream reported a lower native camera resolution than requested.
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

      if (!mounted || _isAppPaused) {
        await initialized.dispose();
        return;
      }

      initialized.addListener(_onCameraControllerChanged);
      await _quietly(() => initialized!.setFocusMode(FocusMode.auto));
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
      await _quietly(() => initialized!.setFlashMode(
            isBack ? _currentFlashMode : FlashMode.off,
          ));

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
        _isCameraBusy = false;
        _cameraErrorMessage = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _controller = null;
          _isCameraInitialized = false;
          _isCameraBusy = false;
          _cameraErrorMessage = 'Không thể khởi tạo máy ảnh: $e';
        });
      }
    } finally {
      _isInitializingCamera = false;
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
            (_activeVideoQuality != null &&
                desiredQuality != _activeVideoQuality)) {
          unawaited(_setupCameraController(
            _cameras[_selectedCameraIndex],
            forceEnableAudio: needsAudioReinit ? true : null,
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
    LocationService.instance.stopEnvironmentMonitoring();
    if (!_isRoutePaused) {
      LocationService.instance.stopCompass();
      LocationService.instance.stopGnssMonitoring();
    }

    final prev = _controller;
    _controller = null;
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
    ]) {
      t?.cancel();
    }
    LocationService.instance.stopLevelMonitoring();
    LocationService.instance.stopEnvironmentMonitoring();
    LocationService.instance.stopCompass();
    LocationService.instance.stopGnssMonitoring();
    _zoomGlideAnim.removeListener(_onZoomGlideTick);
    _zoomGlideAnim.removeStatusListener(_onZoomGlideStatus);
    _focusFadeOpacity.dispose();
    _toastOpacity.dispose();
    _aspectCurve.dispose();
    _quickToolsDrawerCurve.dispose();
    _focusAnim.dispose();
    _focusFadeAnim.dispose();
    _shutterFlashAnim.dispose();
    _recPulseAnim.dispose();
    _thumbPopAnim.dispose();
    _toastAnim.dispose();
    _aspectAnim.dispose();
    _zoomGlideAnim.dispose();
    _modeSwitchAnim.dispose();
    _quickToolsDrawerAnim.dispose();
    _recordingSecondsNotifier.dispose();
    _timestampNotifier.dispose();
    _compassHeadingNotifier.dispose();
    _controller?.removeListener(_onCameraControllerChanged);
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
        _isQuickToolsOpen = false;
        _isZoomDialExpanded = false;
        _quickToolsDrawerAnim.reverse();
      }
    });
  }

  Future<void> _toggleFlash() async {
    if (_isRecordingVideo) {
      await _toggleVideoTorch();
      return;
    }
    if (_isCapturing || _isBurstRunning) return;
    if (!_hasFlash) {
      _showMicroToast('Camera trước không có Flash');
      return;
    }
    HapticFeedback.selectionClick();
    final (nextMode, label) = switch (_currentFlashMode) {
      FlashMode.off => (FlashMode.auto, 'Flash: Tự động'),
      FlashMode.auto => (FlashMode.always, 'Flash: Bật'),
      _ => (FlashMode.off, 'Flash: Tắt'),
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
      debugPrint('Flash error: $e');
    }
  }

  Future<void> _toggleVideoTorch() async {
    if (!_hasFlash) {
      _showMicroToast('Camera trước không có Đèn');
      return;
    }
    if (_controller == null || !_isCameraInitialized || _isDemoMode) return;
    HapticFeedback.selectionClick();
    final nextTorch = !_isVideoTorchOn;
    try {
      await _controller!
          .setFlashMode(nextTorch ? FlashMode.torch : FlashMode.off);
      if (mounted) {
        setState(() => _isVideoTorchOn = nextTorch);
        _showMicroToast(nextTorch ? 'Đèn trợ sáng: Bật' : 'Đèn trợ sáng: Tắt');
      }
    } catch (e) {
      debugPrint('Torch toggle error: $e');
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
      return await Navigator.of(context).push<T>(
        PageRouteBuilder<T>(
          transitionDuration: const Duration(milliseconds: 260),
          reverseTransitionDuration: const Duration(milliseconds: 220),
          pageBuilder: (_, _, _) => page,
          transitionsBuilder: (_, anim, _, child) {
            final curved = CurvedAnimation(
              parent: anim,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(begin: beginOffset, end: Offset.zero)
                    .animate(curved),
                child: child,
              ),
            );
          },
        ),
      );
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
    setState(() => _isAeAfLocked = false);
    if (_controller != null && _isCameraInitialized && !_isDemoMode) {
      await _quietly(() => _controller!.setFocusMode(FocusMode.auto));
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
      if (mounted && !_isDraggingZoomDial && !_isPinchZooming) {
        setState(() => _isZoomDialExpanded = false);
      }
    });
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
      _setZoomLevelLive(
        _zoomGlideTo.clamp(_dialMinZoom, _dialMaxZoom),
        expandDial: false,
        emitTick: false,
        cancelGlide: false,
        forceHardware: true,
      );
    }
  }

  void _animateZoomTo(
    double targetZoom, {
    bool expandDial = false,
    bool emitTick = true,
  }) {
    if (!_canZoom) return;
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
    if (cancelGlide && _zoomGlideAnim.isAnimating) {
      _zoomGlideAnim.stop();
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
    if (_hasHardwareZoom &&
        _ultrawideBackCameraIndex != null &&
        _mainBackCameraIndex != null &&
        !_isFrontCameraActive &&
        _mainBackMinZoom >= 0.85 &&
        !_isRecordingVideo &&
        !_isInitializingCamera &&
        !_isCameraBusy) {
      if (clamped < 0.88 && !_isUltrawideLensActive) {
        _pendingLensSwitchZoom = clamped;
        _selectedCameraIndex = _ultrawideBackCameraIndex!;
        unawaited(_setupCameraController(_cameras[_selectedCameraIndex]));
        return;
      } else if (clamped >= 0.94 && _isUltrawideLensActive) {
        _pendingLensSwitchZoom = clamped;
        _selectedCameraIndex = _mainBackCameraIndex!;
        unawaited(_setupCameraController(_cameras[_selectedCameraIndex]));
        return;
      }
    }
    if (_hasHardwareZoom && _controller != null && _isCameraInitialized) {
      _applyHardwareZoom(
        _hardwareZoomFor(clamped),
        force: forceHardware,
      );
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
    if (hadPinch && _isZoomDialExpanded) {
      _scheduleZoomDialCollapse();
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
    _finishZoomDialDrag();
  }

  void _handleZoomDialDragCancel() {
    _finishZoomDialDrag();
  }

  void _finishZoomDialDrag() {
    if (!_isDraggingZoomDial && !_isZoomDialExpanded) return;
    _isDraggingZoomDial = false;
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
    _closeQuickTools();
    _zoomCollapseTimer?.cancel();
    HapticFeedback.selectionClick();
    setState(() {
      _cameraMode = mode;
      _ghostEnabled = mode == CameraMode.compare;
      _isFilterBarOpen = false;
      _isZoomDialExpanded = false;
    });
    _modeSwitchAnim.forward(from: 0.0);
    if (mode == CameraMode.compare) {
      _showMicroToast((_ghostPhotoPath == null && _latestPhotoOnlyPath == null)
          ? 'Chụp 1 ảnh hoặc chọn từ Thư viện'
          : 'Chế độ đối chiếu');
    }
    if (mode == CameraMode.video &&
        !kIsWeb &&
        !_isDemoMode &&
        !_isRequestingMicPermission) {
      _isRequestingMicPermission = true;
      try {
        final mic = await Permission.microphone.request();
        if (mic.isGranted &&
            _cameraMode == CameraMode.video &&
            !_isRecordingVideo &&
            !_isAppPaused &&
            mounted) {
          if (_isInitializingCamera) {
            _pendingAudioEnableAfterInit = true;
          } else if (_controller != null &&
              !_controller!.enableAudio &&
              _cameras.isNotEmpty) {
            await _setupCameraController(
              _cameras[_selectedCameraIndex],
              forceEnableAudio: true,
            );
          }
        }
      } finally {
        _isRequestingMicPermission = false;
      }
    }
  }

  void _onShutterPressed() {
    _closeQuickTools();
    if (_cameraMode == CameraMode.video) {
      _toggleVideoRecording();
      return;
    }
    if (_isIntervalRunning) {
      _stopIntervalometer();
      return;
    }
    if (_isBurstRunning) return;
    final settings = SettingsController.instance.settings;
    if (settings.intervalSeconds > 0) {
      _startIntervalometer(settings.intervalSeconds);
      return;
    }
    final secs = settings.timerSeconds;
    if (secs > 0) {
      _countdownRemaining > 0 ? _cancelCountdown() : _startCountdown(secs);
    } else {
      unawaited(_executePhotoCapture());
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

  Future<void> _executePhotoCapture() async {
    if (SettingsController.instance.settings.burstMode) {
      await _captureBurst();
    } else {
      await _captureSinglePhoto();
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

  Future<void> _captureBurst() async {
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
        final ok = await _captureSinglePhoto(showDemoToast: false);
        if (!ok) break;
        captured += 1;
        if (i < 3) {
          await Future<void>.delayed(
            Duration(milliseconds: _isDemoMode ? 90 : 50),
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

  String _computePreviewShortHash(
    SettingsModel settings,
    Position? pos,
    DateTime ts,
  ) {
    final seed =
        '${pos?.latitude.toStringAsFixed(4) ?? '0'}|${pos?.longitude.toStringAsFixed(4) ?? '0'}|${ts.year}${ts.month}${ts.day}${ts.hour}${ts.minute}|${settings.projectName}';
    return StorageService.shortSha256(
      StorageService.computeSha256Hex(Uint8List.fromList(utf8.encode(seed))),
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
    final resolvedAddress = settings.effectiveAddress(address);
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

  Future<bool> _captureSinglePhoto({bool showDemoToast = true}) async {
    _closeQuickTools();
    if (_isDemoMode) {
      HapticFeedback.heavyImpact();
      unawaited(_playShutterAudio());
      _shutterFlashAnim.forward(from: 0.0);
      _thumbPopAnim.forward(from: 0.0);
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
      await _applyCaptureOrientationLock();
      final isFront = _isFrontCameraActive;
      final XFile rawFile = await _controller!.takePicture();
      HapticFeedback.mediumImpact();

      final loc = LocationService.instance;
      final position = _currentPosition ?? loc.currentPosition;
      final address = _currentAddress ?? loc.currentAddress;
      final compassHeading =
          _compassHeadingNotifier.value ?? loc.effectiveHeading(position);
      final gnss = _currentGnss;
      final env = _currentEnv;
      final settings = SettingsController.instance.settings;
      final int? photoNumber = settings.showCounter
          ? await SettingsController.instance.consumeNextPhotoNumber()
          : null;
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
        if (!kIsWeb) _thumbPopAnim.forward(from: 0.0);
      } else {
        _isCapturing = false;
      }

      if (kIsWeb) {
        final webBytes = await rawFile.readAsBytes();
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
                  StorageService.computeSha256Hex(webBytes))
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
            _mediaCount += 1;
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
        photoNumber: photoNumber,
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
    int? photoNumber,
    required DateTime timestamp,
    required double zoomLevel,
    required bool mirrorPhoto,
  }) async {
    final rawFile = File(rawFilePath);
    File? stampedTempFile;
    try {
      final rawBytes = await rawFile.readAsBytes();
      final previewHash = (settings.showWatermark && settings.showHash)
          ? StorageService.shortSha256(StorageService.computeSha256Hex(rawBytes))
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
          _mediaCount += 1;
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
        env: _currentEnv,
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
      env: snap?.env ?? _currentEnv,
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
          _mediaCount += 1;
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

                  // Layer 3: Portrait Top Bar & Bottom Deck OR Landscape Rails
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
                  ],

                  // Layer 3.5: Rotating Curved Arc Zoom Ring overlay
                  Positioned(
                    bottom: geo.isLandscape
                        ? (geo.safeBottom + 4.0)
                        : math.max(0.0, geo.bottomDeckTotalH - geo.zoomRowH),
                    left: geo.isLandscape ? geo.leftChromeEnd : 0.0,
                    right: geo.isLandscape ? geo.rightRailTotalW : 0.0,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, anim) => FadeTransition(
                        opacity: anim,
                        child: ScaleTransition(
                          scale: Tween<double>(begin: 0.94, end: 1.0)
                              .animate(anim),
                          alignment: Alignment.bottomCenter,
                          child: child,
                        ),
                      ),
                      child: (_isZoomDialExpanded &&
                              _canZoom &&
                              !_isQuickToolsOpen)
                          ? KeyedSubtree(
                              key: const ValueKey('expanded_arc_zoom_dial'),
                              child: _buildExpandedArcZoomDial(colors, geo),
                            )
                          : const SizedBox.shrink(
                              key: ValueKey('expanded_arc_zoom_dial_empty'),
                            ),
                    ),
                  ),

                  // Layer 4: Floating live Filter Bar dismiss scrim & strip
                  if (_isFilterBarOpen)
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: _closeFilterBar,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  Positioned(
                    bottom: geo.isLandscape
                        ? (geo.safeBottom + 48.0)
                        : (geo.bottomDeckTotalH + 8.0),
                    left: geo.isLandscape ? (geo.leftChromeEnd + 10.0) : 12.0,
                    right: geo.isLandscape ? (geo.rightRailTotalW + 10.0) : 12.0,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, anim) => FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, 0.08),
                            end: Offset.zero,
                          ).animate(anim),
                          child: ScaleTransition(
                            scale: Tween<double>(begin: 0.94, end: 1.0)
                                .animate(anim),
                            alignment: Alignment.bottomCenter,
                            child: child,
                          ),
                        ),
                      ),
                      child: (_isFilterBarOpen &&
                              !_isRecordingVideo &&
                              !_isQuickToolsOpen)
                          ? KeyedSubtree(
                              key: const ValueKey('filter_picker_bar'),
                              child: _buildFilterPickerBar(settings),
                            )
                          : const SizedBox.shrink(
                              key: ValueKey('filter_picker_bar_empty'),
                            ),
                    ),
                  ),

                  // Layer 4.5: Bottom zoom-row right-side quick actions bar
                  if (_isBottomQuickMenuOpen)
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: _closeBottomQuickMenu,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  if (!geo.isLandscape)
                    Positioned(
                      bottom: geo.bottomDeckTotalH + 8.0,
                      left: 12.0,
                      right: 12.0,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, anim) => FadeTransition(
                          opacity: anim,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0, 0.10),
                              end: Offset.zero,
                            ).animate(anim),
                            child: ScaleTransition(
                              scale: Tween<double>(begin: 0.94, end: 1.0)
                                  .animate(anim),
                              alignment: Alignment.bottomRight,
                              child: child,
                            ),
                          ),
                        ),
                        child: (_isBottomQuickMenuOpen &&
                                !_isRecordingVideo &&
                                !_isQuickToolsOpen &&
                                !_isZoomDialExpanded)
                            ? KeyedSubtree(
                                key: const ValueKey('bottom_quick_actions_bar'),
                                child: _buildBottomQuickActionsBar(
                                  colors,
                                  settings,
                                  geo,
                                ),
                              )
                            : const SizedBox.shrink(
                                key: ValueKey('bottom_quick_actions_empty'),
                              ),
                      ),
                    ),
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
        tooltip: _isRecordingVideo ? 'Đèn trợ sáng' : 'Đèn Flash',
        onTap: _toggleFlash,
        iconTurns: iconTurns,
        enabled: _hasFlash,
        slotSize: slotSize,
        child: _isRecordingVideo
            ? Icon(
                _isVideoTorchOn
                    ? Icons.flashlight_on_rounded
                    : Icons.flashlight_off_rounded,
                size: 21,
                color: _isVideoTorchOn ? activeInk : baseInk,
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
                      painter: _FlashIconPainter(
                        mode: _currentFlashMode,
                        color: _currentFlashMode != FlashMode.off
                            ? activeInk
                            : baseInk,
                        badgeColor: activeInk,
                      ),
                    ),
                  )),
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
                painter: _FilterTriadIconPainter(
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
    return Stack(
      children: [
        if (overlayT > 0.01)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: geo.topChromeEnd + 22.0,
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
    final hasSavedPlaceActive =
        settings.useCustomAddress || settings.activeSavedPlaceId != null;
    final modeSubtitle = switch (_cameraMode) {
      CameraMode.photo =>
        'Chụp ảnh · ${_currentZoomLevel.toStringAsFixed(1)}×',
      CameraMode.video =>
        'Quay video · ${SettingsController.instance.clampVideoQuality(settings.videoQuality).displayName}',
      CameraMode.compare => 'Đối chiếu trước / sau',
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
          SettingsController.instance.updateSettings(showCompassHud: next);
          _showMicroToast(next ? 'La bàn nổi: Bật' : 'La bàn nổi: Tắt');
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
    ];

    final noteSubtitle = settings.showCustomNote &&
            settings.customNote.trim().isNotEmpty
        ? settings.customNote.trim()
        : (settings.showProject && settings.projectName.trim().isNotEmpty
            ? settings.projectName.trim()
            : 'Thêm tên công trình hoặc ghi chú hiện trường');
    final savedPlaceSubtitle = hasSavedPlaceActive
        ? (settings.customAddress.trim().isNotEmpty
            ? settings.customAddress.trim()
            : 'Đang dùng địa điểm đã ghim')
        : 'Đang tự động lấy địa chỉ theo GPS';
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
                            onTap: () {
                              _closeQuickTools();
                              _openStampStudio(initialTab: 2);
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
                          onTap: () {
                            _closeQuickTools();
                            _openQuickSurveyNoteSheet();
                          },
                        ),
                        const SizedBox(height: 8),
                        _drawerActionCard(
                          colors: colors,
                          icon: hasSavedPlaceActive
                              ? Icons.bookmark_rounded
                              : Icons.bookmark_border_rounded,
                          title: 'Địa điểm hiển thị',
                          subtitle: savedPlaceSubtitle,
                          active: hasSavedPlaceActive,
                          onTap: () {
                            _closeQuickTools();
                            _openSavedPlacesQuickPicker();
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

  Widget _buildQuickScaleControl(
    FulookColors colors,
    SettingsModel settings,
  ) {
    final scaleVal = settings.fontScalePercent.clamp(60.0, 180.0);
    final scalePct = scaleVal.round();

    void applyScale(double next) {
      final clamped = next.clamp(60.0, 180.0);
      HapticFeedback.selectionClick();
      SettingsController.instance.updateSettings(fontScalePercent: clamped);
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
              'Cỡ tem',
              style: TextStyle(
                color: colors.ink2,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: colors.skyTint,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '$scalePct%',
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
              enabled: scaleVal > 60.0,
              onTap: () => applyScale((scaleVal - 5.0).roundToDouble()),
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
                  min: 60,
                  max: 180,
                  divisions: 24,
                  value: scaleVal,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    SettingsController.instance.updateSettings(
                      fontScalePercent: v,
                    );
                  },
                ),
              ),
            ),
            stepButton(
              icon: Icons.add_rounded,
              enabled: scaleVal < 180.0,
              onTap: () => applyScale((scaleVal + 5.0).roundToDouble()),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildQuickLogoScaleControl(
    FulookColors colors,
    SettingsModel settings,
  ) {
    final logoVal = settings.logoSizePercent.clamp(40.0, 300.0);
    final logoPct = logoVal.round();

    void applyLogoScale(double next) {
      final clamped = next.clamp(40.0, 300.0);
      HapticFeedback.selectionClick();
      SettingsController.instance.updateSettings(logoSizePercent: clamped);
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
              'Cỡ logo',
              style: TextStyle(
                color: colors.ink2,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: colors.skyTint,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '$logoPct%',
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
              enabled: logoVal > 40.0,
              onTap: () => applyLogoScale((logoVal - 10.0).roundToDouble()),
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
                  min: 40,
                  max: 300,
                  divisions: 26,
                  value: logoVal,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    SettingsController.instance.updateSettings(
                      logoSizePercent: v.roundToDouble(),
                    );
                  },
                ),
              ),
            ),
            stepButton(
              icon: Icons.add_rounded,
              enabled: logoVal < 300.0,
              onTap: () => applyLogoScale((logoVal + 10.0).roundToDouble()),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildFilterPickerBar(SettingsModel settings) {
    return Center(
      child: Container(
        key: const ValueKey('filter_picker_bar'),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 7),
        decoration: BoxDecoration(
          color: const Color(0xD90B1120),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.16),
            width: 0.9,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.42),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int i = 0; i < CameraFilterPreset.values.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                _buildFilterSwatchItem(
                  preset: CameraFilterPreset.values[i],
                  selected:
                      settings.colorFilter == CameraFilterPreset.values[i],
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
  }) {
    final matrix = preset.colorMatrix;
    Widget preview = const CustomPaint(
      painter: _FilterSampleThumbPainter(),
    );
    if (matrix != null) {
      preview = ColorFiltered(
        colorFilter: ColorFilter.matrix(matrix),
        child: preview,
      );
    }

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
              width: selected ? 44 : 40,
              height: selected ? 44 : 40,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: selected
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.22),
                  width: selected ? 2.0 : 1.0,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9.5),
                child: SizedBox.expand(child: preview),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              preset.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: selected
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.72),
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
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
            double nextTopY = safeTopInVf;
            final double? compareTopY = showCompareControls ? nextTopY : null;
            if (showCompareControls) nextTopY += 46.0;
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
            final double centerBannerEndY = nextTopY;
            final double? compassTopY =
                settings.showCompassHud ? nextTopY : null;
            if (compassTopY != null) nextTopY += 34.0;
            final double toastTopY = nextTopY;

            return Stack(
              fit: StackFit.expand,
              children: [
                _buildLiveCameraFeed(colors, vfSize, geo.isLandscape),
                if (_selfieFillLight && _isFrontCameraActive)
                  _buildSelfieFillLightOverlay(),
                if (_ghostEnabled || _cameraMode == CameraMode.compare)
                  _buildGhostOverlayImage(colors, vfSize, geo),
                if (settings.gridType == GridOverlayType.thirds)
                  const IgnorePointer(
                    child: CustomPaint(painter: _RuleOfThirdsGridPainter()),
                  )
                else if (settings.gridType == GridOverlayType.crosshair)
                  const IgnorePointer(
                    child: CustomPaint(painter: _CrosshairGridPainter()),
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
                    topBannerEndY: centerBannerEndY > safeTopInVf
                        ? centerBannerEndY
                        : null,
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
                    left: safeSideLeft,
                    right: safeSideRight,
                    child: _buildCompareControlBar(
                      colors,
                      math.max(120.0, vfSize.width - safeSideLeft - safeSideRight),
                    ),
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
                    top: toastTopY + (_microToastMessage != null ? 38.0 : 0.0),
                    left: safeSideLeft + 10,
                    right: safeSideRight + 10,
                    child: IgnorePointer(
                      child: Center(
                        child: AnimatedOpacity(
                          opacity: (_isPinchZooming ||
                                  _isDraggingZoomDial ||
                                  _zoomGlideAnim.isAnimating)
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
        final usingGps =
            !settings.useCustomAddress && settings.activeSavedPlaceId == null;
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
                          'Địa điểm đã lưu',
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
                        useCustomAddress: false,
                        clearActiveSavedPlaceId: true,
                      );
                      if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                      if (mounted) {
                        _showMicroToast('Đã chuyển về GPS trực tiếp');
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
                              'Dùng GPS trực tiếp',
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
    final active = settings.activeSavedPlaceId == place.id ||
        (settings.useCustomAddress &&
            settings.customAddress.trim() == place.address.trim() &&
            place.address.trim().isNotEmpty);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        HapticFeedback.selectionClick();
        await SettingsController.instance.updateSettings(
          showAddress: true,
          useCustomAddress: true,
          customAddress: place.address,
          activeSavedPlaceId: place.id,
        );
        if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
        if (mounted) {
          _showMicroToast('Địa điểm: ${place.name}');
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

  Widget _hudPill({required Widget child}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6.5),
        decoration: BoxDecoration(
          color: const Color(0xCC0F172A),
          borderRadius: BorderRadius.circular(18),
        ),
        child: child,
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
        child: Center(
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
                  clipper: _SplitLeftClipper(_compareSplitFraction),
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
              color: const Color(0xCC0F172A),
              shape: BoxShape.circle,
              border: Border.all(color: colors.sky, width: 1.8),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 6,
                ),
              ],
            ),
            child: Icon(
              Icons.compare_arrows_rounded,
              size: 18,
              color: colors.sky,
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

  Widget _buildCompareControlBar(FulookColors colors, double vfWidth) {
    final compact = vfWidth < 260;
    final sliderVal = _compareSplitMode
        ? _compareSplitFraction.clamp(0.08, 0.92)
        : _ghostOpacity.clamp(0.15, 0.75);
    return Container(
      height: 40,
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8),
      decoration: BoxDecoration(
        color: const Color(0xCC0F172A),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _compareModeChip(
                  colors: colors,
                  label: 'Mờ',
                  active: !_compareSplitMode,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _compareSplitMode = false);
                  },
                ),
                _compareModeChip(
                  colors: colors,
                  label: compact ? 'Đôi' : 'Chia đôi',
                  active: _compareSplitMode,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _compareSplitMode = true);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                activeTrackColor: colors.sky,
                inactiveTrackColor: Colors.white.withValues(alpha: 0.24),
                thumbColor: Colors.white,
                showValueIndicator: ShowValueIndicator.never,
                thumbShape:
                    const RoundSliderThumbShape(enabledThumbRadius: 6.5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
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
                style: TextStyle(
                  color: colors.sky,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          const SizedBox(width: 4),
          GestureDetector(
            onTap: _exitCompareMode,
            behavior: HitTestBehavior.opaque,
            child: const SizedBox(
              width: 26,
              height: 26,
              child: Icon(Icons.close_rounded, size: 17, color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }

  Widget _compareModeChip({
    required FulookColors colors,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: _snapDur,
        curve: _snapCurve,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: active ? colors.skyDeep : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.white : Colors.white70,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _buildHorizonSpiritLevel(
    FulookColors colors,
    _CameraGeometry geo,
  ) {
    final rawRoll = _levelReading.rollDegrees.clamp(-45.0, 45.0);
    final isLevel = _levelReading.isLevel;
    final snappedRoll = (isLevel && rawRoll.abs() < 0.35) ? 0.0 : rawRoll;
    final isNearLevel = snappedRoll.abs() <= 8.0;
    final barColor = isLevel
        ? Colors.white
        : (isNearLevel
            ? Colors.white.withValues(alpha: 0.90)
            : Colors.white.withValues(alpha: 0.50));
    final refColor = isLevel
        ? Colors.white.withValues(alpha: 0.72)
        : Colors.white.withValues(alpha: 0.30);

    return Positioned(
      top: geo.vfInsetTop,
      bottom: geo.vfInsetBottom,
      left: geo.vfInsetLeft,
      right: geo.vfInsetRight,
      child: IgnorePointer(
        child: Center(
          child: AnimatedScale(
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
                        painter: _HorizonSpiritLevelPainter(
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
                          ? Container(
                              margin: const EdgeInsets.only(top: 2),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0x660F172A),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                degText,
                                style: TextStyle(
                                  color: isLevel
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.88),
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            )
                          : const SizedBox(height: 17),
                    ),
                  ],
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
    _CameraGeometry geo, {
    double? topBannerEndY,
  }) {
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

    final topClearance =
        topBannerEndY != null ? math.max(insetTop, topBannerEndY) : insetTop;
    final top = isTop ? topClearance : null;
    final bottom = isTop ? null : insetBottom;
    final left = isLeft ? insetLeft : null;
    final right = isLeft ? null : insetRight;
    final availW = math.max(80.0, vfSize.width - insetLeft - insetRight);
    final availH = math.max(
      40.0,
      vfSize.height - (top ?? insetTop) - (bottom ?? insetBottom),
    );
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
                      env: _currentEnv,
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
                    painter: _FocusReticlePainter(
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
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOutCubic,
                        width: 26,
                        height: sliderH,
                        decoration: BoxDecoration(
                          color: (evAdjusted || _isDraggingEv)
                              ? Colors.black.withValues(alpha: 0.34)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(13),
                          border: (evAdjusted || _isDraggingEv)
                              ? Border.all(
                                  color: Colors.white.withValues(alpha: 0.16),
                                  width: 0.8,
                                )
                              : null,
                        ),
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
                        child: Container(
                          margin: const EdgeInsets.only(top: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.56),
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: reticleColor.withValues(alpha: 0.28),
                              width: 0.8,
                            ),
                          ),
                          child: Text(
                            '${_evValue >= 0 ? '+' : ''}${_evValue.toStringAsFixed(1)} EV',
                            style: TextStyle(
                              color: reticleColor,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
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
            ? const SizedBox.shrink(key: ValueKey('compact_zoom_stops_empty'))
            : Stack(
                key: const ValueKey('compact_zoom_stops'),
                alignment: Alignment.center,
                children: [
                  GestureDetector(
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
                                turns: _isBottomQuickMenuOpen ? 0.5 : 0.0,
                                duration: _snapDur,
                                curve: _snapCurve,
                                child: Icon(
                                  Icons.keyboard_arrow_up_rounded,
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
              ),
      ),
    );
  }

  Widget _buildBottomQuickActionsBar(
    FulookColors colors,
    SettingsModel settings,
    _CameraGeometry geo,
  ) {
    Widget quickItem({
      required IconData icon,
      required String label,
      required bool active,
      required VoidCallback onTap,
    }) {
      return _TactilePressScale(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: active
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: active ? const Color(0xFF0B1120) : Colors.white,
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: active ? const Color(0xFF0B1120) : Colors.white,
                    fontSize: 10,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ],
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

    return Center(
      child: Container(
        key: const ValueKey('bottom_quick_menu_panel'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xD90B1120),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.16),
            width: 0.9,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.42),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              quickItem(
                icon: _isAeAfLocked ? Icons.lock_rounded : Icons.lock_open_rounded,
                label: 'Khóa nét',
                active: _isAeAfLocked,
                onTap: () => _toggleQuickAeAfLock(
                  geo.vfRect.size,
                  geo.isLandscape,
                  closeQuickTools: false,
                ),
              ),
              const SizedBox(width: 6),
              quickItem(
                icon: settings.gridType == GridOverlayType.crosshair
                    ? Icons.center_focus_weak_rounded
                    : Icons.grid_3x3_rounded,
                label: settings.gridType == GridOverlayType.none
                    ? 'Lưới'
                    : settings.gridType.displayName,
                active: settings.gridType != GridOverlayType.none,
                onTap: () => _setGridType(nextGrid),
              ),
              const SizedBox(width: 6),
              quickItem(
                icon: Icons.timer_outlined,
                label: settings.timerSeconds == 0
                    ? 'Hẹn giờ'
                    : '${settings.timerSeconds}s',
                active: settings.timerSeconds > 0,
                onTap: () => _setTimerSeconds(nextTimer),
              ),
              const SizedBox(width: 6),
              quickItem(
                icon: settings.showWatermark
                    ? Icons.location_on_outlined
                    : Icons.location_off_outlined,
                label: 'Tem GPS',
                active: settings.showWatermark,
                onTap: _toggleWatermark,
              ),
              const SizedBox(width: 6),
              quickItem(
                icon: Icons.explore_outlined,
                label: 'La bàn',
                active: settings.showCompassHud,
                onTap: () {
                  HapticFeedback.selectionClick();
                  final next = !settings.showCompassHud;
                  SettingsController.instance.updateSettings(
                    showCompassHud: next,
                  );
                  _showMicroToast(next ? 'La bàn nổi: Bật' : 'La bàn nổi: Tắt');
                },
              ),
              const SizedBox(width: 6),
              quickItem(
                icon: Icons.style_outlined,
                label: 'Mẫu tem',
                active: false,
                onTap: () {
                  _closeBottomQuickMenu();
                  _openStampStudio(initialTab: 2);
                },
              ),
              const SizedBox(width: 6),
              quickItem(
                icon: Icons.satellite_alt_rounded,
                label: 'Thực địa',
                active: false,
                onTap: () {
                  _closeBottomQuickMenu();
                  _openOfflineHub();
                },
              ),
            ],
          ),
        ),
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
    FulookColors colors,
    _CameraGeometry geo,
  ) {
    final focalMm = (_baseFocalMm * _currentZoomLevel).round();
    final overlayT = geo.anyOverT.clamp(0.0, 1.0);
    final readoutInk = Color.lerp(
      colors.isDark ? Colors.white : colors.ink,
      Colors.white,
      overlayT,
    )!;
    final subColor = readoutInk.withValues(alpha: 0.65);
    final availW = geo.isLandscape
        ? math.max(220.0, geo.rightChromeStart - geo.leftChromeEnd - 16.0)
        : math.max(220.0, geo.screenW - 20.0);
    final dialW = math.min(332.0, availW);
    final dialH =
        geo.isLandscape ? 74.0 : (geo.screenH < 620 ? 82.0 : 90.0);
    final bandThickness = geo.isLandscape ? 42.0 : 48.0;
    final wheelTopY = geo.isLandscape
        ? (geo.screenH - geo.safeBottom - 4.0 - dialH)
        : (geo.bottomChromeStart - (dialH - geo.zoomRowH));
    final wheelOverVf = geo.vfRect.bottom > (wheelTopY + 24.0);
    final wheelInk = (wheelOverVf || overlayT > 0.5 || colors.isDark)
        ? Colors.white
        : colors.ink;
    final stops = _getQuickZoomStops();
    final List<Shadow>? textShadows = overlayT > 0.25
        ? const [
            Shadow(
              color: Color(0x99000000),
              blurRadius: 8,
              offset: Offset(0, 1),
            ),
          ]
        : null;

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
          height: dialH,
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              Positioned.fill(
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
                    painter: _ArcZoomWheelPainter(
                      currentZoom: _currentZoomLevel,
                      minZoom: _dialMinZoom,
                      maxZoom: _dialMaxZoom,
                      bandThickness: bandThickness,
                      anchorStops: stops,
                      domeColor: Colors.transparent,
                      rimColor: Colors.transparent,
                      majorTickColor: wheelInk.withValues(alpha: 0.90),
                      minorTickColor: wheelInk.withValues(alpha: 0.38),
                      needleColor: wheelInk,
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: 2.0,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    _zoomCollapseTimer?.cancel();
                    setState(() => _isZoomDialExpanded = false);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${_currentZoomLevel.toStringAsFixed(1)}×',
                          style: TextStyle(
                            color: readoutInk,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            shadows: textShadows,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(
                          ' · ${focalMm}mm',
                          style: TextStyle(
                            color: subColor,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            shadows: textShadows,
                            fontFeatures: const [FontFeature.tabularFigures()],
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
      ),
    );
  }

  Widget _buildModeSwitcherRow(
    FulookColors colors, {
    required double height,
    double overlayT = 0.0,
  }) {
    final t = overlayT.clamp(0.0, 1.0);
    const tabs = <(CameraMode, String)>[
      (CameraMode.photo, 'ẢNH'),
      (CameraMode.video, 'VIDEO'),
      (CameraMode.compare, 'TRƯỚC-SAU'),
    ];
    final activeIndex = tabs.indexWhere((tab) => tab.$1 == _cameraMode);
    const double trackW = 276.0;
    const double itemW = trackW / 3.0;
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
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: AnimatedOpacity(
              opacity: _isRecordingVideo ? 0.45 : 1.0,
              duration: _snapDur,
              child: SizedBox(
                width: trackW,
                height: math.max(24.0, height - 2.0),
                child: Stack(
                  children: [
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      left: activeIndex * itemW + (itemW - 18.0) / 2.0,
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
                      children: List.generate(tabs.length, (i) {
                        final (mode, label) = tabs[i];
                        final selected = i == activeIndex;
                        return Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _isRecordingVideo
                                ? null
                                : () => _switchCameraMode(mode),
                            child: _TactilePressScale(
                              enabled: !_isRecordingVideo,
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 4.0),
                                child: Center(
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    style: TextStyle(
                                      color: selected ? activeInk : inactiveInk,
                                      fontSize: 11.5,
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      letterSpacing: 0.9,
                                      shadows: textShadows,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ],
                ),
              ),
            ),
          ),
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
    return GestureDetector(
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
                      child: _hasValidThumbnail && _latestThumbnailPath != null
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
                          : Icon(
                              Icons.photo_library_outlined,
                              color: placeholderIconColor,
                              size: 22,
                            ),
                    ),
                  ),
                  if (_mediaCount > 0)
                    Positioned(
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
                            _mediaCount > 99 ? '99+' : '$_mediaCount',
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
      (CameraMode.photo, 'ẢNH'),
      (CameraMode.video, 'VID'),
      (CameraMode.compare, 'SO'),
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

// =============================================================================
// CustomClipper & CustomPainters
// =============================================================================

class _SplitLeftClipper extends CustomClipper<Rect> {
  final double fraction;
  const _SplitLeftClipper(this.fraction);

  @override
  Rect getClip(Size size) => Rect.fromLTWH(
        0,
        0,
        (size.width * fraction).clamp(0.0, size.width),
        size.height,
      );

  @override
  bool shouldReclip(covariant _SplitLeftClipper old) =>
      old.fraction != fraction;
}

class _FlashIconPainter extends CustomPainter {
  final FlashMode mode;
  final Color color;
  final Color badgeColor;
  const _FlashIconPainter({
    required this.mode,
    required this.color,
    required this.badgeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final cx = size.width * 0.44;
    final h = size.height;
    final bolt = Path()
      ..moveTo(cx + 1.5, h * 0.12)
      ..lineTo(cx - 5.0, h * 0.54)
      ..lineTo(cx + 0.4, h * 0.54)
      ..lineTo(cx - 1.5, h * 0.90)
      ..lineTo(cx + 5.2, h * 0.44)
      ..lineTo(cx - 0.2, h * 0.44)
      ..close();

    if (mode == FlashMode.always || mode == FlashMode.torch) {
      canvas.drawPath(bolt, Paint()..color = color.withValues(alpha: 0.22));
    }
    canvas.drawPath(bolt, stroke);

    if (mode == FlashMode.off) {
      canvas.drawLine(
        Offset(cx - 7.5, h * 0.16),
        Offset(cx + 7.5, h * 0.86),
        stroke,
      );
    } else if (mode == FlashMode.auto) {
      final tp = TextPainter(
        text: TextSpan(
          text: 'A',
          style: TextStyle(
            color: badgeColor,
            fontSize: 8.5,
            fontWeight: FontWeight.w800,
            height: 1.0,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(size.width - tp.width - 1, h * 0.56));
      tp.dispose();
    } else {
      canvas.drawCircle(
        Offset(size.width - 4.5, h * 0.24),
        2.4,
        Paint()..color = badgeColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FlashIconPainter old) =>
      old.mode != mode || old.color != color || old.badgeColor != badgeColor;
}

class _RuleOfThirdsGridPainter extends CustomPainter {
  const _RuleOfThirdsGridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white.withValues(alpha: 0.38)
      ..strokeWidth = 0.5;
    canvas.drawLine(
      Offset(size.width / 3, 0),
      Offset(size.width / 3, size.height),
      p,
    );
    canvas.drawLine(
      Offset(size.width * 2 / 3, 0),
      Offset(size.width * 2 / 3, size.height),
      p,
    );
    canvas.drawLine(
      Offset(0, size.height / 3),
      Offset(size.width, size.height / 3),
      p,
    );
    canvas.drawLine(
      Offset(0, size.height * 2 / 3),
      Offset(size.width, size.height * 2 / 3),
      p,
    );
  }

  @override
  bool shouldRepaint(covariant _RuleOfThirdsGridPainter old) => false;
}

class _CrosshairGridPainter extends CustomPainter {
  const _CrosshairGridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2.0;
    final cy = size.height / 2.0;

    final diagPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.16)
      ..strokeWidth = 0.5;
    canvas.drawLine(Offset.zero, Offset(size.width, size.height), diagPaint);
    canvas.drawLine(Offset(size.width, 0), Offset(0, size.height), diagPaint);

    final axisPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.28)
      ..strokeWidth = 0.6;
    canvas.drawLine(Offset(cx, 0), Offset(cx, size.height), axisPaint);
    canvas.drawLine(Offset(0, cy), Offset(size.width, cy), axisPaint);

    final reticlePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.62)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(Offset(cx, cy), 16.0, reticlePaint);
    canvas.drawLine(Offset(cx - 22.0, cy), Offset(cx - 8.0, cy), reticlePaint);
    canvas.drawLine(Offset(cx + 8.0, cy), Offset(cx + 22.0, cy), reticlePaint);
    canvas.drawLine(Offset(cx, cy - 22.0), Offset(cx, cy - 8.0), reticlePaint);
    canvas.drawLine(Offset(cx, cy + 8.0), Offset(cx, cy + 22.0), reticlePaint);
    canvas.drawCircle(
      Offset(cx, cy),
      1.8,
      Paint()..color = Colors.white.withValues(alpha: 0.78),
    );
  }

  @override
  bool shouldRepaint(covariant _CrosshairGridPainter old) => false;
}

class _HorizonSpiritLevelPainter extends CustomPainter {
  final double rollRadians;
  final bool isLevel;
  final Color barColor;
  final Color referenceColor;
  const _HorizonSpiritLevelPainter({
    required this.rollRadians,
    required this.isLevel,
    required this.barColor,
    required this.referenceColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2.0;
    final ref = Paint()
      ..color = referenceColor
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(6, cy), Offset(21, cy), ref);
    canvas.drawLine(
      Offset(size.width - 21, cy),
      Offset(size.width - 6, cy),
      ref,
    );
    canvas.save();
    canvas.translate(size.width / 2.0, cy);
    canvas.rotate(rollRadians);
    if (isLevel) {
      canvas.drawLine(
        const Offset(-23, 0),
        const Offset(23, 0),
        Paint()
          ..color = barColor.withValues(alpha: 0.28)
          ..strokeWidth = 5.0
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2),
      );
    }
    canvas.drawLine(
      const Offset(-21, 0),
      const Offset(21, 0),
      Paint()
        ..color = barColor
        ..strokeWidth = isLevel ? 2.0 : 1.4
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      Offset.zero,
      isLevel ? 2.2 : 1.5,
      Paint()..color = barColor,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _HorizonSpiritLevelPainter old) =>
      old.rollRadians != rollRadians ||
      old.isLevel != isLevel ||
      old.barColor != barColor ||
      old.referenceColor != referenceColor;
}

class _FocusReticlePainter extends CustomPainter {
  final Color color;
  final bool isLocked;
  const _FocusReticlePainter(this.color, {this.isLocked = false});

  @override
  void paint(Canvas canvas, Size size) {
    const leg = 12.0;
    const r = 6.0;
    const pad = 2.5;
    final w = size.width;
    final h = size.height;

    final path = Path()
      // Top-left rounded bracket
      ..moveTo(pad, pad + r + leg)
      ..lineTo(pad, pad + r)
      ..quadraticBezierTo(pad, pad, pad + r, pad)
      ..lineTo(pad + r + leg, pad)
      // Top-right rounded bracket
      ..moveTo(w - pad - r - leg, pad)
      ..lineTo(w - pad - r, pad)
      ..quadraticBezierTo(w - pad, pad, w - pad, pad + r)
      ..lineTo(w - pad, pad + r + leg)
      // Bottom-right rounded bracket
      ..moveTo(w - pad, h - pad - r - leg)
      ..lineTo(w - pad, h - pad - r)
      ..quadraticBezierTo(w - pad, h - pad, w - pad - r, h - pad)
      ..lineTo(w - pad - r - leg, h - pad)
      // Bottom-left rounded bracket
      ..moveTo(pad + r + leg, h - pad)
      ..lineTo(pad + r, h - pad)
      ..quadraticBezierTo(pad, h - pad, pad, h - pad - r)
      ..lineTo(pad, h - pad - r - leg);

    // Subtle rangefinder center cross-ticks (top/bottom/left/right)
    final cx = w / 2.0;
    final cy = h / 2.0;
    path
      ..moveTo(cx, cy - 8.5)
      ..lineTo(cx, cy - 4.5)
      ..moveTo(cx, cy + 4.5)
      ..lineTo(cx, cy + 8.5)
      ..moveTo(cx - 8.5, cy)
      ..lineTo(cx - 4.5, cy)
      ..moveTo(cx + 4.5, cy)
      ..lineTo(cx + 8.5, cy);

    // Soft ambient shadow instead of heavy black outline
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.8),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: 0.96)
        ..style = PaintingStyle.stroke
        ..strokeWidth = isLocked ? 2.0 : 1.65
        ..strokeCap = StrokeCap.round,
    );

    if (isLocked) {
      canvas.drawCircle(
        Offset(cx, cy),
        12.0,
        Paint()
          ..color = color.withValues(alpha: 0.28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    canvas.drawCircle(
      Offset(cx, cy),
      isLocked ? 2.2 : 1.6,
      Paint()..color = color.withValues(alpha: 0.95),
    );
  }

  @override
  bool shouldRepaint(covariant _FocusReticlePainter old) =>
      old.color != color || old.isLocked != isLocked;
}

class _ArcZoomWheelPainter extends CustomPainter {
  final double currentZoom;
  final double minZoom;
  final double maxZoom;
  final double bandThickness;
  final List<double> anchorStops;
  final Color domeColor;
  final Color rimColor;
  final Color majorTickColor;
  final Color minorTickColor;
  final Color needleColor;

  const _ArcZoomWheelPainter({
    required this.currentZoom,
    required this.minZoom,
    required this.maxZoom,
    required this.bandThickness,
    required this.anchorStops,
    required this.domeColor,
    required this.rimColor,
    required this.majorTickColor,
    required this.minorTickColor,
    required this.needleColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (maxZoom <= minZoom + 0.01 || size.width <= 20 || size.height <= 20) {
      return;
    }

    const double topPad = 12.0;
    final double halfChord = size.width * 0.47;
    final double rise = math.min(bandThickness * 0.68, size.height * 0.42);
    final double radius =
        (halfChord * halfChord + rise * rise) / math.max(1.0, 2.0 * rise);
    final double innerRadius = math.max(30.0, radius - bandThickness);
    final Offset pivot = Offset(size.width / 2.0, topPad + radius);
    final double halfSpanAngle =
        math.asin((halfChord / radius).clamp(0.05, 0.96));

    final Rect outerRect = Rect.fromCircle(center: pivot, radius: radius);
    final Rect innerRect = Rect.fromCircle(center: pivot, radius: innerRadius);
    const double northAngle = -math.pi / 2.0;

    if (domeColor.a > 0.005) {
      // Optional dome backdrop if explicitly provided
      final Path bandPath = Path()
        ..arcTo(
          outerRect,
          northAngle - halfSpanAngle,
          halfSpanAngle * 2.0,
          true,
        )
        ..arcTo(
          innerRect,
          northAngle + halfSpanAngle,
          -halfSpanAngle * 2.0,
          false,
        )
        ..close();
      canvas.drawPath(bandPath, Paint()..color = domeColor);
    }
    if (rimColor.a > 0.005) {
      canvas.drawArc(
        outerRect,
        northAngle - halfSpanAngle,
        halfSpanAngle * 2.0,
        false,
        Paint()
          ..color = rimColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );
    }

    final double octaves =
        math.max(1.0, math.log(maxZoom / minZoom) / math.ln2);
    final double totalArcSpan = octaves * 0.28;
    final int totalTicks = math.max(24, (octaves * 24).round());
    final double denom = math.log(maxZoom / minZoom);
    final double currentU =
        (math.log(currentZoom.clamp(minZoom, maxZoom) / minZoom) / denom)
            .clamp(0.0, 1.0);

    final double rTickOuter = radius - 4.0;
    for (int i = 0; i <= totalTicks; i++) {
      final double u = i / totalTicks;
      final double theta = (u - currentU) * totalArcSpan;
      if (theta.abs() > halfSpanAngle * 0.94) continue;

      final double edgeFade =
          (1.0 - (theta.abs() / halfSpanAngle).clamp(0.0, 1.0));
      final double alphaScale = math.pow(edgeFade, 0.55).toDouble();
      final bool isMajor = i % 6 == 0;
      final double tickLen = isMajor ? 11.0 : 5.5;

      final double sinT = math.sin(theta);
      final double cosT = math.cos(theta);
      final Offset pOuter = Offset(
        pivot.dx + rTickOuter * sinT,
        pivot.dy - rTickOuter * cosT,
      );
      final Offset pInner = Offset(
        pivot.dx + (rTickOuter - tickLen) * sinT,
        pivot.dy - (rTickOuter - tickLen) * cosT,
      );
      canvas.drawLine(
        pOuter,
        pInner,
        Paint()
          ..color = (isMajor ? majorTickColor : minorTickColor)
              .withValues(alpha: (isMajor ? 0.9 : 0.48) * alphaScale)
          ..strokeWidth = isMajor ? 1.5 : 1.0
          ..strokeCap = StrokeCap.round,
      );
    }

    // Tangentially rotated zoom stops along the curved bezel
    final double labelRadius = radius - 26.5;
    for (final stop in anchorStops) {
      if (stop < minZoom - 0.01 || stop > maxZoom + 0.01) continue;
      final double u =
          (math.log(stop.clamp(minZoom, maxZoom) / minZoom) / denom)
              .clamp(0.0, 1.0);
      final double theta = (u - currentU) * totalArcSpan;
      if (theta.abs() > halfSpanAngle * 0.90) continue;

      final double edgeFade =
          (1.0 - (theta.abs() / halfSpanAngle).clamp(0.0, 1.0));
      final double alphaScale = math.pow(edgeFade, 0.55).toDouble();
      final double sinT = math.sin(theta);
      final double cosT = math.cos(theta);

      canvas.drawLine(
        Offset(pivot.dx + rTickOuter * sinT, pivot.dy - rTickOuter * cosT),
        Offset(
          pivot.dx + (rTickOuter - 14.0) * sinT,
          pivot.dy - (rTickOuter - 14.0) * cosT,
        ),
        Paint()
          ..color = majorTickColor.withValues(alpha: alphaScale)
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round,
      );

      final bool isWhole = (stop - stop.roundToDouble()).abs() < 0.05;
      final String text =
          isWhole ? '${stop.round()}×' : '${stop.toStringAsFixed(1)}×';
      final bool isAligned = (stop - currentZoom).abs() < 0.08;
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: (isAligned ? needleColor : majorTickColor)
                .withValues(alpha: (isAligned ? 1.0 : 0.80) * alphaScale),
            fontSize: 9.5,
            fontWeight: isAligned ? FontWeight.w800 : FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final Offset labelPos = Offset(
        pivot.dx + labelRadius * sinT,
        pivot.dy - labelRadius * cosT,
      );
      canvas.save();
      canvas.translate(labelPos.dx, labelPos.dy);
      canvas.rotate(theta);
      tp.paint(canvas, Offset(-tp.width / 2.0, -tp.height / 2.0));
      canvas.restore();
      tp.dispose();
    }

    // Center 12-o'clock indicator caret & needle
    final double cx = size.width / 2.0;
    final Path caret = Path()
      ..moveTo(cx, topPad - 2.0)
      ..lineTo(cx - 4.0, topPad - 7.5)
      ..lineTo(cx + 4.0, topPad - 7.5)
      ..close();
    canvas.drawPath(caret, Paint()..color = needleColor);
    canvas.drawLine(
      Offset(cx, topPad + 2.0),
      Offset(cx, topPad + 18.0),
      Paint()
        ..color = needleColor
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _ArcZoomWheelPainter old) =>
      old.currentZoom != currentZoom ||
      old.minZoom != minZoom ||
      old.maxZoom != maxZoom ||
      old.bandThickness != bandThickness ||
      !listEquals(old.anchorStops, anchorStops) ||
      old.domeColor != domeColor ||
      old.rimColor != rimColor ||
      old.majorTickColor != majorTickColor ||
      old.minorTickColor != minorTickColor ||
      old.needleColor != needleColor;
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
                          painter: _CompassDialPainter(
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
                        painter: _CompassDialPainter(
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

class _CompassDialPainter extends CustomPainter {
  final double unwrappedHeadingDeg;
  final bool hasHeading;
  final bool compact;
  final bool showWellBg;

  const _CompassDialPainter({
    required this.unwrappedHeadingDeg,
    required this.hasHeading,
    required this.compact,
    this.showWellBg = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double side = math.min(size.width, size.height);
    if (side <= 6) return;
    final Offset center = Offset(size.width / 2.0, size.height / 2.0);
    final double r = side / 2.0;
    final double dialRad = -unwrappedHeadingDeg * math.pi / 180.0;

    // 1. Matte dark compass well (subtle when frameless, rich when pill bg active)
    canvas.drawCircle(
      center,
      r - 0.5,
      Paint()
        ..color = showWellBg
            ? const Color(0xFF0A0F1A)
            : Color(compact ? 0x4D0A0F1A : 0x800A0F1A),
    );
    canvas.drawCircle(
      center,
      r - 0.75,
      Paint()
        ..color = Colors.white.withValues(alpha: compact ? 0.28 : 0.24)
        ..style = PaintingStyle.stroke
        ..strokeWidth = compact ? 1.0 : 1.2,
    );

    if (compact) {
      // Stationary 12-o'clock camera lubber notch
      canvas.drawLine(
        Offset(center.dx, center.dy - r + 1.0),
        Offset(center.dx, center.dy - r + 3.6),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round,
      );

      // Rotating ring + precision crimson/white magnetic needle
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(dialRad);

      final double rTick = r - 2.2;
      for (int i = 0; i < 12; i++) {
        final double a = i * (math.pi / 6.0);
        final bool isCard = i % 3 == 0;
        final bool isNorthTick = i == 0;
        final double len = isCard ? 2.4 : 1.3;
        final double sinA = math.sin(a);
        final double cosA = math.cos(a);
        canvas.drawLine(
          Offset(rTick * sinA, -rTick * cosA),
          Offset((rTick - len) * sinA, -(rTick - len) * cosA),
          Paint()
            ..color = isNorthTick
                ? const Color(0xFFEF4444)
                : Colors.white.withValues(alpha: isCard ? 0.85 : 0.35)
            ..strokeWidth = isCard ? 1.2 : 0.8
            ..strokeCap = StrokeCap.round,
        );
      }

      _drawDiamondNeedle(
        canvas,
        northLen: r * 0.62,
        southLen: r * 0.56,
        halfWidth: math.max(1.8, r * 0.21),
        muted: !hasHeading,
      );
      canvas.restore();
      return;
    }

    // Expanded liquid-card precision compass bezel
    canvas.drawCircle(
      center,
      r - 12.5,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.1)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );

    // Subtle stationary optical crosshair inside bezel
    final Paint crossPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.14)
      ..strokeWidth = 0.8;
    canvas.drawLine(
      Offset(center.dx - r * 0.26, center.dy),
      Offset(center.dx + r * 0.26, center.dy),
      crossPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - r * 0.26),
      Offset(center.dx, center.dy + r * 0.26),
      crossPaint,
    );

    // Rotating 360-degree rose, ticks & cardinal letters
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(dialRad);

    final double outerTickR = r - 3.0;
    for (int deg = 0; deg < 360; deg += 5) {
      final bool isMajor30 = deg % 30 == 0;
      final bool isMed15 = deg % 15 == 0;
      final bool isNorth = deg == 0;
      final double len = isMajor30 ? 7.5 : (isMed15 ? 4.8 : 2.6);
      final double a = deg * math.pi / 180.0;
      final double sinA = math.sin(a);
      final double cosA = math.cos(a);
      canvas.drawLine(
        Offset(outerTickR * sinA, -outerTickR * cosA),
        Offset((outerTickR - len) * sinA, -(outerTickR - len) * cosA),
        Paint()
          ..color = isNorth
              ? const Color(0xFFEF4444)
              : Colors.white.withValues(
                  alpha: isMajor30 ? 0.9 : (isMed15 ? 0.55 : 0.24),
                )
          ..strokeWidth = isMajor30 ? 1.4 : (isMed15 ? 1.0 : 0.75)
          ..strokeCap = StrokeCap.round,
      );
    }

    // Cardinal + intercardinal letters along rotating compass rose
    const cardinals = <(int, String, bool, bool)>[
      (0, 'N', true, true),
      (45, 'NE', false, false),
      (90, 'E', true, false),
      (135, 'SE', false, false),
      (180, 'S', true, false),
      (225, 'SW', false, false),
      (270, 'W', true, false),
      (315, 'NW', false, false),
    ];
    final double labelR = r - (r >= 48 ? 19.5 : 14.5);
    for (final (deg, glyph, isMain, isNorth) in cardinals) {
      final double a = deg * math.pi / 180.0;
      final Offset pos = Offset(labelR * math.sin(a), -labelR * math.cos(a));
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: glyph,
          style: TextStyle(
            color: isNorth
                ? const Color(0xFFEF4444)
                : Colors.white.withValues(alpha: isMain ? 0.94 : 0.48),
            fontSize: isMain ? (r >= 48 ? 10.5 : 8.5) : (r >= 48 ? 7.2 : 6.0),
            fontWeight: isMain ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(a);
      tp.paint(canvas, Offset(-tp.width / 2.0, -tp.height / 2.0));
      canvas.restore();
      tp.dispose();
    }

    _drawDiamondNeedle(
      canvas,
      northLen: r * 0.37,
      southLen: r * 0.34,
      halfWidth: math.max(3.0, r * 0.085),
      muted: !hasHeading,
    );
    canvas.restore();

    // Stationary 12-o'clock lubber triangle & forward bearing index line
    final Path lubber = Path()
      ..moveTo(center.dx, center.dy - r + 7.2)
      ..lineTo(center.dx - 4.0, center.dy - r + 0.8)
      ..lineTo(center.dx + 4.0, center.dy - r + 0.8)
      ..close();
    canvas.drawPath(
      lubber,
      Paint()..color = const Color(0xFFEF4444),
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - r + 7.2),
      Offset(center.dx, center.dy - r + 13.0),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.9)
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round,
    );
  }

  void _drawDiamondNeedle(
    Canvas canvas, {
    required double northLen,
    required double southLen,
    required double halfWidth,
    required bool muted,
  }) {
    final double alpha = muted ? 0.5 : 1.0;

    // North spearhead (left light bevel + right deep crimson bevel)
    final Path nLeft = Path()
      ..moveTo(0, -northLen)
      ..lineTo(-halfWidth, 0)
      ..lineTo(0, 0)
      ..close();
    final Path nRight = Path()
      ..moveTo(0, -northLen)
      ..lineTo(halfWidth, 0)
      ..lineTo(0, 0)
      ..close();
    canvas.drawPath(
      nLeft,
      Paint()..color = const Color(0xFFF87171).withValues(alpha: alpha),
    );
    canvas.drawPath(
      nRight,
      Paint()..color = const Color(0xFFDC2626).withValues(alpha: alpha),
    );

    // South counter-spearhead (left crisp silver + right slate bevel)
    final Path sLeft = Path()
      ..moveTo(0, southLen)
      ..lineTo(-halfWidth, 0)
      ..lineTo(0, 0)
      ..close();
    final Path sRight = Path()
      ..moveTo(0, southLen)
      ..lineTo(halfWidth, 0)
      ..lineTo(0, 0)
      ..close();
    canvas.drawPath(
      sLeft,
      Paint()..color = const Color(0xFFF8FAFC).withValues(alpha: alpha * 0.95),
    );
    canvas.drawPath(
      sRight,
      Paint()..color = const Color(0xFF94A3B8).withValues(alpha: alpha * 0.92),
    );

    // Machined center pivot cap
    canvas.drawCircle(
      Offset.zero,
      math.max(1.8, halfWidth * 0.62),
      Paint()..color = const Color(0xFFF8FAFC).withValues(alpha: 0.95),
    );
    canvas.drawCircle(
      Offset.zero,
      math.max(0.8, halfWidth * 0.26),
      Paint()..color = const Color(0xFF0F172A),
    );
  }

  @override
  bool shouldRepaint(covariant _CompassDialPainter old) =>
      old.unwrappedHeadingDeg != unwrappedHeadingDeg ||
      old.hasHeading != hasHeading ||
      old.compact != compact ||
      old.showWellBg != showWellBg;
}

class _FilterTriadIconPainter extends CustomPainter {
  final Color color;
  final bool active;

  const _FilterTriadIconPainter({
    required this.color,
    required this.active,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2.0;
    final cy = size.height / 2.0;
    final r = math.min(size.width, size.height) * 0.27;
    final dx = r * 0.78;
    final top = Offset(cx, cy - r * 0.56);
    final left = Offset(cx - dx, cy + r * 0.52);
    final right = Offset(cx + dx, cy + r * 0.52);

    if (active) {
      final fillPaint = Paint()..color = color.withValues(alpha: 0.24);
      canvas.drawCircle(top, r, fillPaint);
      canvas.drawCircle(left, r, fillPaint);
      canvas.drawCircle(right, r, fillPaint);
    }

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.55;
    canvas.drawCircle(top, r, stroke);
    canvas.drawCircle(left, r, stroke);
    canvas.drawCircle(right, r, stroke);
  }

  @override
  bool shouldRepaint(covariant _FilterTriadIconPainter old) =>
      old.color != color || old.active != active;
}

class _FilterSampleThumbPainter extends CustomPainter {
  const _FilterSampleThumbPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // Rich multi-tone outdoor architectural scene so color matrices differentiate cleanly
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF1D4ED8),
            Color(0xFF38BDF8),
            Color(0xFFFBBF24),
          ],
          stops: [0.0, 0.55, 1.0],
        ).createShader(rect),
    );

    // Warm sun orb
    canvas.drawCircle(
      Offset(size.width * 0.72, size.height * 0.28),
      size.width * 0.16,
      Paint()..color = const Color(0xFFFDE047),
    );

    // Emerald foliage ridge
    final ridge = Path()
      ..moveTo(0, size.height * 0.72)
      ..lineTo(size.width * 0.34, size.height * 0.44)
      ..lineTo(size.width * 0.68, size.height * 0.62)
      ..lineTo(size.width, size.height * 0.42)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(ridge, Paint()..color = const Color(0xFF15803D));

    // Terracotta foreground slab
    canvas.drawRect(
      Rect.fromLTWH(0, size.height * 0.76, size.width, size.height * 0.24),
      Paint()..color = const Color(0xFFB45309),
    );
  }

  @override
  bool shouldRepaint(covariant _FilterSampleThumbPainter old) => false;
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
