import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/settings_model.dart';
import '../services/location_service.dart';
import '../services/storage_service.dart';
import '../services/watermark_service.dart';
import 'gallery_screen.dart';
import 'settings_screen.dart';

/// Operating mode for the camera: Still photos or Video recording.
enum CameraMode { photo, video }

/// Computed layout metrics for the camera screen ensuring zero overlap across
/// all aspect ratios (4:3, 16:9, 1:1, Full) and device form factors.
class _CameraLayoutGeometry {
  final bool isWindowLandscape;
  final Rect vfRect;
  final double topHudHeight;
  final double bottomDockHeight;
  final double rightRailWidth;
  final double zoomTop;
  final double zoomBottomFromScreenBottom;
  final bool isZoomInsideViewfinder;
  final double safeTop;
  final double safeBottom;
  final double safeLeft;
  final double safeRight;

  const _CameraLayoutGeometry({
    required this.isWindowLandscape,
    required this.vfRect,
    required this.topHudHeight,
    required this.bottomDockHeight,
    required this.rightRailWidth,
    required this.zoomTop,
    required this.zoomBottomFromScreenBottom,
    required this.isZoomInsideViewfinder,
    required this.safeTop,
    required this.safeBottom,
    required this.safeLeft,
    required this.safeRight,
  });
}

/// Flagship native camera screen for Fulook.
/// Features portrait-locked viewfinder stability with automatic hardware tilt
/// detection, 1:1 watermark preview parity, real compass heading, and native
/// Android GPS watermark video burn-in.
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

  static const double _kZoomCapsuleHeight = 38.0;

  /// High-contrast drop shadows for crisp watermark legibility over any surface.
  static const List<Shadow> _kWatermarkShadows = [
    Shadow(color: Colors.black, offset: Offset(1.5, 1.5), blurRadius: 4.0),
    Shadow(color: Colors.black, offset: Offset(-1.0, -1.0), blurRadius: 3.0),
    Shadow(color: Colors.black87, offset: Offset(1.0, -1.0), blurRadius: 3.0),
    Shadow(color: Colors.black87, offset: Offset(-1.0, 1.0), blurRadius: 3.0),
  ];

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;
  bool get _isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  List<CameraDescription> _cameras = [];
  CameraController? _controller;
  int _selectedCameraIndex = 0;
  bool _isCameraInitialized = false;
  bool _isCameraBusy = false;
  bool _isInitializingCamera = false;
  bool _isDemoMode = false;
  String? _cameraErrorMessage;

  // Hardware tilt orientation (works even when Android Auto-Rotate is OFF)
  StreamSubscription<dynamic>? _orientationSub;
  int? _nativeQuarterTurns;
  DeviceOrientation? _lastReportedOrientation;
  double _animatedRotationTurns = 0.0;
  int _lastEffectiveQuarterTurns = 0;

  // Camera mode: photo or video
  CameraMode _cameraMode = CameraMode.photo;

  // Video recording & background watermark burn-in state
  bool _isRecordingVideo = false;
  bool _isProcessingVideo = false;
  int _recordingSeconds = 0;
  Timer? _recordingTimer;
  late AnimationController _recordingPulseAnimController;
  Position? _videoStartPosition;
  String? _videoStartAddress;
  double? _videoStartHeading;
  DateTime? _videoStartTimestamp;
  SettingsModel? _videoStartSettings;

  // Flash state (rear lenses only)
  FlashMode _currentFlashMode = FlashMode.off;

  bool get _hasFlash {
    if (_cameras.isEmpty || _selectedCameraIndex >= _cameras.length) {
      return true;
    }
    return _cameras[_selectedCameraIndex].lensDirection ==
        CameraLensDirection.back;
  }

  // Tap-to-focus indicator
  Offset? _focusPoint;
  late AnimationController _focusAnimController;
  late Animation<double> _focusScaleAnim;
  late Animation<double> _focusOpacityAnim;

  // Shutter tactile animation & feedback
  bool _isShutterPressed = false;
  bool _isCapturing = false;
  late AnimationController _shutterFlashAnimController;
  late Animation<double> _shutterFlashOpacityAnim;

  // Camera switch animation
  late AnimationController _switchAnimController;

  // Latest saved media thumbnail (validated asynchronously, zero sync I/O in build)
  String? _latestThumbnailPath;
  bool _hasValidThumbnail = false;

  // Live clock timer for on-screen watermark preview
  Timer? _clockTimer;
  DateTime _currentTimestamp = DateTime.now();

  // Location & compass service listeners
  StreamSubscription<GpsStatus>? _gpsStatusSub;
  StreamSubscription<Position>? _positionSub;
  StreamSubscription<String?>? _addressSub;
  StreamSubscription<double?>? _headingSub;
  GpsStatus _gpsStatus = GpsStatus.searching;
  Position? _currentPosition;
  String? _currentAddress;
  double? _compassHeading;

  // Zoom state
  double _currentZoomLevel = 1.0;
  double _minZoomLevel = 1.0;
  double _maxZoomLevel = 1.0;
  double _baseScale = 1.0;
  bool _showZoomIndicator = false;
  Timer? _zoomIndicatorTimer;

  // Self-timer countdown state
  int _countdownRemaining = 0;
  Timer? _countdownTimer;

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Lock CameraScreen window to portrait on mobile (Samsung / iPhone / Pixel UX)
    // while hardware orientation sensors smoothly rotate controls & captures.
    _lockPortraitOrientation();
    _initOrientationSensor();

    // Focus reticle animation
    _focusAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _focusScaleAnim = Tween<double>(begin: 1.45, end: 1.0).animate(
      CurvedAnimation(
        parent: _focusAnimController,
        curve: const Interval(0.0, 0.28, curve: Curves.easeOutCubic),
      ),
    );
    _focusOpacityAnim = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _focusAnimController,
        curve: const Interval(0.70, 1.0, curve: Curves.easeIn),
      ),
    );

    // Shutter blink flash animation
    _shutterFlashAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      value: 1.0,
    );
    _shutterFlashOpacityAnim = Tween<double>(begin: 0.80, end: 0.0).animate(
      CurvedAnimation(
        parent: _shutterFlashAnimController,
        curve: Curves.easeOutQuad,
      ),
    );

    // Camera flip rotation animation
    _switchAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );

    // Recording pulse animation (started ONLY while actively recording video)
    _recordingPulseAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
      value: 1.0,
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
    _loadLatestThumbnail();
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
          debugPrint('Orientation EventChannel unavailable, using fallback: $err');
        },
      );
    } catch (e) {
      debugPrint('Orientation EventChannel setup skipped: $e');
    }
  }

  void _initServices() {
    final locService = LocationService.instance;
    _gpsStatus = locService.gpsStatus;
    _currentPosition = locService.currentPosition;
    _currentAddress = locService.currentAddress;
    _compassHeading = locService.compassHeading;

    _gpsStatusSub = locService.statusStream.listen((status) {
      if (mounted) {
        setState(() => _gpsStatus = status);
      }
    });

    _positionSub = locService.positionStream.listen((pos) {
      if (mounted) {
        setState(() => _currentPosition = pos);
      }
    });

    _addressSub = locService.addressStream.listen((addr) {
      if (mounted) {
        setState(() => _currentAddress = addr);
      }
    });

    _headingSub = locService.headingStream.listen((heading) {
      if (mounted) {
        setState(() => _compassHeading = heading);
      }
    });

    SettingsController.instance.addListener(_onSettingsChanged);
    if (!SettingsController.instance.isLoaded) {
      SettingsController.instance.load();
    }
  }

  void _onSettingsChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadLatestThumbnail() async {
    if (kIsWeb) return;
    try {
      final latest = await StorageService.instance.getLatestPhotoPath();
      final exists = latest != null && await File(latest).exists();
      if (mounted) {
        setState(() {
          _latestThumbnailPath = exists ? latest : null;
          _hasValidThumbnail = exists;
        });
      }
    } catch (e) {
      debugPrint('Error loading latest thumbnail: $e');
    }
  }

  Future<void> _initCameras() async {
    try {
      if (!kIsWeb) {
        // Request camera permission independently so microphone never blocks preview
        final cameraStatus = await Permission.camera.request();
        if (!cameraStatus.isGranted) {
          if (mounted) {
            setState(() {
              _cameraErrorMessage =
                  'Cần cấp quyền máy ảnh để xem trước và chụp ảnh.';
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
    if (_isInitializingCamera) return;
    _isInitializingCamera = true;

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

      if (!mounted) return;

      // Enable audio seamlessly if microphone permission is already granted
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
        debugPrint('Camera init failed ($e), retrying with medium/no-audio');
        await newController.dispose();
        newController = CameraController(
          cameraDescription,
          ResolutionPreset.medium,
          enableAudio: false,
        );
        await newController.initialize();
      }

      if (!mounted) {
        await newController.dispose();
        return;
      }

      newController.addListener(_onCameraControllerChanged);

      // Continuous hardware autofocus & autoexposure
      try {
        await newController.setFocusMode(FocusMode.auto);
      } catch (_) {}
      try {
        await newController.setExposureMode(ExposureMode.auto);
      } catch (_) {}

      // Apply flash mode safely (front cameras lack LED flash)
      final bool isBackLens =
          cameraDescription.lensDirection == CameraLensDirection.back;
      if (isBackLens) {
        final effectiveFlash = _currentFlashMode == FlashMode.torch
            ? FlashMode.always
            : _currentFlashMode;
        try {
          await newController.setFlashMode(effectiveFlash);
        } catch (flashError) {
          debugPrint('Flash mode unsupported on lens: $flashError');
        }
      } else {
        try {
          await newController.setFlashMode(FlashMode.off);
        } catch (_) {}
      }

      // Query hardware zoom bounds and reset cleanly to 1.0x when changing lenses
      try {
        final minZ = await newController.getMinZoomLevel();
        final maxZ = await newController.getMaxZoomLevel();
        _minZoomLevel = minZ;
        _maxZoomLevel = maxZ > minZ ? maxZ : minZ;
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
    final isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;
    if (isCurrentRoute) {
      _lockPortraitOrientation();
    }

    LocationService.instance.startCompass();
    LocationService.instance.checkAndRequestPermission();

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
    _zoomIndicatorTimer?.cancel();
    _recordingTimer?.cancel();
    _recordingPulseAnimController.dispose();
    _clockTimer?.cancel();
    _countdownTimer?.cancel();
    _gpsStatusSub?.cancel();
    _positionSub?.cancel();
    _addressSub?.cancel();
    _headingSub?.cancel();
    _focusAnimController.dispose();
    _shutterFlashAnimController.dispose();
    _switchAnimController.dispose();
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
    final turns = _effectiveQuarterTurnsFor(isWindowLandscape);

    DeviceOrientation target;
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
        target = isWindowLandscape
            ? DeviceOrientation.landscapeLeft
            : DeviceOrientation.portraitUp;
        break;
    }

    try {
      await _controller!.lockCaptureOrientation(target);
    } catch (_) {}
  }

  /// Toggle flash mode: off -> auto -> on -> off
  Future<void> _toggleFlash() async {
    if (_controller == null || !_isCameraInitialized || !_hasFlash) return;
    HapticFeedback.selectionClick();

    FlashMode nextMode;
    switch (_currentFlashMode) {
      case FlashMode.off:
        nextMode = FlashMode.auto;
        break;
      case FlashMode.auto:
        nextMode = FlashMode.always;
        break;
      case FlashMode.always:
      case FlashMode.torch:
        nextMode = FlashMode.off;
        break;
    }

    try {
      final hardwareMode = (_cameraMode == CameraMode.video &&
              _isRecordingVideo &&
              nextMode == FlashMode.always)
          ? FlashMode.torch
          : nextMode;
      await _controller!.setFlashMode(hardwareMode);
      if (mounted) {
        setState(() {
          _currentFlashMode = nextMode;
        });
      }
    } catch (e) {
      debugPrint('Failed to set flash mode: $e');
    }
  }

  /// Flip between front and rear cameras
  Future<void> _switchCamera() async {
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

    _switchAnimController.forward(from: 0.0);

    final nextIndex = (_selectedCameraIndex + 1) % _cameras.length;
    _selectedCameraIndex = nextIndex;
    await _setupCameraController(_cameras[nextIndex]);
  }

  /// Tap-to-focus on preview strictly clamped within active viewfinder bounds
  Future<void> _handleViewfinderTap(TapUpDetails details, Rect vfRect) async {
    final localOffset = details.localPosition;
    final double clampedDx = localOffset.dx.clamp(36.0, math.max(36.0, vfRect.width - 36.0));
    final double clampedDy = localOffset.dy.clamp(36.0, math.max(36.0, vfRect.height - 36.0));

    setState(() {
      _focusPoint = Offset(vfRect.left + clampedDx, vfRect.top + clampedDy);
    });
    _focusAnimController.forward(from: 0.0);

    if (_controller == null || !_isCameraInitialized || _isDemoMode) return;

    final double x = (localOffset.dx / vfRect.width).clamp(0.0, 1.0);
    final double y = (localOffset.dy / vfRect.height).clamp(0.0, 1.0);

    try {
      try {
        await _controller!.setFocusMode(FocusMode.auto);
      } catch (_) {}
      await _controller!.setFocusPoint(Offset(x, y));
      try {
        await _controller!.setExposureMode(ExposureMode.auto);
      } catch (_) {}
      await _controller!.setExposurePoint(Offset(x, y));
    } catch (e) {
      debugPrint('Tap to focus error: $e');
    }
  }

  void _handleScaleStart(ScaleStartDetails details) {
    _baseScale = _currentZoomLevel;
  }

  Future<void> _handleScaleUpdate(ScaleUpdateDetails details) async {
    if (_controller == null || !_isCameraInitialized) return;
    if (_maxZoomLevel <= _minZoomLevel) return;
    final newZoom =
        (_baseScale * details.scale).clamp(_minZoomLevel, _maxZoomLevel);
    if ((newZoom - _currentZoomLevel).abs() > 0.02) {
      await _onZoomChanged(newZoom);
    }
  }

  Future<void> _onZoomChanged(double newZoom) async {
    if (_controller == null || !_isCameraInitialized) return;

    final clampedZoom = newZoom.clamp(_minZoomLevel, _maxZoomLevel);
    _currentZoomLevel = clampedZoom;

    try {
      await _controller!.setZoomLevel(_currentZoomLevel);
    } catch (e) {
      debugPrint('Error setting zoom level: $e');
    }

    _zoomIndicatorTimer?.cancel();
    if (mounted) {
      setState(() {
        _showZoomIndicator = true;
      });
    }

    _zoomIndicatorTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) {
        setState(() {
          _showZoomIndicator = false;
        });
      }
    });
  }

  /// Dynamically compute hardware-supported quick zoom levels with zero duplicates.
  List<double> _getAvailableZoomLevels() {
    if (_maxZoomLevel <= _minZoomLevel + 0.05) return const [];
    final levels = <double>[];

    // Ultra-wide support (< 0.85x)
    if (_minZoomLevel < 0.85) {
      final ultraWide = _minZoomLevel <= 0.55
          ? 0.5
          : (_minZoomLevel <= 0.65
              ? 0.6
              : double.parse(_minZoomLevel.toStringAsFixed(1)));
      levels.add(ultraWide.clamp(_minZoomLevel, _maxZoomLevel));
    }

    if (_minZoomLevel <= 1.0 && _maxZoomLevel >= 1.0) {
      levels.add(1.0);
    } else if (levels.isEmpty) {
      levels.add(double.parse(_minZoomLevel.toStringAsFixed(1)));
    }

    if (_maxZoomLevel >= 2.0) levels.add(2.0);
    if (_maxZoomLevel >= 5.0) levels.add(5.0);
    if (_maxZoomLevel >= 10.0) levels.add(10.0);

    return levels;
  }

  Future<void> _switchCameraMode(CameraMode mode) async {
    if (_countdownRemaining > 0) {
      _cancelCountdown();
    }
    if (_cameraMode == mode || _isRecordingVideo || _isCapturing) return;

    HapticFeedback.selectionClick();
    setState(() {
      _cameraMode = mode;
    });

    if (mode == CameraMode.video && !kIsWeb) {
      final micStatus = await Permission.microphone.request();
      // If mic was just granted and controller started without audio, enable audio cleanly
      if (micStatus.isGranted &&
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
    if (_cameraMode == CameraMode.photo) {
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
    } else {
      _toggleVideoRecording();
    }
  }

  Future<void> _toggleVideoRecording() async {
    if (_isDemoMode) {
      HapticFeedback.mediumImpact();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Quay video không khả dụng ở chế độ xem thử Demo.'),
          ),
        );
      }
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
      if (!kIsWeb) {
        await Permission.microphone.request();
      }

      await _applyCaptureOrientationLock();

      // Turn on continuous torch LED during video recording if flash is set to On
      if (_hasFlash &&
          (_currentFlashMode == FlashMode.always ||
              _currentFlashMode == FlashMode.torch)) {
        try {
          await _controller!.setFlashMode(FlashMode.torch);
        } catch (_) {}
      }

      // Snapshot exact GPS / compass / address / settings at recording start
      final loc = LocationService.instance;
      final pos = _currentPosition ?? loc.currentPosition;
      _videoStartPosition = pos;
      _videoStartAddress = _currentAddress ?? loc.currentAddress;
      _videoStartHeading = _compassHeading ?? loc.effectiveHeading(pos);
      _videoStartTimestamp = DateTime.now();
      _videoStartSettings = SettingsController.instance.settings;

      HapticFeedback.heavyImpact();
      await _controller!.startVideoRecording();

      _recordingSeconds = 0;
      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) {
          setState(() {
            _recordingSeconds++;
          });
        }
      });

      _recordingPulseAnimController.repeat(reverse: true);

      if (mounted) {
        setState(() {
          _isRecordingVideo = true;
        });
      }
    } catch (e) {
      debugPrint('Error starting video recording: $e');
      // Ensure torch is turned off if recording failed to start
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Không thể bắt đầu quay video: $e'),
            backgroundColor: const Color(0xFFE53935),
          ),
        );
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
      setState(() {
        _isCameraBusy = true;
      });
    }

    XFile? recordedFile;
    try {
      recordedFile = await _controller!.stopVideoRecording();
    } catch (e) {
      debugPrint('Error stopping video recording: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Không thể dừng quay video: $e'),
            backgroundColor: const Color(0xFFE53935),
          ),
        );
      }
    } finally {
      // Restore LED flash (turn off torch immediately when recording finishes)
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

    // Use recording-start snapshot, filling in fresher GPS/address if locked mid-recording
    final loc = LocationService.instance;
    final position =
        _videoStartPosition ?? _currentPosition ?? loc.currentPosition;
    final address =
        _videoStartAddress ?? _currentAddress ?? loc.currentAddress;
    final compassHeading =
        _videoStartHeading ?? _compassHeading ?? loc.effectiveHeading(position);
    final timestamp = _videoStartTimestamp ?? DateTime.now();
    final settings =
        _videoStartSettings ?? SettingsController.instance.settings;

    _videoStartPosition = null;
    _videoStartAddress = null;
    _videoStartHeading = null;
    _videoStartTimestamp = null;
    _videoStartSettings = null;

    // Non-blocking background burn-in & persistence
    unawaited(
      _processAndSaveVideoInBackground(
        rawVideoPath: recordedFile.path,
        settings: settings,
        position: position,
        address: address,
        compassHeading: compassHeading,
        timestamp: timestamp,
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
    required DateTime timestamp,
  }) async {
    if (mounted) {
      setState(() => _isProcessingVideo = true);
    }

    File? overlayPng;
    File? tempOutFile;
    File? burnedTempFile;
    File finalVideoFile = File(rawVideoPath);
    bool didBurnIn = false;

    try {
      if (_isAndroid) {
        try {
          overlayPng = await WatermarkService.instance.renderWatermarkOverlayPng(
            settings: settings,
            position: position,
            address: address,
            compassHeading: compassHeading,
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

      final metadata = VideoMetadata(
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
      );

      final savedVideo = await StorageService.instance.saveVideo(
        finalVideoFile,
        metadata: metadata,
      );

      // Remove temporary camera recording file once safely copied into permanent storage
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
        });
      }
      HapticFeedback.mediumImpact();
    } catch (e) {
      debugPrint('Error saving recorded video: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Không thể lưu video: $e'),
            backgroundColor: const Color(0xFFE53935),
          ),
        );
      }
    } finally {
      // Clean up temporary PNG and any intermediate/partial transcoded MP4 file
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
        setState(() => _isProcessingVideo = false);
      } else {
        _isProcessingVideo = false;
      }
    }
  }

  void _startCountdown(int seconds) {
    setState(() => _countdownRemaining = seconds);
    HapticFeedback.mediumImpact();

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_countdownRemaining <= 1) {
        t.cancel();
        setState(() => _countdownRemaining = 0);
        _capturePhoto();
      } else {
        setState(() => _countdownRemaining--);
        HapticFeedback.lightImpact();
      }
    });
  }

  void _cancelCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (mounted && _countdownRemaining != 0) {
      setState(() => _countdownRemaining = 0);
      HapticFeedback.lightImpact();
    }
  }

  /// Main shutter capture routine: instant capture (<200ms unblock) + async stamp & save.
  Future<void> _capturePhoto() async {
    if (_isDemoMode) {
      HapticFeedback.heavyImpact();
      _shutterFlashAnimController.forward(from: 0.0);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đã chụp ảnh mô phỏng thành công!'),
            backgroundColor: Color(0xFF2563EB),
          ),
        );
      }
      return;
    }

    if (_controller == null ||
        !_isCameraInitialized ||
        _isCapturing ||
        _isCameraBusy) {
      return;
    }

    setState(() {
      _isCapturing = true;
    });

    HapticFeedback.heavyImpact();
    _shutterFlashAnimController.forward(from: 0.0);

    try {
      await _applyCaptureOrientationLock();

      final XFile rawFile = await _controller!.takePicture();
      HapticFeedback.mediumImpact();

      final loc = LocationService.instance;
      final position = _currentPosition ?? loc.currentPosition;
      final address = _currentAddress ?? loc.currentAddress;
      final compassHeading = _compassHeading ?? loc.effectiveHeading(position);
      final settings = SettingsController.instance.settings;
      final timestamp = DateTime.now();

      if (mounted) {
        setState(() {
          _isCapturing = false;
        });
      }

      unawaited(
        _processAndSavePhotoInBackground(
          rawFilePath: rawFile.path,
          settings: settings,
          position: position,
          address: address,
          compassHeading: compassHeading,
          timestamp: timestamp,
        ),
      );
    } catch (e) {
      debugPrint('Photo capture failed: $e');
      if (mounted) {
        setState(() {
          _isCapturing = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Không thể chụp ảnh: $e'),
            backgroundColor: const Color(0xFFE53935),
          ),
        );
      }
    }
  }

  Future<void> _processAndSavePhotoInBackground({
    required String rawFilePath,
    required SettingsModel settings,
    Position? position,
    String? address,
    double? compassHeading,
    required DateTime timestamp,
  }) async {
    try {
      final stampedFile = await WatermarkService.instance.applyWatermark(
        imagePath: rawFilePath,
        settings: settings,
        position: position,
        address: address,
        compassHeading: compassHeading,
        timestamp: timestamp,
      );

      final savedFile = await StorageService.instance.savePhoto(stampedFile);

      // Clean up temporary stamped cache file once copied to permanent storage
      if (!kIsWeb && stampedFile.path != savedFile.path) {
        try {
          if (await stampedFile.exists()) {
            await stampedFile.delete();
          }
        } catch (_) {}
      }

      if (mounted) {
        setState(() {
          _latestThumbnailPath = savedFile.path;
          _hasValidThumbnail = true;
        });
      }
    } catch (e) {
      debugPrint('Background photo watermark/save failed: $e');
    }
  }

  Future<void> _openGallery() async {
    if (_isRecordingVideo) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.lightImpact();

    await _unlockAllOrientations();
    try {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const GalleryScreen()),
      );
    } finally {
      if (mounted) {
        await _lockPortraitOrientation();
        _loadLatestThumbnail();
      }
    }
  }

  Future<void> _openSettings() async {
    if (_isRecordingVideo) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.lightImpact();

    await _unlockAllOrientations();
    try {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SettingsScreen()),
      );
    } finally {
      if (mounted) {
        await _lockPortraitOrientation();
        await SettingsController.instance.load();
        if (mounted) setState(() {});
      }
    }
  }

  /// Compute exact non-overlapping viewfinder, zoom capsule, and watermark bounds.
  _CameraLayoutGeometry _computeLayout(
    BoxConstraints constraints,
    EdgeInsets padding,
    bool hasZoomPills,
  ) {
    final screenWidth = constraints.maxWidth;
    final screenHeight = constraints.maxHeight;
    final isWindowLandscape = screenWidth > screenHeight;
    final settings = SettingsController.instance.settings;
    final pRatio = settings.aspectRatio.portraitRatio;

    if (!isWindowLandscape) {
      final topHudHeight = padding.top + 54.0;
      final bottomDockHeight = padding.bottom + 150.0;
      final bottomDockTop = screenHeight - bottomDockHeight;
      final zoomStripHeight = hasZoomPills ? (_kZoomCapsuleHeight + 14.0) : 0.0;

      Rect vfRect;
      if (pRatio == null) {
        vfRect = Rect.fromLTWH(0, 0, screenWidth, screenHeight);
      } else {
        double vfWidth = screenWidth;
        double vfHeight = screenWidth / pRatio;
        if (vfHeight > screenHeight) {
          vfHeight = screenHeight;
          vfWidth = screenHeight * pRatio;
        }
        final vfLeft = (screenWidth - vfWidth) / 2.0;

        final stageWithZoomBelow =
            bottomDockTop - zoomStripHeight - topHudHeight;
        final stageWithoutZoom = bottomDockTop - topHudHeight;

        double vfTop;
        if (vfHeight <= stageWithZoomBelow) {
          // Fits cleanly between Top HUD and the black Zoom strip (4:3 on 20:9, 1:1 on all phones)
          vfTop = topHudHeight + (stageWithZoomBelow - vfHeight) / 2.0;
        } else if (vfHeight <= stageWithoutZoom) {
          // Fits between Top HUD and Bottom Dock (4:3 on compact 18:9 phones)
          vfTop = topHudHeight + (stageWithoutZoom - vfHeight) / 2.0;
        } else {
          // Tall 16:9 frame extending smoothly behind translucent HUD & dock
          vfTop = ((screenHeight - vfHeight) / 2.0)
              .clamp(0.0, math.max(0.0, screenHeight - vfHeight));
        }

        vfRect = Rect.fromLTWH(vfLeft, vfTop, vfWidth, vfHeight);
      }

      // Position zoom capsule: EITHER 100% on black below vfRect OR 100% inside vfRect.
      // NEVER straddling the bottom border of the viewfinder!
      final gapBelowVf = bottomDockTop - vfRect.bottom;
      final bool isZoomInside;
      final double zoomTop;
      final double zoomBottomFromScreenBottom;

      if (gapBelowVf >= _kZoomCapsuleHeight + 8.0) {
        isZoomInside = false;
        zoomTop = vfRect.bottom + (gapBelowVf - _kZoomCapsuleHeight) / 2.0;
        zoomBottomFromScreenBottom =
            screenHeight - (zoomTop + _kZoomCapsuleHeight);
      } else {
        isZoomInside = true;
        final effectiveBottomEdge = math.min(vfRect.bottom, bottomDockTop);
        final zoomBottom = effectiveBottomEdge - 12.0;
        zoomTop = zoomBottom - _kZoomCapsuleHeight;
        zoomBottomFromScreenBottom = screenHeight - zoomBottom;
      }

      final minDim = math.min(vfRect.width, vfRect.height);
      final margin = (minDim * 0.04).clamp(12.0, 24.0);

      final topOverlap = math.max(0.0, topHudHeight - vfRect.top);
      final safeTop = topOverlap > 0 ? math.max(margin, topOverlap + 8.0) : margin;

      final bottomObstacleTop =
          (hasZoomPills && isZoomInside) ? (zoomTop - 8.0) : bottomDockTop;
      final bottomOverlap = math.max(0.0, vfRect.bottom - bottomObstacleTop);
      final safeBottom =
          bottomOverlap > 0 ? math.max(margin, bottomOverlap + 4.0) : margin;

      return _CameraLayoutGeometry(
        isWindowLandscape: false,
        vfRect: vfRect,
        topHudHeight: topHudHeight,
        bottomDockHeight: bottomDockHeight,
        rightRailWidth: 0,
        zoomTop: zoomTop,
        zoomBottomFromScreenBottom: zoomBottomFromScreenBottom,
        isZoomInsideViewfinder: isZoomInside,
        safeTop: safeTop,
        safeBottom: safeBottom,
        safeLeft: margin,
        safeRight: margin,
      );
    }

    // Window-Landscape layout (Web desktop / tablet / test viewport)
    final topHudHeight = padding.top + 52.0;
    final rightRailWidth = padding.right + 104.0;
    final bottomStripHeight = padding.bottom + 54.0;

    Rect vfRect;
    if (pRatio == null) {
      vfRect = Rect.fromLTWH(0, 0, screenWidth, screenHeight);
    } else {
      final effectiveRatio = 1.0 / pRatio;
      final availW = math.max(120.0, screenWidth - rightRailWidth - 16.0);
      final availH = math.max(120.0, screenHeight - topHudHeight - bottomStripHeight);

      double vfH = availH;
      double vfW = vfH * effectiveRatio;
      if (vfW > availW) {
        vfW = availW;
        vfH = vfW / effectiveRatio;
      }
      final vfLeft = (screenWidth - rightRailWidth - vfW) / 2.0;
      final vfTop = topHudHeight + (availH - vfH) / 2.0;
      vfRect = Rect.fromLTWH(vfLeft.clamp(0.0, screenWidth), vfTop, vfW, vfH);
    }

    final minDim = math.min(vfRect.width, vfRect.height);
    final margin = (minDim * 0.04).clamp(12.0, 24.0);

    final topOverlap = math.max(0.0, topHudHeight - vfRect.top);
    final bottomOverlap =
        math.max(0.0, vfRect.bottom - (screenHeight - bottomStripHeight));
    final rightOverlap =
        math.max(0.0, vfRect.right - (screenWidth - rightRailWidth));

    return _CameraLayoutGeometry(
      isWindowLandscape: true,
      vfRect: vfRect,
      topHudHeight: topHudHeight,
      bottomDockHeight: bottomStripHeight,
      rightRailWidth: rightRailWidth,
      zoomTop: screenHeight - bottomStripHeight,
      zoomBottomFromScreenBottom: padding.bottom + 12.0,
      isZoomInsideViewfinder: false,
      safeTop: topOverlap > 0 ? math.max(margin, topOverlap + 6.0) : margin,
      safeBottom:
          bottomOverlap > 0 ? math.max(margin, bottomOverlap + 6.0) : margin,
      safeLeft: margin,
      safeRight:
          rightOverlap > 0 ? math.max(margin, rightOverlap + 6.0) : margin,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_cameraErrorMessage != null) {
      return _buildDedicatedPermissionView();
    }

    final padding = MediaQuery.paddingOf(context);
    final hasZoomPills = _getAvailableZoomLevels().length > 1;

    return Scaffold(
      backgroundColor: Colors.black,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final layout = _computeLayout(constraints, padding, hasZoomPills);
            final quarterTurns =
                _effectiveQuarterTurnsFor(layout.isWindowLandscape);
            final iconTurns =
                layout.isWindowLandscape ? 0.0 : _animatedRotationTurns;

            return Stack(
              fit: StackFit.expand,
              children: [
                // 1. Live Camera Viewfinder (Tap-to-Focus + Pinch-to-Zoom)
                _buildCameraViewfinder(layout),

                // 2. Crisp 3x3 Rule-of-Thirds Grid Overlay
                _buildRuleOfThirdsGrid(layout.vfRect),

                // 3. Live Watermark Preview (1:1 corner & style match with captured media)
                _buildLiveWatermarkPreview(layout, quarterTurns),

                // 4. Animated Tap-to-Focus Reticle
                _buildFocusRing(),

                // 5. Top Symmetrical HUD (Only circular icons rotate; GPS/Timer stay horizontal!)
                _buildTopHud(padding, iconTurns),

                // 6. Non-blocking Video Watermark Processing Status Pill
                if (_isProcessingVideo) _buildVideoProcessingPill(layout),

                // 7. Floating Live Pinch-to-Zoom Badge
                _buildLiveZoomIndicatorOverlay(layout, constraints.maxHeight),

                // 8. Responsive Controls: Portrait Bottom Dock + Zoom vs Landscape Rail
                if (!layout.isWindowLandscape) ...[
                  if (hasZoomPills)
                    Positioned(
                      bottom: layout.zoomBottomFromScreenBottom,
                      left: 0,
                      right: 0,
                      child: Center(child: _buildQuickZoomPills(iconTurns)),
                    ),
                  _buildPortraitBottomDock(
                    layout,
                    padding,
                    constraints.maxHeight,
                    iconTurns,
                  ),
                ] else ...[
                  _buildLandscapeRightRail(layout, padding),
                  _buildLandscapeBottomBar(layout, padding, hasZoomPills),
                ],

                // 9. Mechanical Shutter Flash Overlay
                _buildShutterFlashOverlay(),

                // 10. Self-Timer Countdown Overlay
                _buildCountdownOverlay(iconTurns),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Responsive live camera viewfinder with zero aspect ratio distortion.
  Widget _buildCameraViewfinder(_CameraLayoutGeometry layout) {
    final vfRect = layout.vfRect;

    if (_isDemoMode) {
      return Positioned.fromRect(
        rect: vfRect,
        child: GestureDetector(
          onTapUp: (details) => _handleViewfinderTap(details, vfRect),
          behavior: HitTestBehavior.opaque,
          child: Container(
            decoration: const BoxDecoration(
              gradient: RadialGradient(
                center: Alignment.center,
                radius: 0.9,
                colors: [
                  Color(0xFF1E293B),
                  Color(0xFF090D14),
                ],
              ),
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    'assets/images/fulook_icon.png',
                    width: 64,
                    height: 64,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B).withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF334155)),
                    ),
                    child: const Text(
                      'KÍNH NGẮM XEM TRƯỚC (DEMO MODE)',
                      style: TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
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

    if (!_isCameraInitialized || _controller == null) {
      return Positioned.fromRect(
        rect: vfRect,
        child: const Center(
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            valueColor: AlwaysStoppedAnimation<Color>(Colors.white70),
          ),
        ),
      );
    }

    final controller = _controller!;
    double previewW = vfRect.width;
    double previewH = vfRect.height;
    final previewSize = controller.value.previewSize;
    if (previewSize != null && previewSize.width > 0 && previewSize.height > 0) {
      if (kIsWeb || layout.isWindowLandscape) {
        previewW = previewSize.width;
        previewH = previewSize.height;
      } else {
        // Mobile sensors report landscape dimensions; swap for portrait window
        previewW = previewSize.height;
        previewH = previewSize.width;
      }
    }

    return Positioned.fromRect(
      rect: vfRect,
      child: ClipRect(
        child: GestureDetector(
          onTapUp: (details) => _handleViewfinderTap(details, vfRect),
          onScaleStart: _handleScaleStart,
          onScaleUpdate: _handleScaleUpdate,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: vfRect.width,
            height: vfRect.height,
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: previewW,
                height: previewH,
                child: CameraPreview(controller),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Dedicated full-screen permission / error recovery screen.
  Widget _buildDedicatedPermissionView() {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: SafeArea(
          child: Stack(
            children: [
              Positioned(
                top: 8,
                right: 16,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildIconButton(
                      icon: Icons.photo_library_outlined,
                      tooltip: 'Thư viện',
                      onPressed: _openGallery,
                    ),
                    const SizedBox(width: 8),
                    _buildIconButton(
                      icon: Icons.settings_outlined,
                      tooltip: 'Cài đặt',
                      onPressed: _openSettings,
                    ),
                  ],
                ),
              ),
              Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 64,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 104,
                          height: 104,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color:
                                  const Color(0xFF2563EB).withValues(alpha: 0.5),
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF2563EB)
                                    .withValues(alpha: 0.25),
                                blurRadius: 24,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Image.asset(
                            'assets/images/fulook_icon.png',
                            fit: BoxFit.contain,
                          ),
                        ),
                        const SizedBox(height: 24),
                        const Text(
                          'Cho phép camera để bắt đầu.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _cameraErrorMessage ??
                              'Fulook cần quyền truy cập máy ảnh và vị trí để chụp ảnh khảo sát và đóng dấu tọa độ chính xác.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFF94A3B8),
                            fontSize: 14,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 28),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: () async {
                              if (kIsWeb) {
                                setState(() {
                                  _isDemoMode = true;
                                  _cameraErrorMessage = null;
                                });
                                _initCameras();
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
                                _initCameras();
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
                              backgroundColor: const Color(0xFF2563EB),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              elevation: 0,
                            ),
                            child: const Text(
                              'Bắt đầu cấp quyền',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15.5,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton(
                            onPressed: () async {
                              await openAppSettings();
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFCBD5E1),
                              side: const BorderSide(color: Color(0xFF334155)),
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: const Text(
                              'Mở Cài đặt máy',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ),
                        if (kIsWeb) ...[
                          const SizedBox(height: 12),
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
                                'Xem thử giao diện máy ảnh (Web PC)',
                              ),
                              style: TextButton.styleFrom(
                                foregroundColor: const Color(0xFF60A5FA),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                              ),
                            ),
                          ),
                        ],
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

  /// Animated focus reticle with subtle crosshair ticks.
  Widget _buildFocusRing() {
    if (_focusPoint == null) return const SizedBox.shrink();

    return Positioned(
      left: _focusPoint!.dx - 34,
      top: _focusPoint!.dy - 34,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _focusAnimController,
          builder: (context, child) {
            final opacity = _focusOpacityAnim.value;
            if (opacity <= 0.01) return const SizedBox.shrink();

            return Opacity(
              opacity: opacity,
              child: Transform.scale(
                scale: _focusScaleAnim.value,
                child: SizedBox(
                  width: 68,
                  height: 68,
                  child: CustomPaint(painter: _FocusReticlePainter()),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Live Watermark Preview matching WatermarkService 1:1 in typography, logo,
  /// corner position, alignment, and live magnetometer compass heading.
  Widget _buildLiveWatermarkPreview(
    _CameraLayoutGeometry layout,
    int quarterTurns,
  ) {
    final settings = SettingsController.instance.settings;
    final vfRect = layout.vfRect;

    final timeStr = DateFormat('HH:mm:ss').format(_currentTimestamp);
    final dateStr = DateFormat('dd/MM/yyyy').format(_currentTimestamp);

    final coordStr = _currentPosition != null
        ? LocationService.formatCoordinates(_currentPosition)
        : (settings.showCoordinates ? 'GPS: Đang tìm tọa độ...' : '');

    final rawAltStr = _currentPosition != null
        ? LocationService.formatAltitude(_currentPosition)
        : '';
    final altStr =
        (rawAltStr.isNotEmpty && rawAltStr != '--') ? rawAltStr : '';

    final accStr =
        (_currentPosition != null && _currentPosition!.accuracy > 0)
            ? LocationService.formatAccuracy(_currentPosition!.accuracy)
            : '';

    final effectiveHeading = _compassHeading ??
        LocationService.instance.effectiveHeading(_currentPosition);
    final headingStr = effectiveHeading != null
        ? LocationService.formatHeading(effectiveHeading)
        : '';

    final addr = _currentAddress ?? LocationService.instance.currentAddress;
    final note =
        settings.showCustomNote && settings.customNote.trim().isNotEmpty
            ? settings.customNote.trim()
            : null;

    final showBrand =
        settings.showAppName && settings.appName.trim().isNotEmpty;
    final showAltAcc = (settings.showAltitude && altStr.isNotEmpty) ||
        (settings.showAccuracy && accStr.isNotEmpty);
    final showHeading = settings.showHeading && headingStr.isNotEmpty;
    final showAddr =
        settings.showAddress && addr != null && addr.trim().isNotEmpty;

    final hasAnyLine = showBrand ||
        settings.showDateTime ||
        (settings.showCoordinates && coordStr.isNotEmpty) ||
        showAltAcc ||
        showHeading ||
        showAddr ||
        note != null;

    if (!hasAnyLine) return const SizedBox.shrink();

    // Map all 4 WatermarkPosition corners accurately across all 4 physical rotations
    final pos = settings.watermarkPosition;
    final isRightAligned =
        pos == WatermarkPosition.bottomRight || pos == WatermarkPosition.topRight;
    final crossAlign =
        isRightAligned ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final textAlign = isRightAligned ? TextAlign.right : TextAlign.left;

    double? left;
    double? right;
    double? top;
    double? bottom;

    switch (quarterTurns) {
      case 1:
        // Landscape-Left (top of phone on LEFT, shutter on RIGHT)
        switch (pos) {
          case WatermarkPosition.bottomLeft:
            left = layout.safeLeft;
            top = layout.safeTop;
            break;
          case WatermarkPosition.bottomRight:
            left = layout.safeLeft;
            bottom = layout.safeBottom;
            break;
          case WatermarkPosition.topLeft:
            right = layout.safeRight;
            top = layout.safeTop;
            break;
          case WatermarkPosition.topRight:
            right = layout.safeRight;
            bottom = layout.safeBottom;
            break;
        }
        break;
      case 3:
        // Landscape-Right (top of phone on RIGHT, shutter on LEFT)
        switch (pos) {
          case WatermarkPosition.bottomLeft:
            right = layout.safeRight;
            bottom = layout.safeBottom;
            break;
          case WatermarkPosition.bottomRight:
            right = layout.safeRight;
            top = layout.safeTop;
            break;
          case WatermarkPosition.topLeft:
            left = layout.safeLeft;
            bottom = layout.safeBottom;
            break;
          case WatermarkPosition.topRight:
            left = layout.safeLeft;
            top = layout.safeTop;
            break;
        }
        break;
      case 2:
        // Upside-Down (180°)
        switch (pos) {
          case WatermarkPosition.bottomLeft:
            right = layout.safeRight;
            top = layout.safeTop;
            break;
          case WatermarkPosition.bottomRight:
            left = layout.safeLeft;
            top = layout.safeTop;
            break;
          case WatermarkPosition.topLeft:
            right = layout.safeRight;
            bottom = layout.safeBottom;
            break;
          case WatermarkPosition.topRight:
            left = layout.safeLeft;
            bottom = layout.safeBottom;
            break;
        }
        break;
      default:
        // Upright Portrait (or OS Window Landscape)
        switch (pos) {
          case WatermarkPosition.bottomLeft:
            left = layout.safeLeft;
            bottom = layout.safeBottom;
            break;
          case WatermarkPosition.bottomRight:
            right = layout.safeRight;
            bottom = layout.safeBottom;
            break;
          case WatermarkPosition.topLeft:
            left = layout.safeLeft;
            top = layout.safeTop;
            break;
          case WatermarkPosition.topRight:
            right = layout.safeRight;
            top = layout.safeTop;
            break;
        }
        break;
    }

    final isRotatedLandscape = quarterTurns == 1 || quarterTurns == 3;
    final double maxContentWidth;
    if (isRotatedLandscape) {
      final availAxis =
          math.max(140.0, vfRect.height - layout.safeTop - layout.safeBottom);
      maxContentWidth = (availAxis * 0.86).clamp(140.0, 440.0);
    } else {
      final availAxis =
          math.max(140.0, vfRect.width - layout.safeLeft - layout.safeRight);
      maxContentWidth = (vfRect.width * 0.78).clamp(140.0, availAxis);
    }

    return Positioned.fromRect(
      rect: vfRect,
      child: IgnorePointer(
        child: Stack(
          children: [
            Positioned(
              left: left,
              right: right,
              top: top,
              bottom: bottom,
              child: RotatedBox(
                quarterTurns: quarterTurns,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxContentWidth),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: crossAlign,
                    children: [
                      // 1. Brand header with crisp 18x18 transparent Fulook icon
                      if (showBrand) ...[
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Image.asset(
                              'assets/images/fulook_icon.png',
                              width: 18,
                              height: 18,
                              filterQuality: FilterQuality.high,
                              fit: BoxFit.contain,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                settings.appName.trim().toUpperCase(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: textAlign,
                                style: const TextStyle(
                                  color: Color(0xFF60A5FA),
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.0,
                                  shadows: _kWatermarkShadows,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                      ],

                      // 2. Time & Date (clean balanced spacing matching WatermarkService)
                      if (settings.showDateTime) ...[
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              timeStr,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                                fontFamily: 'monospace',
                                letterSpacing: 0.4,
                                shadows: _kWatermarkShadows,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              dateStr,
                              style: const TextStyle(
                                color: Color(0xFFE2E8F0),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                shadows: _kWatermarkShadows,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                      ],

                      // 3. Coordinates
                      if (settings.showCoordinates && coordStr.isNotEmpty) ...[
                        Text(
                          coordStr,
                          textAlign: textAlign,
                          style: const TextStyle(
                            color: Color(0xFFF8FAFC),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            fontFamily: 'monospace',
                            height: 1.25,
                            shadows: _kWatermarkShadows,
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],

                      // 4. Altitude & Accuracy
                      if (showAltAcc) ...[
                        Text(
                          [
                            if (settings.showAltitude && altStr.isNotEmpty)
                              'Cao độ: $altStr',
                            if (settings.showAccuracy && accStr.isNotEmpty)
                              'Sai số: $accStr',
                          ].join(' • '),
                          textAlign: textAlign,
                          style: const TextStyle(
                            color: Color(0xFFE2E8F0),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            height: 1.25,
                            shadows: _kWatermarkShadows,
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],

                      // 5. Real Magnetometer Compass Heading (hidden when unavailable)
                      if (showHeading) ...[
                        Text(
                          'Hướng: $headingStr',
                          textAlign: textAlign,
                          style: const TextStyle(
                            color: Color(0xFFE2E8F0),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            height: 1.25,
                            shadows: _kWatermarkShadows,
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],

                      // 6. Reverse-geocoded Street Address
                      if (showAddr) ...[
                        Text(
                          addr.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: textAlign,
                          style: const TextStyle(
                            color: Color(0xFFF1F5F9),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            height: 1.3,
                            shadows: _kWatermarkShadows,
                          ),
                        ),
                      ],

                      // 7. Custom Survey Note
                      if (note != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          'Ghi chú: $note',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: textAlign,
                          style: const TextStyle(
                            color: Color(0xFF7DD3FC),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            shadows: _kWatermarkShadows,
                          ),
                        ),
                      ],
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

  /// Symmetrical Top HUD:
  /// [Flash] [Aspect Circle]  ---  [GPS Pill / Rec Timer (HORIZONTAL!)]  ---  [Tools] [Settings]
  Widget _buildTopHud(EdgeInsets padding, double iconTurns) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: EdgeInsets.only(
          top: padding.top + 6,
          left: 14,
          right: 14,
          bottom: 8,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.45),
              Colors.transparent,
            ],
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Left Controls: Flash & Aspect Ratio (both 40x40 circles rotating cleanly in place)
            if (!_isRecordingVideo)
              SizedBox(
                width: 88,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedRotation(
                      turns: iconTurns,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: _buildFlashButton(),
                    ),
                    const SizedBox(width: 8),
                    AnimatedRotation(
                      turns: iconTurns,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: _buildAspectRatioButton(),
                    ),
                  ],
                ),
              ),

            if (!_isRecordingVideo) const SizedBox(width: 8),

            // Center: Wide GPS Pill & Recording Timer — ALWAYS HORIZONTAL (NEVER rotates into status bar!)
            Expanded(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: _isRecordingVideo
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildRecordingTimerPill(),
                            const SizedBox(width: 8),
                            _buildGpsIndicatorPill(),
                          ],
                        )
                      : _buildGpsIndicatorPill(),
                ),
              ),
            ),

            if (!_isRecordingVideo) const SizedBox(width: 8),

            // Right Controls: Shooting Tools & Settings (both 40x40 circles rotating cleanly in place)
            if (!_isRecordingVideo)
              SizedBox(
                width: 88,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedRotation(
                      turns: iconTurns,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: _buildToolsButton(),
                    ),
                    const SizedBox(width: 8),
                    AnimatedRotation(
                      turns: iconTurns,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: _buildIconButton(
                        icon: Icons.settings_outlined,
                        tooltip: 'Cài đặt',
                        onPressed: _openSettings,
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

  /// Non-blocking status pill shown while Android Media3 burns watermark into MP4.
  Widget _buildVideoProcessingPill(_CameraLayoutGeometry layout) {
    return Positioned(
      top: layout.topHudHeight + 8,
      left: 16,
      right: 16,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A).withValues(alpha: 0.90),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: const Color(0xFF3B82F6).withValues(alpha: 0.55),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.4),
                  blurRadius: 10,
                ),
              ],
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor:
                        AlwaysStoppedAnimation<Color>(Color(0xFF60A5FA)),
                  ),
                ),
                SizedBox(width: 8),
                Text(
                  'Đang ghim tem GPS vào video...',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Circular Aspect Ratio toggle button (40x40 so 90° rotation never alters bounds).
  Widget _buildAspectRatioButton() {
    final settings = SettingsController.instance.settings;
    String label;
    switch (settings.aspectRatio) {
      case CameraAspectRatio.ratio4_3:
        label = '4:3';
        break;
      case CameraAspectRatio.ratio16_9:
        label = '16:9';
        break;
      case CameraAspectRatio.ratio1_1:
        label = '1:1';
        break;
      case CameraAspectRatio.ratioFull:
        label = 'FULL';
        break;
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          CameraAspectRatio next;
          switch (settings.aspectRatio) {
            case CameraAspectRatio.ratio4_3:
              next = CameraAspectRatio.ratio16_9;
              break;
            case CameraAspectRatio.ratio16_9:
              next = CameraAspectRatio.ratio1_1;
              break;
            case CameraAspectRatio.ratio1_1:
              next = CameraAspectRatio.ratioFull;
              break;
            case CameraAspectRatio.ratioFull:
              next = CameraAspectRatio.ratio4_3;
              break;
          }
          SettingsController.instance.updateSettings(aspectRatio: next);
          setState(() {});
        },
        borderRadius: BorderRadius.circular(20),
        child: Tooltip(
          message: 'Tỉ lệ khung hình: $label',
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.34),
              shape: BoxShape.circle,
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.22),
                width: 0.8,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 6,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Center(
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Shooting Tools circular button with subtle active indicator dot.
  Widget _buildToolsButton() {
    final settings = SettingsController.instance.settings;
    final hasActiveTool = settings.showGrid ||
        settings.timerSeconds > 0 ||
        (settings.showCustomNote && settings.customNote.trim().isNotEmpty);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        _buildIconButton(
          icon: Icons.tune_rounded,
          tooltip: 'Công cụ chụp',
          onPressed: _showShootingToolsSheet,
        ),
        if (hasActiveTool)
          Positioned(
            top: 2,
            right: 2,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: const Color(0xFF3B82F6),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.black, width: 1.2),
              ),
            ),
          ),
      ],
    );
  }

  /// "Công cụ chụp" modal bottom sheet with clean dark M3 switches & leak-free disposal.
  void _showShootingToolsSheet() {
    if (_isRecordingVideo) return;
    if (_countdownRemaining > 0) _cancelCountdown();
    HapticFeedback.lightImpact();

    final noteController = TextEditingController(
      text: SettingsController.instance.settings.customNote,
    );

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF0F172A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final settings = SettingsController.instance.settings;
            final timerSecs = settings.timerSeconds;
            final showGrid = settings.showGrid;
            final showNote = settings.showCustomNote;

            return SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 12,
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Drag handle
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFF475569),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Công cụ chụp',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Color(0xFF94A3B8),
                            size: 22,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // 1. Tỉ lệ khung hình
                    _buildSheetCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.aspect_ratio_rounded,
                                color: Color(0xFF3B82F6),
                                size: 20,
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Tỉ lệ khung hình',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: CameraAspectRatio.values.map((r) {
                              final isSel = settings.aspectRatio == r;
                              return _buildSheetSegmentOption(
                                label: r.displayName,
                                isSelected: isSel,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  SettingsController.instance
                                      .updateSettings(aspectRatio: r);
                                  setSheetState(() {});
                                  setState(() {});
                                },
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // 2. Hẹn giờ chụp
                    _buildSheetCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.timer_outlined,
                                color: Color(0xFF3B82F6),
                                size: 20,
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Hẹn giờ chụp',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [0, 3, 5, 10].map((s) {
                              final isSel = timerSecs == s;
                              final label = s == 0 ? 'Tắt' : '${s}s';
                              return _buildSheetSegmentOption(
                                label: label,
                                isSelected: isSel,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  SettingsController.instance
                                      .updateSettings(timerSeconds: s);
                                  setSheetState(() {});
                                  setState(() {});
                                },
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // 3. Lưới căn chỉnh 3x3
                    _buildSheetCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.grid_on_rounded,
                                color: Color(0xFF3B82F6),
                                size: 20,
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Lưới căn chỉnh 3x3',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          _buildDarkSwitch(
                            value: showGrid,
                            onChanged: (val) {
                              HapticFeedback.selectionClick();
                              SettingsController.instance
                                  .updateSettings(showGrid: val);
                              setSheetState(() {});
                              setState(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // 4. Đèn Flash
                    _buildSheetCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Row(
                                children: [
                                  Icon(
                                    Icons.flash_on_rounded,
                                    color: Color(0xFF3B82F6),
                                    size: 20,
                                  ),
                                  SizedBox(width: 8),
                                  Text(
                                    'Đèn Flash',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                              if (!_hasFlash)
                                const Text(
                                  'Chỉ hỗ trợ camera sau',
                                  style: TextStyle(
                                    color: Color(0xFF64748B),
                                    fontSize: 11.5,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Opacity(
                            opacity: _hasFlash ? 1.0 : 0.45,
                            child: IgnorePointer(
                              ignoring: !_hasFlash,
                              child: Row(
                                children: [
                                  _buildFlashSheetOption(
                                    FlashMode.off,
                                    'Tắt',
                                    setSheetState,
                                  ),
                                  _buildFlashSheetOption(
                                    FlashMode.auto,
                                    'Tự động',
                                    setSheetState,
                                  ),
                                  _buildFlashSheetOption(
                                    FlashMode.always,
                                    'Bật',
                                    setSheetState,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // 5. Ghi chú khảo sát
                    _buildSheetCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Row(
                                children: [
                                  Icon(
                                    Icons.edit_note_rounded,
                                    color: Color(0xFF3B82F6),
                                    size: 20,
                                  ),
                                  SizedBox(width: 8),
                                  Text(
                                    'Ghi chú khảo sát',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                              _buildDarkSwitch(
                                value: showNote,
                                onChanged: (val) {
                                  HapticFeedback.selectionClick();
                                  SettingsController.instance
                                      .updateSettings(showCustomNote: val);
                                  setSheetState(() {});
                                  setState(() {});
                                },
                              ),
                            ],
                          ),
                          if (showNote) ...[
                            const SizedBox(height: 10),
                            TextField(
                              controller: noteController,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13.5,
                              ),
                              textInputAction: TextInputAction.done,
                              decoration: InputDecoration(
                                hintText: 'Nhập ghi chú hoặc tên dự án...',
                                hintStyle: const TextStyle(
                                  color: Color(0xFF64748B),
                                  fontSize: 13,
                                ),
                                filled: true,
                                fillColor: const Color(0xFF0F172A),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                    color: Color(0xFF334155),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                    color: Color(0xFF334155),
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                    color: Color(0xFF3B82F6),
                                    width: 1.5,
                                  ),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                              ),
                              onChanged: (text) {
                                SettingsController.instance
                                    .updateSettings(customNote: text.trim());
                                setState(() {});
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(noteController.dispose);
  }

  Widget _buildSheetCard({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(14),
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF334155), width: 1),
      ),
      child: child,
    );
  }

  Widget _buildSheetSegmentOption({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? const Color(0xFF2563EB)
                : const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: isSelected
                  ? const Color(0xFF3B82F6)
                  : const Color(0xFF334155),
              width: 1,
            ),
          ),
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isSelected ? Colors.white : const Color(0xFF94A3B8),
                fontSize: 12.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDarkSwitch({
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Switch(
      value: value,
      onChanged: onChanged,
      activeThumbColor: Colors.white,
      activeTrackColor: const Color(0xFF2563EB),
      inactiveThumbColor: const Color(0xFFCBD5E1),
      inactiveTrackColor: const Color(0xFF334155),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      trackOutlineWidth: WidgetStateProperty.all(0),
    );
  }

  Widget _buildFlashSheetOption(
    FlashMode mode,
    String label,
    StateSetter setSheetState,
  ) {
    final isSel = _currentFlashMode == mode ||
        (mode == FlashMode.always && _currentFlashMode == FlashMode.torch);
    return _buildSheetSegmentOption(
      label: label,
      isSelected: isSel,
      onTap: () async {
        HapticFeedback.selectionClick();
        if (_controller != null && _isCameraInitialized && _hasFlash) {
          try {
            await _controller!.setFlashMode(mode);
          } catch (_) {}
        }
        setState(() => _currentFlashMode = mode);
        setSheetState(() {});
      },
    );
  }

  /// Video recording timer pill with pulsing red dot and mm:ss readout.
  Widget _buildRecordingTimerPill() {
    final minutes = (_recordingSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (_recordingSeconds % 60).toString().padLeft(2, '0');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.70),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFFF3B30).withValues(alpha: 0.65),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: _recordingPulseAnimController,
            child: Container(
              width: 9,
              height: 9,
              decoration: const BoxDecoration(
                color: Color(0xFFFF3B30),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Color(0xFFFF3B30),
                    blurRadius: 6,
                    spreadRadius: 1,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 7),
          Text(
            '$minutes:$seconds',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }

  /// Flash toggle button (dimmed cleanly when front camera has no LED flash).
  Widget _buildFlashButton() {
    IconData icon;
    Color iconColor = Colors.white;
    String flashLabel;

    if (!_hasFlash) {
      icon = Icons.flash_off_rounded;
      iconColor = Colors.white38;
      flashLabel = 'Không khả dụng';
    } else {
      switch (_currentFlashMode) {
        case FlashMode.off:
          icon = Icons.flash_off_rounded;
          iconColor = Colors.white70;
          flashLabel = 'Tắt';
          break;
        case FlashMode.auto:
          icon = Icons.flash_auto_rounded;
          iconColor = const Color(0xFFFFD600);
          flashLabel = 'Tự động';
          break;
        case FlashMode.always:
        case FlashMode.torch:
          icon = Icons.flash_on_rounded;
          iconColor = const Color(0xFFFFD600);
          flashLabel = 'Bật';
          break;
      }
    }

    return Opacity(
      opacity: _hasFlash ? 1.0 : 0.5,
      child: _buildIconButton(
        icon: icon,
        iconColor: iconColor,
        tooltip: 'Đèn flash: $flashLabel',
        onPressed: _toggleFlash,
      ),
    );
  }

  /// Compact horizontal GPS lock status pill (never rotates vertically).
  Widget _buildGpsIndicatorPill() {
    Color dotColor;
    String statusText;
    bool isGlowing = false;

    final bool isAccurateLock = LocationService.instance.isGpsLocked;

    if (isAccurateLock) {
      dotColor = const Color(0xFF34C759);
      statusText = 'ĐÃ KHÓA GPS';
      isGlowing = true;
    } else {
      switch (_gpsStatus) {
        case GpsStatus.locked:
        case GpsStatus.searching:
          dotColor = const Color(0xFFFFB300);
          statusText = 'ĐANG TÌM GPS';
          isGlowing = true;
          break;
        case GpsStatus.disabled:
          dotColor = const Color(0xFFE53935);
          statusText = 'TẮT ĐỊNH VỊ';
          break;
        case GpsStatus.denied:
          dotColor = const Color(0xFF94A3B8);
          statusText = 'CHƯA CẤP QUYỀN';
          break;
      }
    }

    return GestureDetector(
      onTap: () async {
        HapticFeedback.selectionClick();
        if (_gpsStatus == GpsStatus.disabled && !kIsWeb) {
          await LocationService.instance.openLocationSettings();
        } else {
          await LocationService.instance.checkAndRequestPermission();
          await LocationService.instance.getCurrentPosition();
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.40),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.20),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 6,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.location_on_rounded,
              color: isAccurateLock ? const Color(0xFFF97316) : dotColor,
              size: 13,
            ),
            const SizedBox(width: 4),
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
                boxShadow: isGlowing
                    ? [
                        BoxShadow(
                          color: dotColor.withValues(alpha: 0.65),
                          blurRadius: 5,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              statusText,
              maxLines: 1,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Sleek circular HUD icon button.
  Widget _buildIconButton({
    required IconData icon,
    required VoidCallback onPressed,
    String? tooltip,
    Color iconColor = Colors.white,
    double size = 40,
    double iconSize = 20,
  }) {
    final button = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(size / 2),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.34),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.22),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 6,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: Center(
            child: Icon(
              icon,
              color: iconColor,
              size: iconSize,
            ),
          ),
        ),
      ),
    );

    if (tooltip != null && tooltip.isNotEmpty) {
      return Tooltip(message: tooltip, child: button);
    }
    return button;
  }

  /// Portrait Bottom Control Dock: Mode Switcher (ALWAYS horizontal) + Shutter Row.
  Widget _buildPortraitBottomDock(
    _CameraLayoutGeometry layout,
    EdgeInsets padding,
    double screenHeight,
    double iconTurns,
  ) {
    final bool overlapsViewfinder =
        layout.vfRect.bottom > (screenHeight - layout.bottomDockHeight);

    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: EdgeInsets.only(
          top: 8,
          bottom: padding.bottom + 12,
          left: 32,
          right: 32,
        ),
        decoration: BoxDecoration(
          gradient: overlapsViewfinder
              ? LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.65),
                    Colors.black.withValues(alpha: 0.28),
                    Colors.transparent,
                  ],
                )
              : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Mode selector: ẢNH | VIDEO — NEVER rotates vertically!
            _buildModeSelector(),
            const SizedBox(height: 14),

            // Controls row: Thumbnail (rotates) | Shutter | Switch Camera (rotates)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                AnimatedRotation(
                  turns: iconTurns,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: _buildThumbnailButton(),
                ),
                _buildShutterButton(),
                AnimatedRotation(
                  turns: iconTurns,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: _buildCameraSwitchButton(),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Window-Landscape right control rail (Web desktop / tablet).
  Widget _buildLandscapeRightRail(
    _CameraLayoutGeometry layout,
    EdgeInsets padding,
  ) {
    return Positioned(
      right: padding.right + 12,
      top: layout.topHudHeight + 8,
      bottom: padding.bottom + 12,
      width: 84,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _buildCameraSwitchButton(),
          _buildShutterButton(),
          _buildThumbnailButton(),
        ],
      ),
    );
  }

  /// Window-Landscape bottom strip containing Mode selector and Quick Zoom pills.
  Widget _buildLandscapeBottomBar(
    _CameraLayoutGeometry layout,
    EdgeInsets padding,
    bool hasZoomPills,
  ) {
    return Positioned(
      left: padding.left + 16,
      right: layout.rightRailWidth + 8,
      bottom: padding.bottom + 10,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildModeSelector(),
              if (hasZoomPills) ...[
                const SizedBox(width: 12),
                _buildQuickZoomPills(0.0),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Horizontal Quick-Zoom Capsule.
  /// Capsule stays horizontal; ONLY each individual circular zoom text label rotates!
  Widget _buildQuickZoomPills(double iconTurns) {
    final levels = _getAvailableZoomLevels();
    if (levels.length <= 1) return const SizedBox.shrink();

    // Pick single closest active preset so one pill is always cleanly highlighted
    double closestZoom = levels.first;
    double bestDist = (_currentZoomLevel - closestZoom).abs();
    for (final z in levels) {
      final d = (_currentZoomLevel - z).abs();
      if (d < bestDist) {
        bestDist = d;
        closestZoom = z;
      }
    }

    return Container(
      height: _kZoomCapsuleHeight,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.48),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: levels.map((zoom) {
          final isSelected = zoom == closestZoom;
          final bool showLivePinchValue =
              isSelected && (_currentZoomLevel - zoom).abs() >= 0.15;

          final String label;
          if (showLivePinchValue) {
            label = '${_currentZoomLevel.toStringAsFixed(1)}x';
          } else if (zoom < 1.0) {
            label = '${zoom.toStringAsFixed(1)}x';
          } else {
            label = zoom % 1 == 0
                ? '${zoom.toInt()}x'
                : '${zoom.toStringAsFixed(1)}x';
          }

          return GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              _onZoomChanged(zoom);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 32,
              height: 32,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isSelected
                    ? const Color(0xFF2563EB)
                    : Colors.transparent,
              ),
              child: Center(
                child: AnimatedRotation(
                  turns: iconTurns,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      color:
                          isSelected ? Colors.white : const Color(0xFFCBD5E1),
                      fontSize: label.length >= 4 ? 9.5 : 11,
                      fontWeight:
                          isSelected ? FontWeight.w800 : FontWeight.w600,
                      letterSpacing: -0.3,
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

  /// Floating live pinch-to-zoom indicator badge positioned dynamically above zoom bar.
  Widget _buildLiveZoomIndicatorOverlay(
    _CameraLayoutGeometry layout,
    double screenHeight,
  ) {
    final bottomOffset = layout.isWindowLandscape
        ? (layout.bottomDockHeight + 12.0)
        : ((screenHeight - layout.zoomTop) + 12.0);

    return Positioned(
      bottom: bottomOffset,
      left: 0,
      right: layout.isWindowLandscape ? layout.rightRailWidth : 0,
      child: IgnorePointer(
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 220),
          opacity: _showZoomIndicator ? 1.0 : 0.0,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFF0D131D).withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.65),
                  width: 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.4),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: Text(
                '${_currentZoomLevel.toStringAsFixed(1)}x',
                style: const TextStyle(
                  color: Color(0xFF60A5FA),
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  fontFamily: 'monospace',
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Photo / Video horizontal mode switcher (never rotates vertically).
  Widget _buildModeSelector() {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 180),
      opacity: _isRecordingVideo ? 0.0 : 1.0,
      child: IgnorePointer(
        ignoring: _isRecordingVideo,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: const Color(0xFF141C28).withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0xFF243248), width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.40),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildModeOption(CameraMode.photo, 'ẢNH'),
              const SizedBox(width: 4),
              _buildModeOption(CameraMode.video, 'VIDEO'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModeOption(CameraMode mode, String label) {
    final isSelected = _cameraMode == mode;
    return GestureDetector(
      onTap: () => _switchCameraMode(mode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF2563EB) : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : const Color(0xFF94A3B8),
            fontSize: 12.5,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            letterSpacing: 1.1,
          ),
        ),
      ),
    );
  }

  /// Recent photo / video gallery thumbnail button (no sync disk I/O in build).
  Widget _buildThumbnailButton() {
    final hasThumb = !kIsWeb && _hasValidThumbnail && _latestThumbnailPath != null;
    final isVideo = hasThumb && StorageService.isVideo(_latestThumbnailPath!);

    return Opacity(
      opacity: _isRecordingVideo ? 0.3 : 1.0,
      child: IgnorePointer(
        ignoring: _isRecordingVideo,
        child: GestureDetector(
          onTap: _openGallery,
          child: Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: const Color(0xFF475569),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.38),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: hasThumb
                ? (isVideo
                    ? Container(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Color(0xFF1E3A8A),
                              Color(0xFF0F172A),
                            ],
                          ),
                        ),
                        child: const Center(
                          child: Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 26,
                          ),
                        ),
                      )
                    : Image.file(
                        File(_latestThumbnailPath!),
                        cacheWidth: 160,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const Icon(
                          Icons.photo_library_outlined,
                          color: Color(0xFF94A3B8),
                          size: 22,
                        ),
                      ))
                : const Icon(
                    Icons.photo_library_outlined,
                    color: Color(0xFF94A3B8),
                    size: 22,
                  ),
          ),
        ),
      ),
    );
  }

  /// Tactile flagship circular shutter button (morphs cleanly between Photo & Video).
  Widget _buildShutterButton() {
    final isVideoMode = _cameraMode == CameraMode.video;

    return GestureDetector(
      onTapDown: (_) {
        if (!_isCapturing && !_isCameraBusy) {
          setState(() => _isShutterPressed = true);
          HapticFeedback.lightImpact();
        }
      },
      onTapUp: (_) {
        if (_isShutterPressed) {
          setState(() => _isShutterPressed = false);
          _onShutterTap();
        }
      },
      onTapCancel: () {
        if (_isShutterPressed) {
          setState(() => _isShutterPressed = false);
        }
      },
      child: AnimatedScale(
        scale: _isShutterPressed ? 0.90 : 1.0,
        duration: const Duration(milliseconds: 90),
        curve: Curves.easeOutCubic,
        child: Container(
          width: 78,
          height: 78,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white,
              width: 4,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.50),
                blurRadius: 14,
                spreadRadius: 2,
              ),
            ],
          ),
          padding: const EdgeInsets.all(5),
          child: Center(
            child: isVideoMode
                ? AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeInOutCubic,
                    width: _isRecordingVideo ? 30 : 60,
                    height: _isRecordingVideo ? 30 : 60,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFF3B30),
                      borderRadius:
                          BorderRadius.circular(_isRecordingVideo ? 8 : 30),
                    ),
                  )
                : Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      color: _isCapturing ? Colors.white70 : Colors.white,
                      shape: BoxShape.circle,
                    ),
                    child: _isCapturing
                        ? const Center(
                            child: SizedBox(
                              width: 26,
                              height: 26,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.6,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  Colors.black87,
                                ),
                              ),
                            ),
                          )
                        : null,
                  ),
          ),
        ),
      ),
    );
  }

  /// Camera flip button with 180° flip animation.
  Widget _buildCameraSwitchButton() {
    final canSwitch = _cameras.length >= 2 && !_isRecordingVideo;
    return Opacity(
      opacity: canSwitch ? 1.0 : 0.35,
      child: IgnorePointer(
        ignoring: !canSwitch,
        child: RotationTransition(
          turns: Tween<double>(begin: 0.0, end: 0.5).animate(
            CurvedAnimation(
              parent: _switchAnimController,
              curve: Curves.easeInOutCubic,
            ),
          ),
          child: _buildIconButton(
            icon: Icons.flip_camera_ios_rounded,
            tooltip: 'Đổi máy ảnh',
            size: 48,
            iconSize: 22,
            onPressed: _switchCamera,
          ),
        ),
      ),
    );
  }

  /// Mechanical shutter blink overlay.
  Widget _buildShutterFlashOverlay() {
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _shutterFlashAnimController,
          builder: (context, child) {
            if (!_shutterFlashAnimController.isAnimating) {
              return const SizedBox.shrink();
            }
            final opacity = _shutterFlashOpacityAnim.value;
            if (opacity <= 0.01) return const SizedBox.shrink();
            return Container(
              color: Colors.white.withValues(alpha: opacity),
            );
          },
        ),
      ),
    );
  }

  /// Crisp hairline 3x3 rule-of-thirds grid overlay painted directly on canvas.
  Widget _buildRuleOfThirdsGrid(Rect vfRect) {
    if (!SettingsController.instance.settings.showGrid) {
      return const SizedBox.shrink();
    }

    return Positioned.fromRect(
      rect: vfRect,
      child: const IgnorePointer(
        child: CustomPaint(
          painter: _RuleOfThirdsPainter(),
        ),
      ),
    );
  }

  /// Self-timer visual countdown overlay with rotated numeral facing user.
  Widget _buildCountdownOverlay(double iconTurns) {
    if (_countdownRemaining <= 0) return const SizedBox.shrink();

    return Positioned.fill(
      child: Container(
        color: Colors.black.withValues(alpha: 0.55),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedRotation(
                turns: iconTurns,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: Container(
                  width: 124,
                  height: 124,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                    border:
                        Border.all(color: const Color(0xFFFFD600), width: 3),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFFFD600).withValues(alpha: 0.4),
                        blurRadius: 20,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: Center(
                    child: Text(
                      '$_countdownRemaining',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 64,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -1,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              TextButton.icon(
                onPressed: _cancelCountdown,
                icon: const Icon(
                  Icons.close_rounded,
                  color: Colors.white,
                  size: 20,
                ),
                label: const Text(
                  'Hủy hẹn giờ',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: TextButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.22),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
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

/// Hairline 3x3 grid painter (2 horizontal + 2 vertical lines, subtle shadow for bright skies).
class _RuleOfThirdsPainter extends CustomPainter {
  const _RuleOfThirdsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.28)
      ..strokeWidth = 1.6;
    final linePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.42)
      ..strokeWidth = 0.7;

    for (final fraction in const [1 / 3, 2 / 3]) {
      final dx = size.width * fraction;
      final dy = size.height * fraction;
      canvas.drawLine(Offset(dx, 0), Offset(dx, size.height), shadowPaint);
      canvas.drawLine(Offset(dx, 0), Offset(dx, size.height), linePaint);
      canvas.drawLine(Offset(0, dy), Offset(size.width, dy), shadowPaint);
      canvas.drawLine(Offset(0, dy), Offset(size.width, dy), linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RuleOfThirdsPainter oldDelegate) => false;
}

/// Flagship camera focus reticle with crisp inner tick marks.
class _FocusReticlePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFFFD600)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    final rect = Rect.fromLTWH(1, 1, size.width - 2, size.height - 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(6)),
      paint,
    );

    const tick = 5.5;
    final cx = size.width / 2;
    final cy = size.height / 2;
    canvas.drawLine(Offset(cx, 1), Offset(cx, 1 + tick), paint);
    canvas.drawLine(
      Offset(cx, size.height - 1),
      Offset(cx, size.height - 1 - tick),
      paint,
    );
    canvas.drawLine(Offset(1, cy), Offset(1 + tick, cy), paint);
    canvas.drawLine(
      Offset(size.width - 1, cy),
      Offset(size.width - 1 - tick, cy),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _FocusReticlePainter oldDelegate) => false;
}
