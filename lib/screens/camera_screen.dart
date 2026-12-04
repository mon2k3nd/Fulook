import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:fulook/models/settings_model.dart';
import 'package:fulook/screens/gallery_screen.dart';
import 'package:fulook/screens/settings_screen.dart';
import 'package:fulook/screens/stamp_studio_screen.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/services/watermark_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';

/// Operating mode for the camera: Photo, Video, or Before-After Ghost Compare.
enum CameraMode { photo, video, compare }

/// Main Camera screen for FULOOK Offline Pro.
///
/// Built to exact Soft Daylight 3-band layout fidelity:
/// - Band A: Ultra-clean 48px borderless Top Bar (Flash, Timer, Ratio, Stamp Studio, Settings)
/// - Band B: Edge-to-Edge Animated Viewfinder Stage (CameraPreview + 3D flip blur,
///   Ghost Overlay + frosted opacity bar, 3×3 Grid, Live Horizon Spirit Level,
///   Tap-to-Focus + Vertical EV Slider, 16-case Rotated Watermark strictly inside viewfinder)
/// - Band C: Separated Bottom Control Deck (60fps Precision Vernier Zoom Dial,
///   Mode Switcher with sliding sky dot, 88px Shutter Row with thumbnail badge & flip)
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  static const EventChannel _orientationChannel =
      EventChannel('com.fulook.fulook/orientation');
  static const MethodChannel _videoWatermarkChannel =
      MethodChannel('com.fulook.fulook/video_watermark');
  static const MethodChannel _audioChannel =
      MethodChannel('com.fulook.fulook/audio');

  static const Curve _kIosCurve = Cubic(0.22, 1.0, 0.36, 1.0);
  static const double _kWatermarkMargin = 14.0;
  static const double _kBaseFocalMm = 24.0;
  static const double _kEvMin = -1.5;
  static const double _kEvMax = 1.5;

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;
  bool get _isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  // Camera hardware state
  List<CameraDescription> _cameras = [];
  CameraController? _controller;
  int _selectedCameraIndex = 0;
  bool _isCameraInitialized = false;
  bool _isCameraBusy = false;
  bool _isInitializingCamera = false;
  bool _isAppPaused = false;
  bool _isDemoMode = false;
  String? _cameraErrorMessage;

  // Hardware tilt orientation (works even when Android Auto-Rotate is OFF)
  StreamSubscription<dynamic>? _orientationSub;
  int? _nativeQuarterTurns;
  DeviceOrientation? _lastReportedOrientation;
  double _animatedRotationTurns = 0.0;
  int _lastEffectiveQuarterTurns = 0;
  double _flipIconTurns = 0.0;

  // Mode & Ghost Compare state
  CameraMode _cameraMode = CameraMode.photo;
  bool _ghostEnabled = false;
  String? _ghostPhotoPath;
  double _ghostOpacity = 0.40;

  // Video recording & background watermark burn-in state
  bool _isRecordingVideo = false;
  int _activeVideoProcessingCount = 0;
  bool get _isProcessingVideo => _activeVideoProcessingCount > 0;
  int _recordingSeconds = 0;
  Timer? _recordingTimer;
  late AnimationController _recordingPulseAnimController;
  Position? _videoStartPosition;
  String? _videoStartAddress;
  double? _videoStartHeading;
  GnssSnapshot? _videoStartGnss;
  EnvironmentData? _videoStartEnv;
  DateTime? _videoStartTimestamp;
  SettingsModel? _videoStartSettings;
  double _videoStartZoom = 1.0;

  // Flash state (rear lenses only)
  FlashMode _currentFlashMode = FlashMode.off;

  bool get _hasFlash {
    if (_isDemoMode) return true;
    if (_cameras.isEmpty || _selectedCameraIndex >= _cameras.length) {
      return true;
    }
    return _cameras[_selectedCameraIndex].lensDirection ==
        CameraLensDirection.back;
  }

  // Tap-to-Focus + Vertical EV Exposure state
  Offset? _focusPoint;
  bool _showFocusEvOverlay = false;
  double _evValue = 0.0;
  double _minExposureOffset = -1.5;
  double _maxExposureOffset = 1.5;
  bool _isApplyingExposure = false;
  double? _pendingExposureOffset;
  Timer? _focusHideTimer;
  late AnimationController _focusAnimController;
  late Animation<double> _focusScaleAnim;

  // Shutter tactile, flash, flip, thumbnail pop, flying capture animations
  bool _isShutterPressed = false;
  bool _isCapturing = false;
  late AnimationController _shutterFlashAnimController;
  late Animation<double> _shutterFlashOpacityAnim;
  late AnimationController _switchAnimController;
  late AnimationController _thumbPopAnimController;
  late Animation<double> _thumbPopScaleAnim;
  late AnimationController _flyCaptureAnimController;
  String? _flyingCapturePath;

  // Micro-toast pill
  String? _microToastMessage;
  Timer? _toastTimer;
  late AnimationController _toastAnimController;

  // Latest media thumbnail & gallery count (async, zero sync I/O in build)
  String? _latestThumbnailPath;
  String? _latestPhotoOnlyPath;
  bool _hasValidThumbnail = false;
  int _mediaCount = 0;

  // Live clock timer for on-screen watermark preview
  Timer? _clockTimer;
  DateTime _currentTimestamp = DateTime.now();

  // Location, compass, GNSS, horizon level, and environment streams
  StreamSubscription<Position>? _positionSub;
  StreamSubscription<String?>? _addressSub;
  StreamSubscription<double?>? _headingSub;
  StreamSubscription<GnssSnapshot>? _gnssSub;
  StreamSubscription<LevelReading>? _levelSub;
  StreamSubscription<EnvironmentData>? _envSub;
  Position? _currentPosition;
  String? _currentAddress;
  double? _compassHeading;
  GnssSnapshot _currentGnss = const GnssSnapshot();
  LevelReading _levelReading = const LevelReading();
  EnvironmentData _currentEnv = const EnvironmentData();
  bool _wasHorizonLevel = false;

  // Precision Zoom & Vernier Dial state
  double _currentZoomLevel = 1.0;
  double _minZoomLevel = 1.0;
  double _maxZoomLevel = 1.0;
  double _baseScale = 1.0;
  bool _isZoomDialExpanded = false;
  bool _isDraggingZoomDial = false;
  bool _isSettingZoom = false;
  double? _pendingZoomTarget;
  int _lastVernierTickIndex = -1;
  DateTime _lastTickAudioTime = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _zoomCollapseTimer;
  int _activeGesturePointers = 0;

  // Self-timer countdown state
  int _countdownRemaining = 0;
  Timer? _countdownTimer;

  double get _dialMinZoom => _isDemoMode ? 0.5 : _minZoomLevel;
  double get _dialMaxZoom =>
      _isDemoMode ? 10.0 : math.min(_maxZoomLevel, 10.0);
  bool get _canZoom => _dialMaxZoom > _dialMinZoom + 0.05;

  bool get _supportsExposureOffset =>
      _isDemoMode || (_maxExposureOffset > _minExposureOffset + 0.05);
  double get _effectiveEvMin =>
      _isDemoMode ? _kEvMin : math.max(_kEvMin, _minExposureOffset);
  double get _effectiveEvMax =>
      _isDemoMode ? _kEvMax : math.min(_kEvMax, _maxExposureOffset);

  /// Raw physical sensor quarter turns (0=portraitUp, 1=landscapeLeft, 2=down, 3=landscapeRight).
  int get _rawSensorQuarterTurns {
    if (_nativeQuarterTurns != null) {
      return _nativeQuarterTurns!;
    }
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      switch (controller.value.deviceOrientation) {
        case DeviceOrientation.landscapeLeft:
          return 1;
        case DeviceOrientation.landscapeRight:
          return 3;
        case DeviceOrientation.portraitDown:
          return 2;
        case DeviceOrientation.portraitUp:
          return 0;
      }
    }
    return 0;
  }

  /// Effective quarter turns: 0 when OS window is already landscape (Web/tablet)
  /// so controls and watermarks are never double-rotated.
  int _effectiveQuarterTurnsFor(bool isWindowLandscape) {
    if (isWindowLandscape) return 0;
    return _rawSensorQuarterTurns;
  }

  /// Advance [_animatedRotationTurns] along the shortest angular arc.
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
    final devOrientation = _controller!.value.deviceOrientation;
    if (devOrientation != _lastReportedOrientation) {
      _lastReportedOrientation = devOrientation;
      if (_nativeQuarterTurns == null) {
        _updateTargetQuarterTurns(_rawSensorQuarterTurns);
        setState(() {});
      }
    }
  }

  Future<void> _lockPortraitOrientation() async {
    if (!_isMobile) return;
    try {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    } catch (_) {}
  }

  Future<void> _unlockAllOrientations() async {
    if (!_isMobile) return;
    try {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } catch (_) {}
  }

  Future<void> _playShutterAudio() async {
    if (!_isAndroid) return;
    if (!SettingsController.instance.settings.shutterSound) return;
    try {
      await _audioChannel.invokeMethod<void>('playShutter');
    } catch (_) {}
  }

  void _playTickAudio() {
    final now = DateTime.now();
    if (now.difference(_lastTickAudioTime).inMilliseconds < 36) return;
    _lastTickAudioTime = now;
    HapticFeedback.selectionClick();
    if (!_isAndroid) return;
    if (!SettingsController.instance.settings.shutterSound) return;
    unawaited(
      _audioChannel.invokeMethod<void>('playTick').catchError((_) {}),
    );
  }

  void _showMicroToast(String message) {
    _toastTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _microToastMessage = message;
    });
    _toastAnimController.forward(from: 0.0);
    _toastTimer = Timer(const Duration(milliseconds: 1850), () {
      if (!mounted) return;
      _toastAnimController.reverse().then((_) {
        if (mounted) {
          setState(() {
            _microToastMessage = null;
          });
        }
      });
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _lockPortraitOrientation();
    _initOrientationSensor();

    // Tap-to-focus pop animation
    _focusAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    _focusScaleAnim = Tween<double>(begin: 1.32, end: 1.0).animate(
      CurvedAnimation(parent: _focusAnimController, curve: Curves.easeOutCubic),
    );

    // Mechanical shutter flash animation
    _shutterFlashAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 170),
      value: 1.0,
    );
    _shutterFlashOpacityAnim = Tween<double>(begin: 0.72, end: 0.0).animate(
      CurvedAnimation(
        parent: _shutterFlashAnimController,
        curve: Curves.easeOutQuad,
      ),
    );

    // 3D blur/scale camera flip animation
    _switchAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );

    // Recording red dot pulse (started ONLY while actively recording video)
    _recordingPulseAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
      value: 1.0,
    );

    // Thumbnail pop-scale animation on capture
    _thumbPopAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
    _thumbPopScaleAnim = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 1.2)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 45,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.2, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 55,
      ),
    ]).animate(_thumbPopAnimController);

    // Flying capture preview card animation
    _flyCaptureAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _flyCaptureAnimController.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        _thumbPopAnimController.forward(from: 0.0);
        setState(() {
          _flyingCapturePath = null;
        });
      }
    });

    // Floating micro-toast fade/slide animation
    _toastAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );

    // Live 1-second clock for watermark preview
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {
          _currentTimestamp = DateTime.now();
        });
      }
    });

    _initServices();
    _initCameras();
    _loadMediaSummary();
  }

  void _initOrientationSensor() {
    if (!_isAndroid) return;
    try {
      _orientationSub = _orientationChannel.receiveBroadcastStream().listen(
        (dynamic event) {
          final int? parsed =
              event is int ? event : int.tryParse(event.toString());
          if (parsed == null || parsed < 0 || parsed > 3) return;
          if (_nativeQuarterTurns != parsed && mounted) {
            setState(() {
              _nativeQuarterTurns = parsed;
              _updateTargetQuarterTurns(parsed);
            });
          }
        },
        onError: (Object err) {
          debugPrint('Orientation EventChannel unavailable: $err');
        },
      );
    } catch (e) {
      debugPrint('Orientation EventChannel setup skipped: $e');
    }
  }

  void _initServices() {
    final loc = LocationService.instance;
    _currentPosition = loc.currentPosition;
    _currentAddress = loc.currentAddress;
    _compassHeading = loc.compassHeading;
    _currentGnss = loc.currentGnss;
    _levelReading = loc.currentLevel;
    _currentEnv = loc.currentEnvironment;

    _positionSub = loc.positionStream.listen((pos) {
      if (mounted) {
        setState(() => _currentPosition = pos);
      }
    });

    _addressSub = loc.addressStream.listen((addr) {
      if (mounted) {
        setState(() => _currentAddress = addr);
      }
    });

    _headingSub = loc.headingStream.listen((heading) {
      if (mounted) {
        setState(() => _compassHeading = heading);
      }
    });

    _gnssSub = loc.gnssStream.listen((snapshot) {
      if (mounted) {
        setState(() => _currentGnss = snapshot);
      }
    });

    _levelSub = loc.levelStream.listen((reading) {
      if (!mounted) return;
      final bool isNowLevel = reading.isLevel;
      if (isNowLevel &&
          !_wasHorizonLevel &&
          SettingsController.instance.settings.showLevel) {
        HapticFeedback.selectionClick();
        _wasHorizonLevel = true;
      } else if (reading.rollDegrees.abs() > 2.8) {
        _wasHorizonLevel = false;
      }
      setState(() => _levelReading = reading);
    });

    _envSub = loc.environmentStream.listen((env) {
      if (mounted) {
        setState(() => _currentEnv = env);
      }
    });

    // Activate hardware streams safely (no-op on Web/tests)
    loc.startGnssMonitoring();
    if (SettingsController.instance.settings.showLevel) {
      loc.startLevelMonitoring();
    }
    if (SettingsController.instance.settings.showSensorData) {
      loc.startEnvironmentMonitoring();
    }

    SettingsController.instance.addListener(_onSettingsChanged);
    if (!SettingsController.instance.isLoaded) {
      SettingsController.instance.load();
    }
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    final s = SettingsController.instance.settings;
    final loc = LocationService.instance;
    if (s.showLevel) {
      loc.startLevelMonitoring();
    } else {
      loc.stopLevelMonitoring();
    }
    if (s.showSensorData) {
      loc.startEnvironmentMonitoring();
    } else {
      loc.stopEnvironmentMonitoring();
    }
    setState(() {});
  }

  Future<void> _loadMediaSummary() async {
    if (kIsWeb) return;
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
      final validGhost = _ghostPhotoPath != null &&
          await File(_ghostPhotoPath!).exists();
      if (mounted) {
        setState(() {
          _mediaCount = files.length;
          _latestThumbnailPath = validThumb ? latestAny : null;
          _hasValidThumbnail = validThumb;
          _latestPhotoOnlyPath = validPhoto ? latestPhoto : null;
          if (!validGhost) {
            _ghostPhotoPath = null;
          }
        });
      }
    } catch (e) {
      debugPrint('Error loading media summary: $e');
    }
  }

  Future<void> _initCameras() async {
    try {
      if (!kIsWeb) {
        final cameraStatus = await Permission.camera.request();
        if (!cameraStatus.isGranted) {
          if (mounted) {
            setState(() {
              _cameraErrorMessage =
                  'Cần cấp quyền máy ảnh để xem trước và chụp ảnh hiện trường.';
            });
          }
          return;
        }
      }

      final cameras = await availableCameras();
      if (!mounted) return;

      if (cameras.isEmpty) {
        setState(() {
          _cameraErrorMessage = 'Không tìm thấy máy ảnh trên thiết bị này.';
        });
        return;
      }

      _cameras = cameras;
      final backIndex = cameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      _selectedCameraIndex = backIndex != -1 ? backIndex : 0;

      await _setupCameraController(_cameras[_selectedCameraIndex]);
    } catch (e) {
      debugPrint('Error initializing cameras: $e');
      if (mounted) {
        setState(() {
          _cameraErrorMessage = 'Không thể truy cập máy ảnh: $e';
        });
      }
    }
  }

  Future<void> _setupCameraController(
    CameraDescription cameraDescription, {
    bool? forceEnableAudio,
  }) async {
    if (_isInitializingCamera || _isAppPaused) return;
    _isInitializingCamera = true;
    _pendingZoomTarget = null;
    _isSettingZoom = false;
    _pendingExposureOffset = null;
    _isApplyingExposure = false;

    try {
      final prevController = _controller;
      _controller = null;
      if (mounted) {
        setState(() {
          _isCameraInitialized = false;
          _isCameraBusy = true;
        });
      }

      prevController?.removeListener(_onCameraControllerChanged);
      await prevController?.dispose();

      if (!mounted || _isAppPaused) return;

      bool enableAudio = false;
      if (!kIsWeb) {
        if (forceEnableAudio != null) {
          enableAudio = forceEnableAudio;
        } else {
          try {
            enableAudio = await Permission.microphone.isGranted;
          } catch (_) {
            enableAudio = false;
          }
        }
      }

      CameraController newController = CameraController(
        cameraDescription,
        ResolutionPreset.high,
        enableAudio: enableAudio,
      );

      try {
        await newController.initialize();
      } catch (e) {
        debugPrint('Camera init failed ($e), retrying medium/no-audio');
        await newController.dispose();
        newController = CameraController(
          cameraDescription,
          ResolutionPreset.medium,
          enableAudio: false,
        );
        await newController.initialize();
      }

      if (!mounted || _isAppPaused) {
        await newController.dispose();
        return;
      }

      newController.addListener(_onCameraControllerChanged);

      try {
        await newController.setFocusMode(FocusMode.auto);
      } catch (_) {}
      try {
        await newController.setExposureMode(ExposureMode.auto);
      } catch (_) {}

      // Query hardware EV exposure bounds (preserve 0.0 == 0.0 when unsupported)
      try {
        final minExp = await newController.getMinExposureOffset();
        final maxExp = await newController.getMaxExposureOffset();
        _minExposureOffset = minExp.isFinite ? minExp : 0.0;
        _maxExposureOffset = (maxExp.isFinite && maxExp >= _minExposureOffset)
            ? maxExp
            : _minExposureOffset;
        _evValue = 0.0;
        if (_maxExposureOffset > _minExposureOffset) {
          await newController.setExposureOffset(0.0);
        }
      } catch (_) {
        _minExposureOffset = 0.0;
        _maxExposureOffset = 0.0;
        _evValue = 0.0;
      }

      // Apply flash mode safely (front lenses lack LED flash)
      final bool isBackLens =
          cameraDescription.lensDirection == CameraLensDirection.back;
      if (isBackLens) {
        final effectiveFlash = _currentFlashMode == FlashMode.torch
            ? FlashMode.always
            : _currentFlashMode;
        try {
          await newController.setFlashMode(effectiveFlash);
        } catch (_) {}
      } else {
        try {
          await newController.setFlashMode(FlashMode.off);
        } catch (_) {}
      }

      // Query hardware zoom bounds and reset cleanly to 1.0x
      try {
        final minZ = await newController.getMinZoomLevel();
        final maxZ = await newController.getMaxZoomLevel();
        _minZoomLevel = minZ.isFinite && minZ > 0 ? minZ : 1.0;
        _maxZoomLevel =
            (maxZ.isFinite && maxZ > _minZoomLevel) ? maxZ : _minZoomLevel;
        _currentZoomLevel = 1.0.clamp(_minZoomLevel, _maxZoomLevel);
        try {
          await newController.setZoomLevel(_currentZoomLevel);
        } catch (_) {}
      } catch (_) {
        _minZoomLevel = 1.0;
        _maxZoomLevel = 1.0;
        _currentZoomLevel = 1.0;
      }

      if (!mounted) {
        newController.removeListener(_onCameraControllerChanged);
        await newController.dispose();
        return;
      }

      setState(() {
        _controller = newController;
        _isCameraInitialized = true;
        _isCameraBusy = false;
        _cameraErrorMessage = null;
      });
    } catch (e) {
      debugPrint('Error creating camera controller: $e');
      if (mounted) {
        setState(() {
          _controller = null;
          _isCameraInitialized = false;
          _isCameraBusy = false;
          _cameraErrorMessage = 'Không thể khởi tạo xem trước máy ảnh: $e';
        });
      }
    } finally {
      _isInitializingCamera = false;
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

  Future<void> _handleAppPaused() async {
    _isAppPaused = true;
    _pendingZoomTarget = null;
    _pendingExposureOffset = null;
    if (_countdownRemaining > 0) {
      _cancelCountdown();
    }
    if (_isRecordingVideo) {
      try {
        await _stopVideoRecording();
      } catch (e) {
        debugPrint('Error safely stopping video on app pause: $e');
      }
    }
    LocationService.instance.stopLevelMonitoring();
    LocationService.instance.stopEnvironmentMonitoring();

    final prevController = _controller;
    _controller = null;
    prevController?.removeListener(_onCameraControllerChanged);
    await prevController?.dispose();
    if (mounted) {
      setState(() {
        _isCameraInitialized = false;
      });
    }
  }

  Future<void> _handleAppResumed() async {
    _isAppPaused = false;
    final isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;
    if (isCurrentRoute) {
      _lockPortraitOrientation();
    }

    final loc = LocationService.instance;
    final settings = SettingsController.instance.settings;
    loc.startCompass();
    loc.startGnssMonitoring();
    if (settings.showLevel) loc.startLevelMonitoring();
    if (settings.showSensorData) loc.startEnvironmentMonitoring();
    loc.checkAndRequestPermission();

    if (!_isCameraInitialized || _controller == null) {
      if (_isInitializingCamera || _isDemoMode) return;
      if (!kIsWeb) {
        try {
          final status = await Permission.camera.status;
          if (!status.isGranted) return;
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _cameraErrorMessage = null;
        });
      }
      try {
        if (_cameras.isNotEmpty) {
          await _setupCameraController(_cameras[_selectedCameraIndex]);
        } else {
          await _initCameras();
        }
      } catch (e) {
        debugPrint('Error in _handleAppResumed camera restart: $e');
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unlockAllOrientations();
    _orientationSub?.cancel();
    _zoomCollapseTimer?.cancel();
    _focusHideTimer?.cancel();
    _recordingTimer?.cancel();
    _clockTimer?.cancel();
    _countdownTimer?.cancel();
    _toastTimer?.cancel();
    _positionSub?.cancel();
    _addressSub?.cancel();
    _headingSub?.cancel();
    _gnssSub?.cancel();
    _levelSub?.cancel();
    _envSub?.cancel();
    LocationService.instance.stopLevelMonitoring();
    LocationService.instance.stopEnvironmentMonitoring();
    _recordingPulseAnimController.dispose();
    _focusAnimController.dispose();
    _shutterFlashAnimController.dispose();
    _switchAnimController.dispose();
    _thumbPopAnimController.dispose();
    _flyCaptureAnimController.dispose();
    _toastAnimController.dispose();
    _controller?.removeListener(_onCameraControllerChanged);
    _controller?.dispose();
    SettingsController.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  /// Apply exact hardware capture orientation matching physical tilt before capture.
  Future<void> _applyCaptureOrientationLock() async {
    if (kIsWeb || _controller == null || !_isCameraInitialized) return;
    final size = MediaQuery.sizeOf(context);
    final isWindowLandscape = size.width > size.height;
    if (isWindowLandscape) {
      try {
        await _controller!.unlockCaptureOrientation();
      } catch (_) {}
      return;
    }

    final turns = _effectiveQuarterTurnsFor(false);
    final DeviceOrientation target;
    switch (turns) {
      case 1:
        target = DeviceOrientation.landscapeLeft;
        break;
      case 3:
        target = DeviceOrientation.landscapeRight;
        break;
      case 2:
        target = DeviceOrientation.portraitDown;
        break;
      default:
        target = DeviceOrientation.portraitUp;
        break;
    }

    try {
      await _controller!.lockCaptureOrientation(target);
    } catch (_) {}
  }

  // ===========================================================================
  // Top Chrome Actions: Flash, Timer, Ratio, Stamp Studio, Settings
  // ===========================================================================

  Future<void> _toggleFlash() async {
    if (!_hasFlash) {
      _showMicroToast('Camera trước không có đèn Flash');
      return;
    }
    HapticFeedback.selectionClick();

    final FlashMode nextMode;
    final String label;
    switch (_currentFlashMode) {
      case FlashMode.off:
        nextMode = FlashMode.auto;
        label = 'Flash: Tự động';
        break;
      case FlashMode.auto:
        nextMode = FlashMode.always;
        label = 'Flash: Bật';
        break;
      case FlashMode.always:
      case FlashMode.torch:
        nextMode = FlashMode.off;
        label = 'Flash: Tắt';
        break;
    }

    if (_isDemoMode) {
      setState(() => _currentFlashMode = nextMode);
      _showMicroToast(label);
      return;
    }

    if (_controller == null || !_isCameraInitialized) return;
    try {
      final hardwareMode = (_cameraMode == CameraMode.video &&
              _isRecordingVideo &&
              nextMode == FlashMode.always)
          ? FlashMode.torch
          : nextMode;
      await _controller!.setFlashMode(hardwareMode);
      if (mounted) {
        setState(() => _currentFlashMode = nextMode);
        _showMicroToast(label);
      }
    } catch (e) {
      debugPrint('Failed to set flash mode: $e');
    }
  }

  Future<void> _cycleTimer() async {
    if (_isRecordingVideo) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.selectionClick();

    final current = SettingsController.instance.settings.timerSeconds;
    final int next;
    if (current == 0) {
      next = 3;
    } else if (current == 3) {
      next = 5;
    } else if (current == 5) {
      next = 10;
    } else {
      next = 0;
    }

    await SettingsController.instance.updateSettings(timerSeconds: next);
    _showMicroToast(
      next == 0 ? 'Hẹn giờ chụp: Tắt' : 'Hẹn giờ chụp: $next giây',
    );
  }

  Future<void> _cycleAspectRatio() async {
    if (_isRecordingVideo) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.selectionClick();

    final current = SettingsController.instance.settings.aspectRatio;
    final CameraAspectRatio next;
    switch (current) {
      case CameraAspectRatio.ratio4_3:
        next = CameraAspectRatio.ratio16_9;
        break;
      case CameraAspectRatio.ratio16_9:
        next = CameraAspectRatio.ratio1_1;
        break;
      case CameraAspectRatio.ratio1_1:
      case CameraAspectRatio.ratioFull:
        next = CameraAspectRatio.ratio4_3;
        break;
    }

    await SettingsController.instance.updateSettings(aspectRatio: next);
    _showMicroToast('Tỷ lệ khung hình: ${next.displayName}');
  }

  void _toggleGhostOverlay() {
    if (_isRecordingVideo) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.selectionClick();
    setState(() {
      _ghostEnabled = !_ghostEnabled;
      if (_ghostEnabled) {
        _cameraMode = CameraMode.compare;
      } else if (_cameraMode == CameraMode.compare) {
        _cameraMode = CameraMode.photo;
      }
    });
    if (_ghostEnabled && _ghostPhotoPath == null && _latestPhotoOnlyPath == null) {
      _showMicroToast('Chụp 1 ảnh hoặc chọn từ Thư viện để đối chiếu');
    } else {
      _showMicroToast(
        _ghostEnabled
            ? 'Bật chế độ đối chiếu Trước – Sau'
            : 'Đã tắt lớp phủ đối chiếu',
      );
    }
  }

  Future<void> _switchCamera() async {
    if (_isDemoMode) {
      HapticFeedback.lightImpact();
      setState(() => _flipIconTurns += 0.5);
      _switchAnimController.forward(from: 0.0);
      _showMicroToast('Đổi ống kính (Demo)');
      return;
    }
    if (_cameras.length < 2 ||
        _isCameraBusy ||
        _isInitializingCamera ||
        _isRecordingVideo) {
      return;
    }
    HapticFeedback.lightImpact();

    if (_countdownRemaining > 0) {
      _cancelCountdown();
    }

    setState(() {
      _flipIconTurns += 0.5;
      _showFocusEvOverlay = false;
    });
    _switchAnimController.forward(from: 0.0);

    final nextIndex = (_selectedCameraIndex + 1) % _cameras.length;
    _selectedCameraIndex = nextIndex;
    await _setupCameraController(_cameras[nextIndex]);
  }

  // ===========================================================================
  // Navigation: Stamp Studio (Slide-Up Modal), Settings (Slide-Right), Gallery
  // ===========================================================================

  void _pauseCameraSensorsForRoute() {
    LocationService.instance.stopLevelMonitoring();
  }

  void _restoreCameraSensorsAfterRoute() {
    final loc = LocationService.instance;
    final s = SettingsController.instance.settings;
    loc.startCompass();
    loc.startGnssMonitoring();
    if (s.showLevel) {
      loc.startLevelMonitoring();
    } else {
      loc.stopLevelMonitoring();
    }
    if (s.showSensorData) {
      loc.startEnvironmentMonitoring();
    } else {
      loc.stopEnvironmentMonitoring();
    }
  }

  Future<void> _openStampStudio() async {
    if (_isRecordingVideo) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.lightImpact();

    final File? previewFile =
        _latestPhotoOnlyPath != null ? File(_latestPhotoOnlyPath!) : null;

    _pauseCameraSensorsForRoute();
    await _unlockAllOrientations();
    try {
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 340),
          reverseTransitionDuration: const Duration(milliseconds: 280),
          pageBuilder: (context, animation, secondaryAnimation) =>
              StampStudioScreen(previewPhotoFile: previewFile),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: _kIosCurve,
              reverseCurve: Curves.easeInCubic,
            );
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.0, 1.0),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            );
          },
        ),
      );
    } finally {
      if (mounted) {
        await _lockPortraitOrientation();
        await SettingsController.instance.load();
        _restoreCameraSensorsAfterRoute();
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _openSettings() async {
    if (_isRecordingVideo) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.lightImpact();

    _pauseCameraSensorsForRoute();
    await _unlockAllOrientations();
    try {
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 320),
          reverseTransitionDuration: const Duration(milliseconds: 260),
          pageBuilder: (context, animation, secondaryAnimation) =>
              const SettingsScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: _kIosCurve,
              reverseCurve: Curves.easeInCubic,
            );
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(1.0, 0.0),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            );
          },
        ),
      );
    } finally {
      if (mounted) {
        await _lockPortraitOrientation();
        await SettingsController.instance.load();
        _restoreCameraSensorsAfterRoute();
        await _loadMediaSummary();
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _openGallery() async {
    if (_isRecordingVideo) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.lightImpact();

    _pauseCameraSensorsForRoute();
    await _unlockAllOrientations();
    String? chosenGhostPath;
    try {
      if (!mounted) return;
      chosenGhostPath = await Navigator.of(context).push<String>(
        PageRouteBuilder<String>(
          transitionDuration: const Duration(milliseconds: 320),
          reverseTransitionDuration: const Duration(milliseconds: 260),
          pageBuilder: (context, animation, secondaryAnimation) =>
              const GalleryScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: _kIosCurve,
              reverseCurve: Curves.easeInCubic,
            );
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.0, 1.0),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            );
          },
        ),
      );
    } finally {
      if (mounted) {
        await _lockPortraitOrientation();
        _restoreCameraSensorsAfterRoute();
        await _loadMediaSummary();
        if (chosenGhostPath != null && chosenGhostPath.trim().isNotEmpty) {
          final exists = kIsWeb || await File(chosenGhostPath).exists();
          if (exists && mounted) {
            setState(() {
              _ghostPhotoPath = chosenGhostPath;
              _ghostEnabled = true;
              _cameraMode = CameraMode.compare;
            });
            _showMicroToast('Đã nạp ảnh đối chiếu Trước – Sau');
          }
        }
      }
    }
  }

  // ===========================================================================
  // Tap-to-Focus + Vertical EV Exposure Slider
  // ===========================================================================

  Size _resolvedPreviewSize(Size vfSize, bool isWindowLandscape) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return vfSize;
    }
    final previewSize = controller.value.previewSize;
    if (previewSize == null ||
        previewSize.width <= 0 ||
        previewSize.height <= 0) {
      return vfSize;
    }
    if (kIsWeb) {
      return previewSize;
    }
    if (isWindowLandscape) {
      return Size(
        math.max(previewSize.width, previewSize.height),
        math.min(previewSize.width, previewSize.height),
      );
    }
    return Size(
      math.min(previewSize.width, previewSize.height),
      math.max(previewSize.width, previewSize.height),
    );
  }

  void _scheduleFocusAutoHide() {
    _focusHideTimer?.cancel();
    _focusHideTimer = Timer(const Duration(milliseconds: 3200), () {
      if (mounted) {
        setState(() {
          _showFocusEvOverlay = false;
        });
      }
    });
  }

  Future<void> _handleViewfinderTap(
    TapUpDetails details,
    Size vfSize,
    bool isWindowLandscape,
  ) async {
    if (_countdownRemaining > 0) {
      _cancelCountdown();
      return;
    }

    final local = details.localPosition;
    final double clampedDx =
        local.dx.clamp(38.0, math.max(38.0, vfSize.width - 38.0)).toDouble();
    final double clampedDy =
        local.dy.clamp(58.0, math.max(58.0, vfSize.height - 58.0)).toDouble();

    HapticFeedback.selectionClick();
    setState(() {
      _focusPoint = Offset(clampedDx, clampedDy);
      _showFocusEvOverlay = true;
      _evValue = 0.0;
    });
    _focusAnimController.forward(from: 0.0);
    _scheduleFocusAutoHide();

    if (_controller == null || !_isCameraInitialized || _isDemoMode) return;

    // Map viewfinder local coordinates through inverse BoxFit.cover transform
    // onto the underlying CameraPreview normalized [0..1, 0..1] surface.
    final previewDim = _resolvedPreviewSize(vfSize, isWindowLandscape);
    final coverScale = math.max(
      vfSize.width / math.max(1.0, previewDim.width),
      vfSize.height / math.max(1.0, previewDim.height),
    );
    final renderedW = math.max(1.0, previewDim.width * coverScale);
    final renderedH = math.max(1.0, previewDim.height * coverScale);
    final cropOffsetX = (renderedW - vfSize.width) / 2.0;
    final cropOffsetY = (renderedH - vfSize.height) / 2.0;

    final double x = ((local.dx + cropOffsetX) / renderedW).clamp(0.0, 1.0);
    final double y = ((local.dy + cropOffsetY) / renderedH).clamp(0.0, 1.0);

    try {
      try {
        await _controller!.setFocusMode(FocusMode.auto);
      } catch (_) {}
      await _controller!.setFocusPoint(Offset(x, y));
      try {
        await _controller!.setExposureMode(ExposureMode.auto);
      } catch (_) {}
      await _controller!.setExposurePoint(Offset(x, y));
      if (_supportsExposureOffset) {
        await _applyExposureOffset(0.0);
      }
    } catch (e) {
      debugPrint('Tap to focus error: $e');
    }
  }

  void _updateEvByDelta(double dy) {
    if (!_supportsExposureOffset) return;
    final minEv = _effectiveEvMin;
    final maxEv = _effectiveEvMax;
    if (maxEv <= minEv + 0.01) return;

    // Dragging UP increases EV; 140px spans the effective EV range
    final span = math.max(0.5, maxEv - minEv);
    final nextEv = (_evValue - dy * (span / 140.0)).clamp(minEv, maxEv);
    if ((nextEv - _evValue).abs() < 0.01 &&
        nextEv != minEv &&
        nextEv != maxEv) {
      return;
    }

    final prevStep = (_evValue * 10).round();
    final nextStep = (nextEv * 10).round();
    if (prevStep != nextStep) {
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
    final controller = _controller;
    if (controller == null ||
        !_isCameraInitialized ||
        _isDemoMode ||
        _isCameraBusy ||
        !_supportsExposureOffset ||
        !controller.value.isInitialized) {
      return;
    }
    final clamped = ev.clamp(_minExposureOffset, _maxExposureOffset);
    if (_isApplyingExposure) {
      _pendingExposureOffset = clamped;
      return;
    }
    _isApplyingExposure = true;
    try {
      await controller.setExposureOffset(clamped);
    } catch (_) {
    } finally {
      _isApplyingExposure = false;
      final pending = _pendingExposureOffset;
      _pendingExposureOffset = null;
      if (pending != null &&
          mounted &&
          _isCameraInitialized &&
          !_isCameraBusy &&
          _controller != null &&
          _controller!.value.isInitialized) {
        unawaited(_applyExposureOffset(pending));
      }
    }
  }

  // ===========================================================================
  // Precision Zoom & 60fps Vernier Dial Logic
  // ===========================================================================

  List<double> _getQuickZoomStops() {
    if (!_canZoom) return const [1.0];
    final minZ = _dialMinZoom;
    final maxZ = _dialMaxZoom;
    final stops = <double>[];

    if (minZ < 0.85) {
      final ultra = minZ <= 0.55
          ? 0.5
          : double.parse(minZ.toStringAsFixed(1));
      stops.add(ultra.clamp(minZ, maxZ));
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
    if (stops.isEmpty) return 0;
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
    final minZ = _dialMinZoom;
    final maxZ = _dialMaxZoom;
    if (maxZ <= minZ + 0.01) return 0.0;
    final denom = math.log(maxZ / minZ);
    if (denom <= 0) return 0.0;
    return (math.log(zoom.clamp(minZ, maxZ) / minZ) / denom).clamp(0.0, 1.0);
  }

  double _logNormToZoom(double u) {
    final minZ = _dialMinZoom;
    final maxZ = _dialMaxZoom;
    if (maxZ <= minZ + 0.01) return minZ;
    return (minZ * math.pow(maxZ / minZ, u.clamp(0.0, 1.0))).toDouble();
  }

  void _scheduleZoomDialCollapse() {
    _zoomCollapseTimer?.cancel();
    _zoomCollapseTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted && !_isDraggingZoomDial) {
        setState(() {
          _isZoomDialExpanded = false;
        });
      }
    });
  }

  void _setZoomLevelLive(
    double targetZoom, {
    bool expandDial = false,
    bool emitTick = true,
  }) {
    if (!_canZoom) return;
    final clamped = targetZoom.clamp(_dialMinZoom, _dialMaxZoom);

    // Tick calculation in logarithmic space (~10 ticks per 2× octave)
    final octaves = math.log(_dialMaxZoom / _dialMinZoom) / math.ln2;
    final totalTicks = math.max(10, (octaves * 10).round());
    final tickIndex = (_zoomToLogNorm(clamped) * totalTicks).round();
    if (emitTick && tickIndex != _lastVernierTickIndex) {
      _lastVernierTickIndex = tickIndex;
      _playTickAudio();
    }

    setState(() {
      _currentZoomLevel = clamped;
      if (expandDial) {
        _isZoomDialExpanded = true;
      }
    });

    if (!_isDemoMode && _controller != null && _isCameraInitialized) {
      final hwZoom = clamped.clamp(_minZoomLevel, _maxZoomLevel);
      _applyHardwareZoom(hwZoom);
    }

    if (expandDial && !_isDraggingZoomDial) {
      _scheduleZoomDialCollapse();
    }
  }

  Future<void> _applyHardwareZoom(double hwZoom) async {
    final controller = _controller;
    if (controller == null ||
        !_isCameraInitialized ||
        _isCameraBusy ||
        !controller.value.isInitialized) {
      return;
    }
    final safeZoom = hwZoom.clamp(_minZoomLevel, _maxZoomLevel);
    if (_isSettingZoom) {
      _pendingZoomTarget = safeZoom;
      return;
    }
    _isSettingZoom = true;
    try {
      await controller.setZoomLevel(safeZoom);
    } catch (e) {
      debugPrint('Error setting zoom level: $e');
    } finally {
      _isSettingZoom = false;
      final pending = _pendingZoomTarget;
      _pendingZoomTarget = null;
      if (pending != null &&
          mounted &&
          _isCameraInitialized &&
          !_isCameraBusy &&
          _controller != null &&
          _controller!.value.isInitialized) {
        unawaited(_applyHardwareZoom(pending));
      }
    }
  }

  void _handleViewfinderScaleStart(ScaleStartDetails details) {
    _activeGesturePointers = details.pointerCount;
    _baseScale = _currentZoomLevel;
  }

  void _handleViewfinderScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount >= 2) {
      if (_activeGesturePointers < 2) {
        // Latch base scale cleanly when 2nd finger joins mid-gesture
        _baseScale = _currentZoomLevel;
      }
      _activeGesturePointers = details.pointerCount;
      if (!_canZoom) return;
      final nextZoom =
          (_baseScale * details.scale).clamp(_dialMinZoom, _dialMaxZoom);
      if ((nextZoom - _currentZoomLevel).abs() > 0.005 ||
          nextZoom == _dialMinZoom ||
          nextZoom == _dialMaxZoom) {
        _setZoomLevelLive(nextZoom, expandDial: true, emitTick: true);
      }
      return;
    }

    // Never leak into EV drag if this gesture already involved a 2-finger pinch
    if (_activeGesturePointers >= 2) return;

    // Single-finger vertical drag adjusts EV whenever focus reticle is visible
    if (_showFocusEvOverlay &&
        _supportsExposureOffset &&
        details.pointerCount == 1) {
      _updateEvByDelta(details.focalPointDelta.dy);
    }
  }

  void _handleViewfinderScaleEnd(ScaleEndDetails details) {
    if (_activeGesturePointers >= 2 && _isZoomDialExpanded) {
      _scheduleZoomDialCollapse();
    }
    _activeGesturePointers = 0;
  }

  void _handleZoomDialDragStart(DragStartDetails details) {
    if (!_canZoom) return;
    _zoomCollapseTimer?.cancel();
    _isDraggingZoomDial = true;
    if (!_isZoomDialExpanded) {
      HapticFeedback.selectionClick();
      setState(() {
        _isZoomDialExpanded = true;
      });
    }
  }

  void _handleZoomDialDragUpdate(DragUpdateDetails details) {
    if (!_canZoom) return;
    final octaves = math.log(_dialMaxZoom / _dialMinZoom) / math.ln2;
    if (octaves <= 0) return;
    // ~115px per 2× octave matches _VernierDialPainter 1:1
    final trackPx = octaves * 115.0;
    final currentU = _zoomToLogNorm(_currentZoomLevel);
    final nextU = (currentU - details.delta.dx / trackPx).clamp(0.0, 1.0);
    final nextZoom = _logNormToZoom(nextU);
    _setZoomLevelLive(nextZoom, expandDial: true, emitTick: true);
  }

  void _handleZoomDialDragEnd(DragEndDetails details) {
    _isDraggingZoomDial = false;
    _scheduleZoomDialCollapse();
  }

  // ===========================================================================
  // Mode Switching, Self-Timer, Capture, Save Original, SHA-256 & Video Burn-In
  // ===========================================================================

  Future<void> _switchCameraMode(CameraMode mode) async {
    if (_countdownRemaining > 0) {
      _cancelCountdown();
    }
    if (_cameraMode == mode || _isRecordingVideo || _isCapturing) return;

    HapticFeedback.selectionClick();
    setState(() {
      _cameraMode = mode;
      if (mode == CameraMode.compare) {
        _ghostEnabled = true;
      } else {
        _ghostEnabled = false;
      }
    });

    if (mode == CameraMode.compare) {
      if (_ghostPhotoPath == null && _latestPhotoOnlyPath == null) {
        _showMicroToast('Chụp 1 ảnh hoặc chọn từ Thư viện để đối chiếu');
      } else {
        _showMicroToast('Chế độ đối chiếu Trước – Sau');
      }
    }

    if (mode == CameraMode.video && !kIsWeb && !_isDemoMode) {
      final micStatus = await Permission.microphone.request();
      if (micStatus.isGranted &&
          _cameraMode == CameraMode.video &&
          _controller != null &&
          !_controller!.enableAudio &&
          _cameras.isNotEmpty &&
          !_isRecordingVideo &&
          mounted) {
        await _setupCameraController(
          _cameras[_selectedCameraIndex],
          forceEnableAudio: true,
        );
      }
    }
  }

  void _onShutterTap() {
    if (_cameraMode == CameraMode.video) {
      _toggleVideoRecording();
      return;
    }

    // Both Photo and Compare (Trước-Sau) capture still photos
    final timerSecs = SettingsController.instance.settings.timerSeconds;
    if (timerSecs > 0) {
      if (_countdownRemaining > 0) {
        _cancelCountdown();
        return;
      }
      _startCountdown(timerSecs);
    } else {
      _capturePhoto();
    }
  }

  void _startCountdown(int seconds) {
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
        _capturePhoto();
      } else {
        setState(() => _countdownRemaining--);
        _playTickAudio();
      }
    });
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
    Position? position,
    DateTime ts,
  ) {
    final seed =
        '${position?.latitude.toStringAsFixed(4) ?? '0'}|${position?.longitude.toStringAsFixed(4) ?? '0'}|${ts.year}${ts.month}${ts.day}${ts.hour}${ts.minute}|${settings.projectName}';
    final full = StorageService.computeSha256Hex(
      Uint8List.fromList(utf8.encode(seed)),
    );
    return StorageService.shortSha256(full);
  }

  Future<void> _capturePhoto() async {
    if (_isDemoMode) {
      HapticFeedback.heavyImpact();
      unawaited(_playShutterAudio());
      _shutterFlashAnimController.forward(from: 0.0);
      _flyCaptureAnimController.forward(from: 0.0);
      _showMicroToast('Đã chụp ảnh mô phỏng (Demo Mode)');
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
    _shutterFlashAnimController.forward(from: 0.0);

    try {
      await _applyCaptureOrientationLock();

      final XFile rawFile = await _controller!.takePicture();
      HapticFeedback.mediumImpact();

      final loc = LocationService.instance;
      final position = _currentPosition ?? loc.currentPosition;
      final address = _currentAddress ?? loc.currentAddress;
      final compassHeading = _compassHeading ?? loc.effectiveHeading(position);
      final gnss = _currentGnss;
      final env = _currentEnv;
      final settings = SettingsController.instance.settings;
      final timestamp = DateTime.now();
      final zoomLevel = _currentZoomLevel;

      if (mounted) {
        setState(() {
          _isCapturing = false;
          _flyingCapturePath = kIsWeb ? null : rawFile.path;
        });
        _flyCaptureAnimController.forward(from: 0.0);
      }

      if (kIsWeb) {
        // On Web, XFile points to a blob URL rather than a dart:io filesystem path.
        final webBytes = await rawFile.readAsBytes();
        await WatermarkService.instance.applyWatermarkToBytes(
          imageBytes: webBytes,
          settings: settings,
          position: position,
          address: address,
          compassHeading: compassHeading,
          gnss: gnss,
          env: env,
          shortHash: settings.showHash
              ? StorageService.shortSha256(
                  StorageService.computeSha256Hex(webBytes),
                )
              : null,
          timestamp: timestamp,
        );
        if (mounted) {
          _showMicroToast('Đã chụp ảnh kèm tem GPS (Web)');
        }
        return;
      }

      unawaited(
        _processAndSavePhotoInBackground(
          rawFilePath: rawFile.path,
          settings: settings,
          position: position,
          address: address,
          compassHeading: compassHeading,
          gnss: gnss,
          env: env,
          timestamp: timestamp,
          zoomLevel: zoomLevel,
        ),
      );
    } catch (e) {
      debugPrint('Photo capture failed: $e');
      if (mounted) {
        setState(() => _isCapturing = false);
        _showMicroToast('Không thể chụp ảnh: $e');
      }
    }
  }

  Future<void> _processAndSavePhotoInBackground({
    required String rawFilePath,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    required GnssSnapshot gnss,
    required EnvironmentData env,
    required DateTime timestamp,
    required double zoomLevel,
  }) async {
    final rawFile = File(rawFilePath);
    File? stampedTempFile;

    try {
      // Read raw capture bytes once without mutating rawFile so saveOriginal
      // preserves a genuinely unwatermarked original copy!
      final rawBytes = await rawFile.readAsBytes();
      final String? previewHash = settings.showHash
          ? StorageService.shortSha256(StorageService.computeSha256Hex(rawBytes))
          : null;

      final stampedBytes = await WatermarkService.instance.applyWatermarkToBytes(
        imageBytes: rawBytes,
        settings: settings,
        position: position,
        address: address,
        compassHeading: compassHeading,
        gnss: gnss,
        env: env,
        shortHash: previewHash,
        timestamp: timestamp,
      );

      final isPng = stampedBytes.length > 8 &&
          stampedBytes[0] == 0x89 &&
          stampedBytes[1] == 0x50 &&
          stampedBytes[2] == 0x4E &&
          stampedBytes[3] == 0x47;
      final ext = isPng ? 'png' : 'jpg';
      final stampedPath =
          '${rawFile.parent.path}/fulook_stamped_${timestamp.microsecondsSinceEpoch}.$ext';
      stampedTempFile = File(stampedPath);
      await stampedTempFile.writeAsBytes(stampedBytes, flush: true);

      final gnssSummary = gnss.totalCount > 0
          ? '${gnss.usedCount}/${gnss.totalCount} sat'
          : null;

      final metadata = MediaMetadata(
        timestamp: timestamp,
        latitude: position?.latitude,
        longitude: position?.longitude,
        altitude: LocationService.effectiveAltitude(position),
        accuracy: position?.accuracy,
        heading: compassHeading,
        address: address,
        appName: settings.appName,
        showAppName: settings.showAppName,
        customNote: settings.customNote,
        showCustomNote: settings.showCustomNote,
        watermarkPosition: settings.watermarkPosition,
        burnedIn: true,
        projectName: settings.projectName,
        inspectorName: settings.inspectorName,
        zoomLevel: zoomLevel,
        aspectRatio: settings.aspectRatio.displayName,
        watermarkStyle: settings.watermarkStyle,
        coordinateFormat: settings.coordinateFormat.name,
        satelliteSummary: gnssSummary,
      );

      final savedFile = await StorageService.instance.savePhoto(
        stampedTempFile,
        metadata: metadata,
        originalRawFile: settings.saveOriginal ? rawFile : null,
      );

      if (mounted) {
        setState(() {
          _latestThumbnailPath = savedFile.path;
          _latestPhotoOnlyPath = savedFile.path;
          _hasValidThumbnail = true;
          _mediaCount += 1;
        });
        _thumbPopAnimController.forward(from: 0.0);
        _showMicroToast(
          settings.showHash
              ? 'Đã lưu ảnh kèm SHA-256 Offline'
              : 'Đã lưu ảnh hiện trường',
        );
      }
    } catch (e) {
      debugPrint('Background photo watermark/save failed: $e');
      if (mounted) {
        _showMicroToast('Lỗi xử lý lưu ảnh: $e');
      }
    } finally {
      if (!kIsWeb) {
        try {
          if (stampedTempFile != null && await stampedTempFile.exists()) {
            await stampedTempFile.delete();
          }
        } catch (_) {}
        try {
          if (await rawFile.exists()) {
            await rawFile.delete();
          }
        } catch (_) {}
      }
    }
  }

  Future<void> _toggleVideoRecording() async {
    if (_isDemoMode) {
      HapticFeedback.mediumImpact();
      _showMicroToast('Quay video không khả dụng ở chế độ Demo');
      return;
    }

    if (_controller == null || !_isCameraInitialized || _isCameraBusy) return;

    if (!_isRecordingVideo) {
      await _startVideoRecording();
    } else {
      await _stopVideoRecording();
    }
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

      // Continuous torch LED during video recording if flash is enabled
      if (_hasFlash &&
          (_currentFlashMode == FlashMode.always ||
              _currentFlashMode == FlashMode.torch)) {
        try {
          await _controller!.setFlashMode(FlashMode.torch);
        } catch (_) {}
      }

      // Snapshot exact GPS / compass / GNSS / env / address / settings at start
      final loc = LocationService.instance;
      final pos = _currentPosition ?? loc.currentPosition;
      _videoStartPosition = pos;
      _videoStartAddress = _currentAddress ?? loc.currentAddress;
      _videoStartHeading = _compassHeading ?? loc.effectiveHeading(pos);
      _videoStartGnss = _currentGnss;
      _videoStartEnv = _currentEnv;
      _videoStartTimestamp = DateTime.now();
      _videoStartSettings = SettingsController.instance.settings;
      _videoStartZoom = _currentZoomLevel;

      HapticFeedback.heavyImpact();
      await _controller!.startVideoRecording();

      _recordingSeconds = 0;
      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) {
          setState(() => _recordingSeconds++);
        }
      });

      _recordingPulseAnimController.repeat(reverse: true);

      if (mounted) {
        setState(() => _isRecordingVideo = true);
      }
    } catch (e) {
      debugPrint('Error starting video recording: $e');
      if (_hasFlash && _controller != null && _isCameraInitialized) {
        try {
          await _controller!.setFlashMode(
            _currentFlashMode == FlashMode.torch
                ? FlashMode.always
                : _currentFlashMode,
          );
        } catch (_) {}
      }
      if (mounted) {
        _showMicroToast('Không thể bắt đầu quay video: $e');
      }
    }
  }

  Future<void> _stopVideoRecording() async {
    if (_controller == null || !_isRecordingVideo) return;

    HapticFeedback.heavyImpact();
    _recordingTimer?.cancel();
    _recordingTimer = null;
    _recordingPulseAnimController.stop();
    _recordingPulseAnimController.value = 1.0;

    if (mounted) {
      setState(() => _isCameraBusy = true);
    }

    XFile? recordedFile;
    try {
      recordedFile = await _controller!.stopVideoRecording();
    } catch (e) {
      debugPrint('Error stopping video recording: $e');
      if (mounted) {
        _showMicroToast('Không thể dừng quay video: $e');
      }
    } finally {
      if (_hasFlash && _controller != null && _isCameraInitialized) {
        try {
          final restoreMode = _currentFlashMode == FlashMode.torch
              ? FlashMode.always
              : _currentFlashMode;
          await _controller!.setFlashMode(restoreMode);
        } catch (_) {}
      }

      if (mounted) {
        setState(() {
          _isRecordingVideo = false;
          _recordingSeconds = 0;
          _isCameraBusy = false;
        });
      } else {
        _isRecordingVideo = false;
        _recordingSeconds = 0;
        _isCameraBusy = false;
      }
    }

    if (recordedFile == null) return;

    final loc = LocationService.instance;
    final position =
        _videoStartPosition ?? _currentPosition ?? loc.currentPosition;
    final address =
        _videoStartAddress ?? _currentAddress ?? loc.currentAddress;
    final compassHeading =
        _videoStartHeading ?? _compassHeading ?? loc.effectiveHeading(position);
    final gnss = _videoStartGnss ?? _currentGnss;
    final env = _videoStartEnv ?? _currentEnv;
    final timestamp = _videoStartTimestamp ?? DateTime.now();
    final settings =
        _videoStartSettings ?? SettingsController.instance.settings;
    final zoomLevel = _videoStartZoom;

    _videoStartPosition = null;
    _videoStartAddress = null;
    _videoStartHeading = null;
    _videoStartGnss = null;
    _videoStartEnv = null;
    _videoStartTimestamp = null;
    _videoStartSettings = null;

    unawaited(
      _processAndSaveVideoInBackground(
        rawVideoPath: recordedFile.path,
        settings: settings,
        position: position,
        address: address,
        compassHeading: compassHeading,
        gnss: gnss,
        env: env,
        timestamp: timestamp,
        zoomLevel: zoomLevel,
      ),
    );
  }

  /// Burns transparent GPS watermark PNG into recorded MP4 via Android Media3
  /// Transformer (gracefully falling back to sidecar metadata if unsupported).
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
      if (mounted) {
        _showMicroToast('Đã quay video (Web Preview)');
      }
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
      final previewHash = settings.showHash
          ? _computePreviewShortHash(settings, position, timestamp)
          : null;

      if (_isAndroid) {
        try {
          overlayPng = await WatermarkService.instance.renderWatermarkOverlayPng(
            settings: settings,
            position: position,
            address: address,
            compassHeading: compassHeading,
            gnss: gnss,
            env: env,
            shortHash: previewHash,
            timestamp: timestamp,
            width: 720,
          );

          if (overlayPng != null && await overlayPng.exists()) {
            final tempOutPath =
                '${overlayPng.parent.path}/fulook_vid_wm_${DateTime.now().millisecondsSinceEpoch}.mp4';
            tempOutFile = File(tempOutPath);
            final resultPath =
                await _videoWatermarkChannel.invokeMethod<String>(
              'burnWatermark',
              {
                'inputPath': rawVideoPath,
                'outputPath': tempOutPath,
                'watermarkPngPath': overlayPng.path,
                'position': settings.watermarkPosition.name,
                'marginFraction': 0.04,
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
        } catch (burnError) {
          debugPrint(
            'Native video watermark burn-in fallback to sidecar metadata: $burnError',
          );
          didBurnIn = false;
        }
      }

      final gnssSummary = gnss.totalCount > 0
          ? '${gnss.usedCount}/${gnss.totalCount} sat'
          : null;

      final metadata = MediaMetadata(
        timestamp: timestamp,
        latitude: position?.latitude,
        longitude: position?.longitude,
        altitude: LocationService.effectiveAltitude(position),
        accuracy: position?.accuracy,
        heading: compassHeading,
        address: address,
        appName: settings.appName,
        showAppName: settings.showAppName,
        customNote: settings.customNote,
        showCustomNote: settings.showCustomNote,
        watermarkPosition: settings.watermarkPosition,
        burnedIn: didBurnIn,
        projectName: settings.projectName,
        inspectorName: settings.inspectorName,
        zoomLevel: zoomLevel,
        aspectRatio: settings.aspectRatio.displayName,
        watermarkStyle: settings.watermarkStyle,
        coordinateFormat: settings.coordinateFormat.name,
        satelliteSummary: gnssSummary,
      );

      final savedVideo = await StorageService.instance.saveVideo(
        finalVideoFile,
        metadata: metadata,
      );

      if (!kIsWeb && rawVideoPath != savedVideo.path) {
        try {
          final rawFile = File(rawVideoPath);
          if (await rawFile.exists()) {
            await rawFile.delete();
          }
        } catch (_) {}
      }

      if (mounted) {
        setState(() {
          _latestThumbnailPath = savedVideo.path;
          _hasValidThumbnail = true;
          _mediaCount += 1;
        });
        _thumbPopAnimController.forward(from: 0.0);
        _showMicroToast(
          didBurnIn
              ? 'Đã lưu video kèm tem GPS & SHA-256'
              : 'Đã lưu video kèm siêu dữ liệu GNSS',
        );
      }
      HapticFeedback.mediumImpact();
    } catch (e) {
      debugPrint('Error saving recorded video: $e');
      if (mounted) {
        _showMicroToast('Không thể lưu video: $e');
      }
    } finally {
      try {
        if (overlayPng != null && await overlayPng.exists()) {
          await overlayPng.delete();
        }
      } catch (_) {}
      try {
        if (tempOutFile != null && await tempOutFile.exists()) {
          await tempOutFile.delete();
        }
      } catch (_) {}
      try {
        if (burnedTempFile != null &&
            burnedTempFile.path != tempOutFile?.path &&
            await burnedTempFile.exists()) {
          await burnedTempFile.delete();
        }
      } catch (_) {}

      if (mounted) {
        setState(() {
          _activeVideoProcessingCount =
              math.max(0, _activeVideoProcessingCount - 1);
        });
      } else {
        _activeVideoProcessingCount =
            math.max(0, _activeVideoProcessingCount - 1);
      }
    }
  }

  // ===========================================================================
  // Main Build: Exact 3-Band Soft Daylight Layout (+ Window-Landscape Support)
  // ===========================================================================

  @override
  Widget build(BuildContext context) {
    final colors = context.fulook;
    final settings = SettingsController.instance.settings;

    if (_cameraErrorMessage != null) {
      return _buildPermissionRecoveryView(colors, settings);
    }

    return Scaffold(
      backgroundColor: colors.bgChrome,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: fulookSystemUiOverlay(settings.themeMode),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWindowLandscape =
                constraints.maxWidth > constraints.maxHeight;
            final quarterTurns = _effectiveQuarterTurnsFor(isWindowLandscape);
            final iconTurns =
                isWindowLandscape ? 0.0 : _animatedRotationTurns;

            return Stack(
              fit: StackFit.expand,
              children: [
                if (!isWindowLandscape)
                  Column(
                    children: [
                      // A. ULTRA-CLEAN TOP BAR (48px below SafeArea top)
                      _buildTopBar(colors, settings, iconTurns),

                      // B. EDGE-TO-EDGE VIEWFINDER STAGE (Expanded, bgElevated)
                      Expanded(
                        child: _buildViewfinderStage(
                          colors: colors,
                          settings: settings,
                          isWindowLandscape: false,
                          quarterTurns: quarterTurns,
                          iconTurns: iconTurns,
                        ),
                      ),

                      // C. COMPLETELY SEPARATED BOTTOM CONTROL DECK
                      _buildBottomControlDeck(
                        colors: colors,
                        settings: settings,
                        screenWidth: constraints.maxWidth,
                        iconTurns: iconTurns,
                      ),
                    ],
                  )
                else
                  _buildWindowLandscapeShell(
                    colors: colors,
                    settings: settings,
                    constraints: constraints,
                    quarterTurns: quarterTurns,
                    iconTurns: iconTurns,
                  ),

                // Subtle flying capture card swooping from viewfinder -> thumbnail
                if (_flyCaptureAnimController.isAnimating)
                  _buildFlyingCaptureOverlay(
                    constraints: constraints,
                    isWindowLandscape: isWindowLandscape,
                    colors: colors,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ===========================================================================
  // A. ULTRA-CLEAN TOP BAR (48px below SafeArea top — 5 BORDERLESS ICONS)
  // ===========================================================================

  Widget _buildTopBar(
    FulookColors colors,
    SettingsModel settings,
    double iconTurns,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: colors.bgChrome,
        border: Border(
          bottom: BorderSide(color: colors.hairline, width: 1),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 1. Flash
                _buildTopIconSlot(
                  tooltip: 'Đèn Flash',
                  onTap: _toggleFlash,
                  iconTurns: iconTurns,
                  enabled: _hasFlash,
                  child: _buildFlashIconContent(colors),
                ),

                // 2. Timer (0s / 3s / 5s / 10s)
                _buildTopIconSlot(
                  tooltip: 'Hẹn giờ chụp',
                  onTap: _isRecordingVideo ? null : _cycleTimer,
                  iconTurns: iconTurns,
                  enabled: !_isRecordingVideo,
                  child: _buildTimerIconContent(colors, settings),
                ),

                // 3. Aspect Ratio (4:3 / 16:9 / 1:1)
                _buildTopIconSlot(
                  tooltip: 'Tỷ lệ khung hình',
                  onTap: _isRecordingVideo ? null : _cycleAspectRatio,
                  iconTurns: iconTurns,
                  enabled: !_isRecordingVideo,
                  child: _buildAspectRatioIconContent(colors, settings),
                ),

                // 4. Stamp Studio (Studio Chỉnh sửa Ghim)
                _buildTopIconSlot(
                  tooltip: 'Studio Chỉnh sửa Ghim',
                  onTap: _isRecordingVideo ? null : _openStampStudio,
                  iconTurns: iconTurns,
                  enabled: !_isRecordingVideo,
                  child: _buildStampStudioIconContent(colors),
                ),

                // 5. Settings
                _buildTopIconSlot(
                  tooltip: 'Cài đặt',
                  onTap: _isRecordingVideo ? null : _openSettings,
                  iconTurns: iconTurns,
                  enabled: !_isRecordingVideo,
                  child: Icon(
                    Icons.settings_outlined,
                    size: 21,
                    color: colors.ink2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopIconSlot({
    required String tooltip,
    required VoidCallback? onTap,
    required double iconTurns,
    required Widget child,
    bool enabled = true,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        highlightShape: BoxShape.circle,
        child: SizedBox(
          width: 48,
          height: 44,
          child: Center(
            child: AnimatedOpacity(
              opacity: enabled ? 1.0 : 0.35,
              duration: const Duration(milliseconds: 180),
              child: AnimatedRotation(
                turns: iconTurns,
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFlashIconContent(FulookColors colors) {
    final bool isActive = _currentFlashMode != FlashMode.off;
    final Color iconColor = isActive ? colors.skyDeep : colors.ink2;

    return SizedBox(
      width: 26,
      height: 22,
      child: CustomPaint(
        painter: _FlashIconPainter(
          mode: _currentFlashMode,
          color: iconColor,
          badgeColor: colors.skyDeep,
        ),
      ),
    );
  }

  Widget _buildTimerIconContent(FulookColors colors, SettingsModel settings) {
    final secs = settings.timerSeconds;
    final bool isActive = secs > 0;
    final Color color = isActive ? colors.skyDeep : colors.ink2;

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(
          Icons.timer_outlined,
          size: 20,
          color: color,
        ),
        if (isActive) ...[
          const SizedBox(width: 2),
          Text(
            '${secs}s',
            style: TextStyle(
              color: colors.skyDeep,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildAspectRatioIconContent(
    FulookColors colors,
    SettingsModel settings,
  ) {
    final isNonDefault = settings.aspectRatio != CameraAspectRatio.ratio4_3;
    final label = settings.aspectRatio == CameraAspectRatio.ratioFull
        ? 'FULL'
        : settings.aspectRatio.displayName;
    return Text(
      label,
      style: TextStyle(
        color: isNonDefault ? colors.skyDeep : colors.ink2,
        fontSize: 13,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }

  Widget _buildStampStudioIconContent(FulookColors colors) {
    return SizedBox(
      width: 22,
      height: 22,
      child: CustomPaint(
        painter: _StampStudioIconPainter(
          strokeColor: colors.ink2,
          accentColor: colors.skyDeep,
        ),
      ),
    );
  }

  // ===========================================================================
  // B. EDGE-TO-EDGE VIEWFINDER STAGE (Expanded, bgElevated)
  // ===========================================================================

  Widget _buildViewfinderStage({
    required FulookColors colors,
    required SettingsModel settings,
    required bool isWindowLandscape,
    required int quarterTurns,
    required double iconTurns,
  }) {
    return Container(
      color: colors.bgElevated,
      child: LayoutBuilder(
        builder: (context, stageConstraints) {
          final stageW = math.max(1.0, stageConstraints.maxWidth);
          final stageH = math.max(1.0, stageConstraints.maxHeight);

          double vfW = stageW;
          double vfH = stageH;

          if (!isWindowLandscape) {
            switch (settings.aspectRatio) {
              case CameraAspectRatio.ratio4_3:
                vfW = stageW;
                vfH = stageW * 4.0 / 3.0;
                if (vfH > stageH) {
                  vfH = stageH;
                  vfW = stageH * 3.0 / 4.0;
                }
                break;
              case CameraAspectRatio.ratio1_1:
                final side = math.min(stageW, stageH);
                vfW = side;
                vfH = side;
                break;
              case CameraAspectRatio.ratio16_9:
              case CameraAspectRatio.ratioFull:
                vfW = stageW;
                vfH = stageH;
                break;
            }
          } else {
            switch (settings.aspectRatio) {
              case CameraAspectRatio.ratio4_3:
                vfH = stageH;
                vfW = stageH * 4.0 / 3.0;
                if (vfW > stageW) {
                  vfW = stageW;
                  vfH = stageW * 3.0 / 4.0;
                }
                break;
              case CameraAspectRatio.ratio1_1:
                final side = math.min(stageW, stageH);
                vfW = side;
                vfH = side;
                break;
              case CameraAspectRatio.ratio16_9:
              case CameraAspectRatio.ratioFull:
                vfW = stageW;
                vfH = stageH;
                break;
            }
          }

          final vfSize = Size(vfW, vfH);

          return Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              width: vfW,
              height: vfH,
              color: Colors.black,
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 1. Live CameraPreview (or Demo Stage) with 3D blur/scale flip
                    _buildLiveCameraFeed(
                      colors: colors,
                      vfSize: vfSize,
                      isWindowLandscape: isWindowLandscape,
                    ),

                    // 2. Ghost Overlay (Chụp đối chiếu Trước – Sau)
                    if (_ghostEnabled) _buildGhostOverlayImage(colors),

                    // 3. Rule-of-Thirds 3×3 Grid
                    if (settings.showGrid)
                      const IgnorePointer(
                        child: CustomPaint(painter: _RuleOfThirdsPainter()),
                      ),

                    // 4. Live Hardware Horizon Spirit Level
                    if (settings.showLevel)
                      _buildHorizonSpiritLevel(colors, iconTurns),

                    // 5. Subtle Bottom Gradient Scrim (height 160) for watermark legibility
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: math.min(160.0, vfH * 0.55),
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.bottomCenter,
                              end: Alignment.topCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.44),
                                Colors.black.withValues(alpha: 0.14),
                                Colors.transparent,
                              ],
                              stops: const [0.0, 0.52, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Subtle Top Gradient Scrim when watermark is anchored at top
                    if (settings.watermarkPosition ==
                            WatermarkPosition.topLeft ||
                        settings.watermarkPosition ==
                            WatermarkPosition.topRight)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        height: math.min(120.0, vfH * 0.4),
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.black.withValues(alpha: 0.34),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                    // 6. Full-Viewfinder Gesture Surface (Tap-to-Focus, EV Drag, Pinch-to-Zoom)
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTapUp: (details) => _handleViewfinderTap(
                          details,
                          vfSize,
                          isWindowLandscape,
                        ),
                        onScaleStart: _handleViewfinderScaleStart,
                        onScaleUpdate: _handleViewfinderScaleUpdate,
                        onScaleEnd: _handleViewfinderScaleEnd,
                      ),
                    ),

                    // 7. Live Watermark Overlay (14px margin, 16-case corner parity, tap -> Stamp Studio)
                    _buildLiveWatermarkOverlay(
                      settings: settings,
                      vfSize: vfSize,
                      quarterTurns: quarterTurns,
                    ),

                    // 8. Tap-to-Focus Corner-Bracket Reticle + Draggable Vertical EV Slider
                    if (_showFocusEvOverlay && _focusPoint != null)
                      _buildFocusAndEvOverlay(colors, vfSize),

                    // 9. Top-Right Quick Borderless Ghost Toggle Button
                    if (!_isRecordingVideo)
                      Positioned(
                        top: 10,
                        right: 10,
                        child: _buildGhostQuickToggleButton(colors, iconTurns),
                      ),

                    // 10. Floating Frosted Glass Ghost Opacity Control Bar
                    if (_ghostEnabled && !_isRecordingVideo)
                      Positioned(
                        top: 10,
                        left: 10,
                        right: 54,
                        child: _buildGhostOpacityBar(colors),
                      ),

                    // 11. Live Video Recording Pill (top-center)
                    if (_isRecordingVideo)
                      Positioned(
                        top: 12,
                        left: 0,
                        right: 0,
                        child: Center(child: _buildVideoRecordingPill()),
                      ),

                    // 12. Non-Blocking Video Processing Pill
                    if (_isProcessingVideo && !_isRecordingVideo)
                      Positioned(
                        top: _ghostEnabled ? 62 : 12,
                        left: 16,
                        right: 16,
                        child: Center(
                          child: _buildVideoProcessingPill(colors),
                        ),
                      ),

                    // 13. Floating Top Micro-Toast Pill
                    if (_microToastMessage != null)
                      Positioned(
                        top: _isRecordingVideo
                            ? 54
                            : (_ghostEnabled
                                ? (_isProcessingVideo ? 104 : 62)
                                : (_isProcessingVideo ? 54 : 14)),
                        left: 20,
                        right: 20,
                        child: IgnorePointer(
                          child: Center(
                            child: _buildMicroToastPill(_microToastMessage!),
                          ),
                        ),
                      ),

                    // 14. Mechanical Shutter Flash Blink Overlay
                    _buildShutterFlashOverlay(),

                    // 15. Timer Countdown Overlay (88px ultra-light white tabular)
                    if (_countdownRemaining > 0)
                      _buildCountdownOverlay(iconTurns),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildLiveCameraFeed({
    required FulookColors colors,
    required Size vfSize,
    required bool isWindowLandscape,
  }) {
    Widget previewContent;

    if (_isDemoMode) {
      previewContent = _buildDemoViewfinderBackdrop(colors);
    } else if (!_isCameraInitialized || _controller == null) {
      previewContent = Container(
        color: const Color(0xFF0E141B),
        child: Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              valueColor: AlwaysStoppedAnimation<Color>(colors.sky),
            ),
          ),
        ),
      );
    } else {
      final controller = _controller!;
      final previewDim = _resolvedPreviewSize(vfSize, isWindowLandscape);

      previewContent = FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: previewDim.width,
          height: previewDim.height,
          child: CameraPreview(controller),
        ),
      );
    }

    return AnimatedBuilder(
      animation: _switchAnimController,
      child: previewContent,
      builder: (context, child) {
        final t = _switchAnimController.value;
        if (t <= 0.001 || t >= 0.999) {
          return child!;
        }
        final wave = math.sin(t * math.pi);
        final blurSigma = wave * 10.0;
        final scale = 1.0 - wave * 0.06;
        final tiltY = wave * 0.24;

        final matrix = Matrix4.identity()
          ..setEntry(3, 2, 0.0012)
          ..rotateY(tiltY);

        Widget animated = Transform(
          alignment: Alignment.center,
          transform: matrix,
          child: Transform.scale(scale: scale, child: child),
        );

        if (blurSigma > 0.1) {
          animated = ImageFiltered(
            imageFilter:
                ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
            child: animated,
          );
        }
        return animated;
      },
    );
  }

  Widget _buildDemoViewfinderBackdrop(FulookColors colors) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF4F87B8),
            Color(0xFF8FB8D8),
            Color(0xFF6B859C),
            Color(0xFF334155),
          ],
          stops: [0.0, 0.44, 0.68, 1.0],
        ),
      ),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 58,
                  height: 58,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.24),
                    ),
                  ),
                  child: Image.asset(
                    'assets/images/fulook_icon.png',
                    fit: BoxFit.contain,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0x990F172A),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.16),
                    ),
                  ),
                  child: const Text(
                    'KÍNH NGẮM XEM TRƯỚC • DEMO',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.0,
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

  Widget _buildGhostOverlayImage(FulookColors colors) {
    final activePath = _ghostPhotoPath ?? _latestPhotoOnlyPath;
    if (!kIsWeb && activePath != null && activePath.isNotEmpty) {
      return Positioned.fill(
        child: IgnorePointer(
          child: Opacity(
            opacity: _ghostOpacity.clamp(0.15, 0.75),
            child: Image.file(
              File(activePath),
              fit: BoxFit.cover,
              errorBuilder: (context, error, stack) =>
                  _buildGhostEmptyPlaceholder(colors),
            ),
          ),
        ),
      );
    }
    return _buildGhostEmptyPlaceholder(colors);
  }

  Widget _buildGhostEmptyPlaceholder(FulookColors colors) {
    return Positioned(
      top: 56,
      left: 16,
      right: 16,
      child: IgnorePointer(
        child: Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xA60F172A),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: colors.sky.withValues(alpha: 0.50),
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.layers_outlined,
                      size: 14,
                      color: colors.sky,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Chụp 1 ảnh hoặc chọn từ Thư viện để đối chiếu',
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.94),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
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

  Widget _buildGhostQuickToggleButton(FulookColors colors, double iconTurns) {
    return Tooltip(
      message: 'Lớp phủ đối chiếu Trước – Sau',
      child: GestureDetector(
        onTap: _toggleGhostOverlay,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: AnimatedRotation(
              turns: iconTurns,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              child: SizedBox(
                width: 22,
                height: 22,
                child: CustomPaint(
                  painter: _GhostOverlayIconPainter(
                    color: _ghostEnabled ? colors.sky : Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGhostOpacityBar(FulookColors colors) {
    final pct = (_ghostOpacity * 100).round();
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: const Color(0xA60F172A),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.16),
              width: 1,
            ),
          ),
          child: Row(
            children: [
              const Flexible(
                flex: 0,
                child: Text(
                  'Đối chiếu',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: colors.sky,
                    inactiveTrackColor: Colors.white.withValues(alpha: 0.24),
                    thumbColor: Colors.white,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 6.5),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 11),
                  ),
                  child: Slider(
                    min: 0.15,
                    max: 0.75,
                    value: _ghostOpacity.clamp(0.15, 0.75),
                    onChanged: (val) {
                      setState(() {
                        _ghostOpacity = val;
                      });
                    },
                  ),
                ),
              ),
              const SizedBox(width: 2),
              SizedBox(
                width: 34,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    '$pct%',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: colors.sky,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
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

  Widget _buildHorizonSpiritLevel(FulookColors colors, double iconTurns) {
    final rollDeg = _levelReading.rollDegrees.clamp(-45.0, 45.0);
    final isLevel = _levelReading.isLevel;
    final Color barColor =
        isLevel ? colors.sky : Colors.white.withValues(alpha: 0.78);

    return IgnorePointer(
      child: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: rollDeg),
          duration: const Duration(milliseconds: 70),
          curve: Curves.easeOut,
          builder: (context, animatedRoll, _) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 120,
                  height: 28,
                  child: CustomPaint(
                    painter: _HorizonSpiritLevelPainter(
                      rollRadians: animatedRoll * math.pi / 180.0,
                      isLevel: isLevel,
                      barColor: barColor,
                      referenceColor: isLevel
                          ? colors.sky.withValues(alpha: 0.85)
                          : Colors.white.withValues(alpha: 0.45),
                    ),
                  ),
                ),
                AnimatedOpacity(
                  opacity: animatedRoll.abs() >= 2.0 ? 0.92 : 0.0,
                  duration: const Duration(milliseconds: 160),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: const Color(0x700F172A),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${animatedRoll >= 0 ? '+' : ''}${animatedRoll.toStringAsFixed(1)}°',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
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

  /// Live Watermark Overlay strictly anchored inside the viewfinder (14px margin),
  /// supporting ALL 4 corners × ALL 4 physical tilt orientations (16-case exact parity).
  /// Tapping the watermark directly opens StampStudioScreen!
  Widget _buildLiveWatermarkOverlay({
    required SettingsModel settings,
    required Size vfSize,
    required int quarterTurns,
  }) {
    final pos = settings.watermarkPosition;
    final isRightAligned = pos == WatermarkPosition.bottomRight ||
        pos == WatermarkPosition.topRight;

    const double m = _kWatermarkMargin;
    // Prevent ANY screen-top anchored watermark (including rotated landscape/180°)
    // from colliding with floating Ghost bar, Ghost toggle, or recording/processing pills.
    final bool hasTopFloatingHud =
        _ghostEnabled || _isRecordingVideo || _isProcessingVideo;
    final double topClearance = hasTopFloatingHud ? 58.0 : m;

    double? left;
    double? right;
    double? top;
    double? bottom;

    switch (quarterTurns) {
      case 1:
        // Landscape-Left (top of phone on LEFT, shutter on RIGHT)
        switch (pos) {
          case WatermarkPosition.bottomLeft:
            left = m;
            top = topClearance;
            break;
          case WatermarkPosition.bottomRight:
            left = m;
            bottom = m;
            break;
          case WatermarkPosition.topLeft:
            right = m;
            top = topClearance;
            break;
          case WatermarkPosition.topRight:
            right = m;
            bottom = m;
            break;
        }
        break;
      case 3:
        // Landscape-Right (top of phone on RIGHT, shutter on LEFT)
        switch (pos) {
          case WatermarkPosition.bottomLeft:
            right = m;
            bottom = m;
            break;
          case WatermarkPosition.bottomRight:
            right = m;
            top = topClearance;
            break;
          case WatermarkPosition.topLeft:
            left = m;
            bottom = m;
            break;
          case WatermarkPosition.topRight:
            left = m;
            top = topClearance;
            break;
        }
        break;
      case 2:
        // Upside-Down (180°)
        switch (pos) {
          case WatermarkPosition.bottomLeft:
            right = m;
            top = topClearance;
            break;
          case WatermarkPosition.bottomRight:
            left = m;
            top = topClearance;
            break;
          case WatermarkPosition.topLeft:
            right = m;
            bottom = m;
            break;
          case WatermarkPosition.topRight:
            left = m;
            bottom = m;
            break;
        }
        break;
      default:
        // Upright Portrait (or OS Window Landscape)
        switch (pos) {
          case WatermarkPosition.bottomLeft:
            left = m;
            bottom = m;
            break;
          case WatermarkPosition.bottomRight:
            right = m;
            bottom = m;
            break;
          case WatermarkPosition.topLeft:
            left = m;
            top = topClearance;
            break;
          case WatermarkPosition.topRight:
            right = m;
            top = topClearance;
            break;
        }
        break;
    }

    final isRotatedLandscape = quarterTurns == 1 || quarterTurns == 3;
    final double previewScale =
        (math.min(vfSize.width, vfSize.height) / 390.0).clamp(0.76, 1.08);
    final double verticalUsed = (top ?? m) + (bottom ?? m);
    final double availSpan = math.max(
      100.0,
      isRotatedLandscape
          ? (vfSize.height - verticalUsed)
          : (vfSize.width - m * 2),
    );
    final double maxContentWidth = math.min(
      availSpan,
      (availSpan * 0.90).clamp(100.0, 340.0),
    );

    final effectiveHeading = _compassHeading ??
        LocationService.instance.effectiveHeading(_currentPosition);
    final previewShortHash = settings.showHash
        ? _computePreviewShortHash(
            settings,
            _currentPosition,
            _currentTimestamp,
          )
        : null;

    return Positioned(
      left: left,
      right: right,
      top: top,
      bottom: bottom,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _isRecordingVideo ? null : _openStampStudio,
        child: RotatedBox(
          quarterTurns: quarterTurns,
          child: FulookWatermarkWidget(
            settings: settings,
            timestamp: _currentTimestamp,
            position: _currentPosition,
            address: _currentAddress ?? LocationService.instance.currentAddress,
            compassHeading: effectiveHeading,
            gnss: _currentGnss,
            env: _currentEnv,
            shortHash: previewShortHash,
            previewScale: previewScale,
            rightAligned: isRightAligned,
            maxWidth: maxContentWidth,
          ),
        ),
      ),
    );
  }

  Widget _buildFocusAndEvOverlay(FulookColors colors, Size vfSize) {
    final pt = _focusPoint!;
    const double reticleSize = 64.0;
    const double sliderWidth = 46.0;
    const double sliderHeight = 112.0;

    final bool placeSliderOnLeft = pt.dx + reticleSize / 2 + sliderWidth + 14 > vfSize.width;
    final double reticleLeft =
        (pt.dx - reticleSize / 2).clamp(8.0, math.max(8.0, vfSize.width - reticleSize - 8.0));
    final double reticleTop =
        (pt.dy - reticleSize / 2).clamp(16.0, math.max(16.0, vfSize.height - reticleSize - 16.0));

    final double sliderLeft = placeSliderOnLeft
        ? (reticleLeft - sliderWidth - 6).clamp(4.0, vfSize.width - sliderWidth)
        : (reticleLeft + reticleSize + 6).clamp(4.0, vfSize.width - sliderWidth);
    final double sliderTop =
        (pt.dy - sliderHeight / 2).clamp(16.0, math.max(16.0, vfSize.height - sliderHeight - 26.0));

    final minEv = _effectiveEvMin;
    final maxEv = _effectiveEvMax;
    final double evSpan = math.max(0.01, maxEv - minEv);
    final double normEv = ((_evValue - minEv) / evSpan).clamp(0.0, 1.0);
    // Top of rail = +EV (norm = 1.0), bottom = -EV (norm = 0.0)
    final double sunTop = (1.0 - normEv) * (sliderHeight - 22.0);
    final String evText =
        '${_evValue >= 0 ? '+' : ''}${_evValue.toStringAsFixed(1)} EV';

    return Stack(
      children: [
        // Corner-bracket sky-blue reticle (64×64)
        Positioned(
          left: reticleLeft,
          top: reticleTop,
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _focusAnimController,
              builder: (context, child) => Transform.scale(
                scale: _focusScaleAnim.value,
                child: child,
              ),
              child: SizedBox(
                width: reticleSize,
                height: reticleSize,
                child: CustomPaint(
                  painter: _FocusReticlePainter(color: colors.sky),
                ),
              ),
            ),
          ),
        ),

        // Vertical EV slider rail + draggable sun handle + live EV label (only if hardware supports EV)
        if (_supportsExposureOffset)
          Positioned(
            left: sliderLeft,
            top: sliderTop,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              onVerticalDragStart: (_) => _scheduleFocusAutoHide(),
              onVerticalDragUpdate: (d) => _updateEvByDelta(d.delta.dy),
              child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: sliderWidth,
                  height: sliderHeight,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Vertical hairline rail
                      Container(
                        width: 2,
                        height: sliderHeight - 16,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.48),
                          borderRadius: BorderRadius.circular(1),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x66000000),
                              blurRadius: 3,
                            ),
                          ],
                        ),
                      ),
                      // Active sky fill from center to sun thumb
                      Positioned(
                        top: math.min(sliderHeight / 2, sunTop + 11),
                        height: ((sliderHeight / 2) - (sunTop + 11)).abs(),
                        child: Container(
                          width: 2.5,
                          decoration: BoxDecoration(
                            color: colors.sky,
                            borderRadius: BorderRadius.circular(1.5),
                          ),
                        ),
                      ),
                      // Sun handle
                      Positioned(
                        top: sunTop,
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: const Color(0xA60F172A),
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.sky, width: 1.4),
                          ),
                          child: Icon(
                            Icons.wb_sunny_rounded,
                            size: 13,
                            color: colors.sky,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xB80F172A),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    evText,
                    style: TextStyle(
                      color: colors.sky,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVideoRecordingPill() {
    final mins = (_recordingSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (_recordingSeconds % 60).toString().padLeft(2, '0');
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xBD0F172A),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: const Color(0xFFEF4444).withValues(alpha: 0.45),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FadeTransition(
                opacity: Tween<double>(begin: 0.25, end: 1.0)
                    .animate(_recordingPulseAnimController),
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
              Text(
                '$mins:$secs',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVideoProcessingPill(FulookColors colors) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0xCC0F172A),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: colors.sky.withValues(alpha: 0.4),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(colors.sky),
                ),
              ),
              const SizedBox(width: 8),
              const Flexible(
                child: Text(
                  'Đang ghim tem GPS vào video...',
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
    );
  }

  Widget _buildMicroToastPill(String message) {
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: _toastAnimController,
        curve: Curves.easeOut,
      ),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, -0.35),
          end: Offset.zero,
        ).animate(
          CurvedAnimation(
            parent: _toastAnimController,
            curve: Curves.easeOutCubic,
          ),
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0xDB0F172A),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
              width: 1,
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x3D000000),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Text(
            message,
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
    );
  }

  Widget _buildShutterFlashOverlay() {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _shutterFlashAnimController,
        builder: (context, _) {
          final opacity = _shutterFlashOpacityAnim.value;
          if (opacity <= 0.01) return const SizedBox.shrink();
          return ColoredBox(
            color: Colors.black.withValues(alpha: opacity),
          );
        },
      ),
    );
  }

  Widget _buildCountdownOverlay(double iconTurns) {
    return Positioned.fill(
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
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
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
                          shadows: [
                            Shadow(
                              color: Color(0x88000000),
                              blurRadius: 20,
                              offset: Offset(0, 4),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x800F172A),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Text(
                          'Chạm để hủy',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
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
  }

  // ===========================================================================
  // C. COMPLETELY SEPARATED BOTTOM CONTROL DECK (bgChrome, 1px hairline top)
  // ===========================================================================

  Widget _buildBottomControlDeck({
    required FulookColors colors,
    required SettingsModel settings,
    required double screenWidth,
    required double iconTurns,
  }) {
    final horizontalPad = screenWidth < 340 ? 20.0 : 32.0;

    return Container(
      decoration: BoxDecoration(
        color: colors.bgChrome,
        border: Border(
          top: BorderSide(color: colors.hairline, width: 1),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Row 1 — Silky 60fps Precision Zoom Dial (48px height)
            _buildZoomDialRow(colors, iconTurns),

            // Row 2 — Mode Switcher (32px height): ẢNH | VIDEO | TRƯỚC-SAU
            _buildModeSwitcherRow(colors),

            // Row 3 — Shutter Row (88px height, px-8)
            SizedBox(
              height: 88,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: horizontalPad),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _buildThumbnailButton(colors, iconTurns),
                    _buildShutterButton(colors),
                    _buildFlipCameraButton(colors, iconTurns),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  Widget _buildZoomDialRow(FulookColors colors, double iconTurns) {
    return SizedBox(
      height: 48,
      width: double.infinity,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: _handleZoomDialDragStart,
        onHorizontalDragUpdate: _handleZoomDialDragUpdate,
        onHorizontalDragEnd: _handleZoomDialDragEnd,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: _isZoomDialExpanded && _canZoom
              ? _buildExpandedVernierRuler(colors)
              : _buildCompactZoomStops(colors, iconTurns),
        ),
      ),
    );
  }

  Widget _buildCompactZoomStops(FulookColors colors, double iconTurns) {
    final stops = _getQuickZoomStops();
    final activeIdx = _nearestQuickStopIndex(stops);
    const double itemWidth = 46.0;
    const double pillHeight = 30.0;
    final totalWidth = stops.length * itemWidth;

    return Center(
      key: const ValueKey('compact_zoom'),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: totalWidth,
          height: pillHeight,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              // Sliding sky-tint active pill (zoomActiveBg)
              AnimatedPositioned(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                left: activeIdx * itemWidth + 3,
                top: 0,
                bottom: 0,
                width: itemWidth - 6,
                child: Container(
                  decoration: BoxDecoration(
                    color: colors.zoomActiveBg,
                    borderRadius: BorderRadius.circular(15),
                  ),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(stops.length, (i) {
                  final stop = stops[i];
                  final bool isActive = i == activeIdx;
                  final String label;
                  if (isActive) {
                    // Show exact custom zoom if pinched/dragged off-stop
                    final shown = (_currentZoomLevel - stop).abs() > 0.08
                        ? _currentZoomLevel
                        : stop;
                    label = '${_formatCompactZoom(shown)}×';
                  } else {
                    label = _formatCompactZoom(stop);
                  }

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (!_canZoom) return;
                      _setZoomLevelLive(stop, expandDial: false, emitTick: true);
                    },
                    child: SizedBox(
                      width: itemWidth,
                      height: pillHeight,
                      child: Center(
                        child: AnimatedRotation(
                          turns: iconTurns,
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOutCubic,
                          child: Text(
                            label,
                            style: TextStyle(
                              color: isActive ? colors.skyText : colors.muted,
                              fontSize: 12.5,
                              fontWeight:
                                  isActive ? FontWeight.w700 : FontWeight.w600,
                              fontFeatures: const [FontFeature.tabularFigures()],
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
    );
  }

  Widget _buildExpandedVernierRuler(FulookColors colors) {
    final focalMm = (_kBaseFocalMm * _currentZoomLevel).round();
    final zoomLabel = '${_currentZoomLevel.toStringAsFixed(1)}×';

    return Stack(
      key: const ValueKey('expanded_vernier'),
      fit: StackFit.expand,
      children: [
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Live precision readout: 1.0× • 24mm
            SizedBox(
              height: 17,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      zoomLabel,
                      style: TextStyle(
                        color: colors.skyDeep,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      ' • ${focalMm}mm',
                      style: TextStyle(
                        color: colors.muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 2),
            // Scrollable Vernier ticks + fixed center sky needle
            SizedBox(
              height: 24,
              width: double.infinity,
              child: CustomPaint(
                painter: _VernierDialPainter(
                  currentZoom: _currentZoomLevel,
                  minZoom: _dialMinZoom,
                  maxZoom: _dialMaxZoom,
                  majorTickColor: colors.ink2.withValues(alpha: 0.72),
                  minorTickColor: colors.muted.withValues(alpha: 0.48),
                  needleColor: colors.skyDeep,
                ),
              ),
            ),
          ],
        ),

        // Left dialFade gradient
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 48,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    colors.dialFade,
                    colors.dialFade.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Right dialFade gradient
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: 48,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerRight,
                  end: Alignment.centerLeft,
                  colors: [
                    colors.dialFade,
                    colors.dialFade.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _formatCompactZoom(double z) {
    if ((z - z.roundToDouble()).abs() < 0.05) {
      return z.round().toString();
    }
    return z.toStringAsFixed(1);
  }

  Widget _buildModeSwitcherRow(FulookColors colors) {
    const tabs = <(CameraMode, String)>[
      (CameraMode.photo, 'ẢNH'),
      (CameraMode.video, 'VIDEO'),
      (CameraMode.compare, 'TRƯỚC-SAU'),
    ];
    final activeIndex = tabs.indexWhere((t) => t.$1 == _cameraMode);

    return SizedBox(
      height: 32,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: AnimatedOpacity(
            opacity: _isRecordingVideo ? 0.45 : 1.0,
            duration: const Duration(milliseconds: 180),
            child: SizedBox(
              width: 264,
              height: 32,
              child: Stack(
                children: [
                  Row(
                    children: List.generate(tabs.length, (i) {
                      final (mode, label) = tabs[i];
                      final isSelected = i == activeIndex;
                      return Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _isRecordingVideo
                              ? null
                              : () => _switchCameraMode(mode),
                          child: Align(
                            alignment: const Alignment(0, -0.35),
                            child: Text(
                              label,
                              maxLines: 1,
                              style: TextStyle(
                                color: isSelected ? colors.ink : colors.muted,
                                fontSize: 11.5,
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                letterSpacing: 1.0,
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                  // Animated 4px sky-blue dot gliding beneath active tab
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    bottom: 2,
                    left: (activeIndex * (264.0 / 3.0)) +
                        ((264.0 / 3.0) - 4.0) / 2.0,
                    child: Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.skyDeep,
                        shape: BoxShape.circle,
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

  Widget _buildThumbnailButton(FulookColors colors, double iconTurns) {
    final isVideoThumb = _latestThumbnailPath != null &&
        StorageService.isVideo(_latestThumbnailPath!);

    return GestureDetector(
      onTap: _isRecordingVideo ? null : _openGallery,
      behavior: HitTestBehavior.opaque,
      child: AnimatedOpacity(
        opacity: _isRecordingVideo ? 0.35 : 1.0,
        duration: const Duration(milliseconds: 180),
        child: ScaleTransition(
          scale: _thumbPopScaleAnim,
          child: SizedBox(
            width: 54,
            height: 54,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                AnimatedRotation(
                  turns: iconTurns,
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: colors.bgControl,
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(
                        color: colors.hairline,
                        width: 1,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: _hasValidThumbnail &&
                            _latestThumbnailPath != null &&
                            !kIsWeb
                        ? (isVideoThumb
                            ? Stack(
                                fit: StackFit.expand,
                                children: [
                                  Container(color: const Color(0xFF1B2633)),
                                  Center(
                                    child: Icon(
                                      Icons.play_arrow_rounded,
                                      color: colors.sky,
                                      size: 24,
                                    ),
                                  ),
                                ],
                              )
                            : Image.file(
                                File(_latestThumbnailPath!),
                                fit: BoxFit.cover,
                                cacheWidth: 144,
                                errorBuilder: (_, _, _) => Icon(
                                  Icons.photo_outlined,
                                  color: colors.muted,
                                  size: 22,
                                ),
                              ))
                        : Icon(
                            Icons.photo_library_outlined,
                            color: colors.muted,
                            size: 22,
                          ),
                  ),
                ),

                // Sky #0EA5E9 count badge (thumbCountBadge)
                if (_mediaCount > 0)
                  Positioned(
                    top: -2,
                    right: -2,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 19),
                      height: 19,
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0EA5E9),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: colors.bgChrome,
                          width: 1.5,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          _mediaCount > 99 ? '99+' : '$_mediaCount',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            height: 1.0,
                            fontFeatures: [FontFeature.tabularFigures()],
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
    );
  }

  Widget _buildShutterButton(FulookColors colors) {
    final bool isVideo = _cameraMode == CameraMode.video;

    return GestureDetector(
      onTapDown: (_) => setState(() => _isShutterPressed = true),
      onTapUp: (_) {
        setState(() => _isShutterPressed = false);
        _onShutterTap();
      },
      onTapCancel: () => setState(() => _isShutterPressed = false),
      child: AnimatedScale(
        scale: _isShutterPressed ? 0.92 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: Container(
          width: 72,
          height: 72,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: const Color(0xFF38BDF8),
              width: 2.5,
            ),
          ),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              width: _isRecordingVideo ? 24 : 59,
              height: _isRecordingVideo ? 24 : 59,
              decoration: BoxDecoration(
                color: isVideo
                    ? const Color(0xFFEF4444)
                    : colors.shutterCore,
                borderRadius:
                    BorderRadius.circular(_isRecordingVideo ? 6 : 30),
                border: isVideo
                    ? null
                    : Border.all(
                        color: colors.shutterBorder,
                        width: 1.5,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFlipCameraButton(FulookColors colors, double iconTurns) {
    final bool canFlip =
        !_isRecordingVideo && (_isDemoMode || _cameras.length >= 2);
    return Tooltip(
      message: 'Đổi camera trước/sau',
      child: InkResponse(
        onTap: canFlip ? _switchCamera : null,
        radius: 26,
        highlightShape: BoxShape.circle,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: AnimatedOpacity(
              opacity: canFlip ? 1.0 : 0.35,
              duration: const Duration(milliseconds: 180),
              child: AnimatedRotation(
                turns: _flipIconTurns + iconTurns,
                duration: const Duration(milliseconds: 340),
                curve: Curves.easeOutCubic,
                child: Icon(
                  Icons.cameraswitch_outlined,
                  size: 26,
                  color: colors.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // Flying Capture Thumbnail Animation
  // ===========================================================================

  Widget _buildFlyingCaptureOverlay({
    required BoxConstraints constraints,
    required bool isWindowLandscape,
    required FulookColors colors,
  }) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _flyCaptureAnimController,
        builder: (context, _) {
          final t = Curves.easeInOutCubic.transform(
            _flyCaptureAnimController.value,
          );
          final startPos = Offset(
            constraints.maxWidth * 0.5,
            constraints.maxHeight * 0.42,
          );
          final endPos = isWindowLandscape
              ? Offset(constraints.maxWidth - 54, 42)
              : Offset(56, constraints.maxHeight - 54);

          final pos = Offset.lerp(startPos, endPos, t)!;
          final size = ui.lerpDouble(96.0, 44.0, t)!;
          final opacity = (1.0 - t * 0.72).clamp(0.0, 1.0);

          return Stack(
            children: [
              Positioned(
                left: pos.dx - size / 2,
                top: pos.dy - size / 2,
                width: size,
                height: size,
                child: Opacity(
                  opacity: opacity,
                  child: Container(
                    decoration: BoxDecoration(
                      color: colors.skyTint,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: colors.sky,
                        width: 2,
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x44000000),
                          blurRadius: 14,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: !kIsWeb && _flyingCapturePath != null
                        ? Image.file(
                            File(_flyingCapturePath!),
                            fit: BoxFit.cover,
                            cacheWidth: 160,
                            errorBuilder: (_, _, _) => Icon(
                              Icons.camera_alt_outlined,
                              color: colors.skyDeep,
                            ),
                          )
                        : Icon(
                            Icons.camera_alt_outlined,
                            color: colors.skyDeep,
                          ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ===========================================================================
  // Responsive Window-Landscape Shell (Web Desktop / Tablet / Landscape Viewports)
  // ===========================================================================

  Widget _buildWindowLandscapeShell({
    required FulookColors colors,
    required SettingsModel settings,
    required BoxConstraints constraints,
    required int quarterTurns,
    required double iconTurns,
  }) {
    return Row(
      children: [
        // Left compact vertical bar with the 5 borderless top icons
        Container(
          decoration: BoxDecoration(
            color: colors.bgChrome,
            border: Border(
              right: BorderSide(color: colors.hairline, width: 1),
            ),
          ),
          child: SafeArea(
            right: false,
            child: SizedBox(
              width: 54,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Flexible(
                    child: _buildTopIconSlot(
                      tooltip: 'Đèn Flash',
                      onTap: _toggleFlash,
                      iconTurns: 0,
                      enabled: _hasFlash,
                      child: _buildFlashIconContent(colors),
                    ),
                  ),
                  Flexible(
                    child: _buildTopIconSlot(
                      tooltip: 'Hẹn giờ chụp',
                      onTap: _isRecordingVideo ? null : _cycleTimer,
                      iconTurns: 0,
                      enabled: !_isRecordingVideo,
                      child: _buildTimerIconContent(colors, settings),
                    ),
                  ),
                  Flexible(
                    child: _buildTopIconSlot(
                      tooltip: 'Tỷ lệ khung hình',
                      onTap: _isRecordingVideo ? null : _cycleAspectRatio,
                      iconTurns: 0,
                      enabled: !_isRecordingVideo,
                      child: _buildAspectRatioIconContent(colors, settings),
                    ),
                  ),
                  Flexible(
                    child: _buildTopIconSlot(
                      tooltip: 'Studio Chỉnh sửa Ghim',
                      onTap: _isRecordingVideo ? null : _openStampStudio,
                      iconTurns: 0,
                      enabled: !_isRecordingVideo,
                      child: _buildStampStudioIconContent(colors),
                    ),
                  ),
                  Flexible(
                    child: _buildTopIconSlot(
                      tooltip: 'Cài đặt',
                      onTap: _isRecordingVideo ? null : _openSettings,
                      iconTurns: 0,
                      enabled: !_isRecordingVideo,
                      child: Icon(
                        Icons.settings_outlined,
                        size: 21,
                        color: colors.ink2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        // Center Expanded Viewfinder + Compact Zoom Strip
        Expanded(
          child: Column(
            children: [
              Expanded(
                child: _buildViewfinderStage(
                  colors: colors,
                  settings: settings,
                  isWindowLandscape: true,
                  quarterTurns: quarterTurns,
                  iconTurns: 0,
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: colors.bgChrome,
                  border: Border(
                    top: BorderSide(color: colors.hairline, width: 1),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  left: false,
                  right: false,
                  child: _buildZoomDialRow(colors, 0),
                ),
              ),
            ],
          ),
        ),

        // Right Control Rail (Thumbnail, Shutter, Mode, Flip)
        Container(
          decoration: BoxDecoration(
            color: colors.bgChrome,
            border: Border(
              left: BorderSide(color: colors.hairline, width: 1),
            ),
          ),
          child: SafeArea(
            left: false,
            child: SizedBox(
              width: 108,
              child: LayoutBuilder(
                builder: (context, railConstraints) {
                  return FittedBox(
                    fit: BoxFit.scaleDown,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: railConstraints.maxHeight,
                        minWidth: 108,
                        maxWidth: 108,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _buildThumbnailButton(colors, 0),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _buildShutterButton(colors),
                                const SizedBox(height: 10),
                                _buildCompactLandscapeModes(colors),
                              ],
                            ),
                            _buildFlipCameraButton(colors, 0),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactLandscapeModes(FulookColors colors) {
    const modes = <(CameraMode, String)>[
      (CameraMode.photo, 'ẢNH'),
      (CameraMode.video, 'VID'),
      (CameraMode.compare, 'SO'),
    ];
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: modes.map((entry) {
          final (mode, label) = entry;
          final active = _cameraMode == mode;
          return GestureDetector(
            onTap: _isRecordingVideo ? null : () => _switchCameraMode(mode),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 2),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: active ? colors.skyTint : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                label,
                style: TextStyle(
                  color: active ? colors.skyText : colors.muted,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  // ===========================================================================
  // Soft Daylight Permission & Error Recovery View
  // ===========================================================================

  Widget _buildPermissionRecoveryView(
    FulookColors colors,
    SettingsModel settings,
  ) {
    return Scaffold(
      backgroundColor: colors.bgChrome,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: fulookSystemUiOverlay(settings.themeMode),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    IconButton(
                      onPressed: _openStampStudio,
                      tooltip: 'Studio Chỉnh sửa Ghim',
                      icon: _buildStampStudioIconContent(colors),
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
                      icon: Icon(
                        Icons.settings_outlined,
                        color: colors.ink2,
                      ),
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
                            width: 96,
                            height: 96,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: colors.bgCard,
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(
                                color: colors.sky.withValues(alpha: 0.45),
                                width: 1.5,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: colors.skyDeep.withValues(alpha: 0.14),
                                  blurRadius: 24,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: Image.asset(
                              'assets/images/fulook_icon.png',
                              fit: BoxFit.contain,
                            ),
                          ),
                          const SizedBox(height: 22),
                          Text(
                            'Cho phép camera để bắt đầu',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: colors.ink,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            _cameraErrorMessage ??
                                'FULOOK Offline Pro cần quyền máy ảnh để chụp ảnh hiện trường và ghim tọa độ GNSS cục bộ.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: colors.ink2,
                              fontSize: 14,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 26),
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
                                final currentStatus =
                                    await Permission.camera.status;
                                if (currentStatus.isPermanentlyDenied) {
                                  await openAppSettings();
                                  return;
                                }
                                setState(() => _cameraErrorMessage = null);
                                final status = await Permission.camera.request();
                                if (status.isGranted) {
                                  await _initCameras();
                                } else if (status.isPermanentlyDenied) {
                                  await openAppSettings();
                                } else if (mounted) {
                                  setState(() {
                                    _cameraErrorMessage =
                                        'Quyền máy ảnh chưa được cấp. Vui lòng cấp quyền trong Cài đặt.';
                                  });
                                }
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: colors.skyDeep,
                                foregroundColor: Colors.white,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                elevation: 0,
                              ),
                              child: Text(
                                kIsWeb
                                    ? 'Thử lại truy cập máy ảnh'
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
                              child: OutlinedButton(
                                onPressed: () async {
                                  await openAppSettings();
                                },
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: colors.ink2,
                                  side: BorderSide(color: colors.hairline),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: const Text(
                                  'Mở Cài đặt thiết bị',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14.5,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (kIsWeb) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: TextButton.icon(
                                onPressed: () {
                                  setState(() {
                                    _isDemoMode = true;
                                    _cameraErrorMessage = null;
                                  });
                                },
                                icon: const Icon(
                                  Icons.remove_red_eye_outlined,
                                  size: 18,
                                ),
                                label: const Text(
                                  'Xem thử giao diện máy ảnh (Web Demo)',
                                ),
                                style: TextButton.styleFrom(
                                  foregroundColor: colors.skyText,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 12),
                                ),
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
}

// =============================================================================
// High-Craft Vector CustomPainters (Flash, Stamp Studio, Ghost, Grid, Level,
// Focus Reticle, and 60fps Precision Vernier Zoom Ruler)
// =============================================================================

/// Clean borderless Flash icon matching HTML spec:
/// - off: bolt with crisp diagonal slash
/// - auto: bolt with tiny sky "A"
/// - always/torch: bolt with tiny sky dot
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

    final double cx = size.width * 0.44;
    final double h = size.height;

    final bolt = Path()
      ..moveTo(cx + 1.5, h * 0.12)
      ..lineTo(cx - 5.0, h * 0.54)
      ..lineTo(cx + 0.4, h * 0.54)
      ..lineTo(cx - 1.5, h * 0.90)
      ..lineTo(cx + 5.2, h * 0.44)
      ..lineTo(cx - 0.2, h * 0.44)
      ..close();

    if (mode == FlashMode.always || mode == FlashMode.torch) {
      canvas.drawPath(
        bolt,
        Paint()
          ..color = color.withValues(alpha: 0.22)
          ..style = PaintingStyle.fill,
      );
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

/// Clean borderless Stamp Studio card/pin icon.
class _StampStudioIconPainter extends CustomPainter {
  final Color strokeColor;
  final Color accentColor;

  const _StampStudioIconPainter({
    required this.strokeColor,
    required this.accentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.65
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(2, 3.5, size.width - 4, size.height - 7),
      const Radius.circular(4),
    );
    canvas.drawRRect(rect, stroke);

    // Accent bar inside stamp card
    final accentPaint = Paint()
      ..color = accentColor
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(5.5, size.height * 0.42),
      Offset(5.5, size.height * 0.72),
      accentPaint,
    );

    // Tiny telemetry lines
    canvas.drawLine(
      Offset(9.0, size.height * 0.46),
      Offset(size.width - 5.5, size.height * 0.46),
      stroke..strokeWidth = 1.4,
    );
    canvas.drawLine(
      Offset(9.0, size.height * 0.67),
      Offset(size.width - 8.0, size.height * 0.67),
      stroke..strokeWidth = 1.4,
    );
  }

  @override
  bool shouldRepaint(covariant _StampStudioIconPainter old) =>
      old.strokeColor != strokeColor || old.accentColor != accentColor;
}

/// Clean two overlapping rounded rectangles icon for Ghost Overlay toggle.
class _GhostOverlayIconPainter extends CustomPainter {
  final Color color;

  const _GhostOverlayIconPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2;

    final backRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(2, 2, size.width * 0.58, size.height * 0.58),
      const Radius.circular(3.5),
    );
    final frontRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        size.width * 0.30,
        size.height * 0.30,
        size.width * 0.58,
        size.height * 0.58,
      ),
      const Radius.circular(3.5),
    );

    canvas.drawRRect(backRect, shadowPaint);
    canvas.drawRRect(frontRect, shadowPaint);

    final backPaint = Paint()
      ..color = color.withValues(alpha: 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    final frontPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;

    canvas.drawRRect(backRect, backPaint);
    canvas.drawRRect(frontRect, frontPaint);
  }

  @override
  bool shouldRepaint(covariant _GhostOverlayIconPainter old) =>
      old.color != color;
}

/// Crisp 0.5px Rule-of-Thirds 3×3 Grid overlay.
class _RuleOfThirdsPainter extends CustomPainter {
  const _RuleOfThirdsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.38)
      ..strokeWidth = 0.5;

    final dx1 = size.width / 3.0;
    final dx2 = size.width * 2.0 / 3.0;
    final dy1 = size.height / 3.0;
    final dy2 = size.height * 2.0 / 3.0;

    canvas.drawLine(Offset(dx1, 0), Offset(dx1, size.height), paint);
    canvas.drawLine(Offset(dx2, 0), Offset(dx2, size.height), paint);
    canvas.drawLine(Offset(0, dy1), Offset(size.width, dy1), paint);
    canvas.drawLine(Offset(0, dy2), Offset(size.width, dy2), paint);
  }

  @override
  bool shouldRepaint(covariant _RuleOfThirdsPainter oldDelegate) => false;
}

/// Live Hardware Horizon Spirit Level painter.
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
    final cx = size.width / 2.0;

    final refPaint = Paint()
      ..color = referenceColor
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;

    // Static outer left & right horizon reference ticks
    canvas.drawLine(Offset(8, cy), Offset(28, cy), refPaint);
    canvas.drawLine(
      Offset(size.width - 28, cy),
      Offset(size.width - 8, cy),
      refPaint,
    );

    canvas.save();
    canvas.translate(cx, cy);
    canvas.rotate(rollRadians);

    if (isLevel) {
      final glowPaint = Paint()
        ..color = barColor.withValues(alpha: 0.40)
        ..strokeWidth = 5.5
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0);
      canvas.drawLine(const Offset(-26, 0), const Offset(26, 0), glowPaint);
    }

    final barPaint = Paint()
      ..color = barColor
      ..strokeWidth = isLevel ? 2.1 : 1.7
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(-26, 0), const Offset(26, 0), barPaint);

    // Subtle center pivot notch
    canvas.drawCircle(
      Offset.zero,
      isLevel ? 2.4 : 1.8,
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

/// Corner-bracket sky-blue focus reticle (64×64).
class _FocusReticlePainter extends CustomPainter {
  final Color color;

  const _FocusReticlePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;

    const double leg = 13.0;
    const double pad = 2.0;
    final w = size.width;
    final h = size.height;

    final path = Path()
      // Top-left bracket
      ..moveTo(pad, pad + leg)
      ..lineTo(pad, pad)
      ..lineTo(pad + leg, pad)
      // Top-right bracket
      ..moveTo(w - pad - leg, pad)
      ..lineTo(w - pad, pad)
      ..lineTo(w - pad, pad + leg)
      // Bottom-right bracket
      ..moveTo(w - pad, h - pad - leg)
      ..lineTo(w - pad, h - pad)
      ..lineTo(w - pad - leg, h - pad)
      // Bottom-left bracket
      ..moveTo(pad + leg, h - pad)
      ..lineTo(pad, h - pad)
      ..lineTo(pad, h - pad - leg);

    canvas.drawPath(path, shadowPaint);
    canvas.drawPath(path, paint);

    // Tiny center crosshair dot
    canvas.drawCircle(
      Offset(w / 2, h / 2),
      1.8,
      Paint()..color = color.withValues(alpha: 0.9),
    );
  }

  @override
  bool shouldRepaint(covariant _FocusReticlePainter old) => old.color != color;
}

/// Silky 60fps Precision Vernier Ruler painter with logarithmic major/minor
/// ticks scrolling smoothly under a fixed sky-blue center indicator needle.
class _VernierDialPainter extends CustomPainter {
  final double currentZoom;
  final double minZoom;
  final double maxZoom;
  final Color majorTickColor;
  final Color minorTickColor;
  final Color needleColor;

  const _VernierDialPainter({
    required this.currentZoom,
    required this.minZoom,
    required this.maxZoom,
    required this.majorTickColor,
    required this.minorTickColor,
    required this.needleColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (maxZoom <= minZoom + 0.01) return;

    final cx = size.width / 2.0;
    final bottomY = size.height - 2.0;

    final octaves = math.log(maxZoom / minZoom) / math.ln2;
    final double pxPerOctave = 115.0;
    final int ticksPerOctave = 10;
    final int totalTicks = math.max(10, (octaves * ticksPerOctave).round());

    final denom = math.log(maxZoom / minZoom);
    final currentU =
        (math.log(currentZoom.clamp(minZoom, maxZoom) / minZoom) / denom)
            .clamp(0.0, 1.0);
    final double trackWidth = octaves * pxPerOctave;
    final double currentTrackX = currentU * trackWidth;

    final minorPaint = Paint()
      ..color = minorTickColor
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;

    final majorPaint = Paint()
      ..color = majorTickColor
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i <= totalTicks; i++) {
      final double u = i / totalTicks;
      final double x = cx + (u * trackWidth - currentTrackX);
      if (x < -4 || x > size.width + 4) continue;

      final bool isMajor = i % 5 == 0;
      final double tickHeight = isMajor ? 13.0 : 7.0;
      canvas.drawLine(
        Offset(x, bottomY - tickHeight),
        Offset(x, bottomY),
        isMajor ? majorPaint : minorPaint,
      );
    }

    // Fixed center sky-blue precision indicator needle
    final needlePaint = Paint()
      ..color = needleColor
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(cx, 1.5),
      Offset(cx, bottomY),
      needlePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _VernierDialPainter old) =>
      old.currentZoom != currentZoom ||
      old.minZoom != minZoom ||
      old.maxZoom != maxZoom ||
      old.majorTickColor != majorTickColor ||
      old.minorTickColor != minorTickColor ||
      old.needleColor != needleColor;
}
