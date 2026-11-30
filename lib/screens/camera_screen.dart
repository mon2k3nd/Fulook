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

/// Flagship native camera screen for Fulook.
/// Provides a sleek, distraction-free viewfinder with a live watermark preview,
/// hardware GPS lock indicator, responsive layout, tactile shutter button, and smooth transitions.
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  List<CameraDescription> _cameras = [];
  CameraController? _controller;
  int _selectedCameraIndex = 0;
  bool _isCameraInitialized = false;
  bool _isCameraBusy = false;
  bool _isInitializingCamera = false;
  bool _isDemoMode = false;
  bool _manualLandscape = false;
  DeviceOrientation? _lastReportedOrientation;
  String? _cameraErrorMessage;

  /// Hardware accelerometer & gyroscope rotation turns:
  /// Smoothly rotates all icons, HUD controls, and watermark stamps
  /// to face the user's eye level when holding horizontally or vertically,
  /// even when Android system Auto-Rotate is locked!
  int get _deviceQuarterTurns {
    if (_manualLandscape) {
      return 1;
    }
    if (_controller != null) {
      switch (_controller!.value.deviceOrientation) {
        case DeviceOrientation.landscapeLeft:
          return 1; // 90° clockwise
        case DeviceOrientation.landscapeRight:
          return 3; // 270° clockwise (-90°)
        case DeviceOrientation.portraitDown:
          return 2; // 180°
        case DeviceOrientation.portraitUp:
          break;
      }
    }
    if (MediaQuery.of(context).orientation == Orientation.landscape) {
      return 1;
    }
    return 0;
  }

  double get _deviceRotationTurns => _deviceQuarterTurns == 3 ? -0.25 : (_deviceQuarterTurns * 0.25);

  bool get _isLandscapeMode =>
      _deviceQuarterTurns == 1 ||
      _deviceQuarterTurns == 3 ||
      _manualLandscape ||
      MediaQuery.of(context).orientation == Orientation.landscape;

  void _onCameraControllerChanged() {
    if (!mounted || _controller == null) return;
    final devOrientation = _controller!.value.deviceOrientation;
    if (devOrientation != _lastReportedOrientation) {
      _lastReportedOrientation = devOrientation;
      setState(() {});
    }
  }

  // Camera operating mode: photo or video
  CameraMode _cameraMode = CameraMode.photo;

  // Video recording state
  bool _isRecordingVideo = false;
  int _recordingSeconds = 0;
  Timer? _recordingTimer;
  late AnimationController _recordingPulseAnimController;

  // Flash mode state: off, auto, always
  FlashMode _currentFlashMode = FlashMode.off;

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

  // Latest photo thumbnail for bottom control bar
  String? _latestThumbnailPath;

  // Live clock timer for the on-screen watermark preview
  Timer? _clockTimer;
  DateTime _currentTimestamp = DateTime.now();

  // Location service listener
  StreamSubscription<GpsStatus>? _gpsStatusSub;
  StreamSubscription<Position>? _positionSub;
  StreamSubscription<String?>? _addressSub;
  GpsStatus _gpsStatus = GpsStatus.searching;
  Position? _currentPosition;
  String? _currentAddress;

  // Zoom controls
  double _currentZoomLevel = 1.0;
  double _minZoomLevel = 1.0;
  double _maxZoomLevel = 1.0;
  double _baseScale = 1.0;
  bool _showZoomIndicator = false;
  Timer? _zoomIndicatorTimer;

  // Self-timer countdown state
  int _countdownRemaining = 0;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Initialize animations
    _focusAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _focusScaleAnim = Tween<double>(begin: 1.5, end: 1.0).animate(
      CurvedAnimation(
        parent: _focusAnimController,
        curve: const Interval(0.0, 0.3, curve: Curves.easeOutCubic),
      ),
    );
    _focusOpacityAnim = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _focusAnimController,
        curve: const Interval(0.7, 1.0, curve: Curves.easeIn),
      ),
    );

    _shutterFlashAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      value: 1.0, // Resting state is 1.0 (opacity 0.0, completely transparent)
    );
    _shutterFlashOpacityAnim = Tween<double>(begin: 0.85, end: 0.0).animate(
      CurvedAnimation(
        parent: _shutterFlashAnimController,
        curve: Curves.easeOutQuad,
      ),
    );

    _switchAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );

    // Pulse animation for video recording indicator
    _recordingPulseAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )..repeat(reverse: true);

    // Start 1-second live clock for watermark preview
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {
          _currentTimestamp = DateTime.now();
        });
      }
    });

    // Initialize services & load recent photo
    _initServices();
    _initCameras();
    _loadLatestThumbnail();
  }

  void _initServices() {
    // Listen to GPS status and address
    final locService = LocationService.instance;
    _gpsStatus = locService.gpsStatus;
    _currentPosition = locService.currentPosition;
    _currentAddress = locService.currentAddress;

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

    // Listen to Settings changes for instant live watermark updates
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
    try {
      final latest = await StorageService.instance.getLatestPhotoPath();
      if (mounted) {
        setState(() {
          _latestThumbnailPath = latest;
        });
      }
    } catch (e) {
      debugPrint('Error loading latest thumbnail: $e');
    }
  }

  Future<void> _initCameras() async {
    try {
      if (!kIsWeb) {
        // Request camera permission independently so microphone does not block camera preview
        final cameraStatus = await Permission.camera.request();
        if (!cameraStatus.isGranted) {
          if (mounted) {
            setState(() {
              _cameraErrorMessage = 'Cần cấp quyền máy ảnh để xem trước và chụp ảnh.';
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

      // Prefer back camera by default
      int backIndex = cameras.indexWhere(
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

  Future<void> _setupCameraController(CameraDescription cameraDescription) async {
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

      // Use ResolutionPreset.high for fast 60fps preview, instant start (<150ms) and low memory
      CameraController newController = CameraController(
        cameraDescription,
        ResolutionPreset.high,
        enableAudio: false,
      );

      try {
        await newController.initialize();
      } catch (e) {
        debugPrint('Camera initialize failed: $e, retrying with medium preset');
        try {
          await newController.dispose();
          newController = CameraController(
            cameraDescription,
            ResolutionPreset.medium,
            enableAudio: false,
          );
          await newController.initialize();
        } catch (fallbackError) {
          debugPrint('Fallback camera initialize failed: $fallbackError');
          rethrow;
        }
      }

      // Attach hardware orientation change listener to react instantly to device tilt
      newController.addListener(_onCameraControllerChanged);

      // Enable continuous hardware autofocus and autoexposure immediately
      try {
        await newController.setFocusMode(FocusMode.auto);
      } catch (focusError) {
        debugPrint('setFocusMode auto error: $focusError');
      }
      try {
        await newController.setExposureMode(ExposureMode.auto);
      } catch (exposureError) {
        debugPrint('setExposureMode auto error: $exposureError');
      }

      try {
        // Apply preferred flash mode safely (front cameras do not have hardware flash)
        try {
          await newController.setFlashMode(_currentFlashMode);
        } catch (flashError) {
          debugPrint('Flash mode not supported on current camera lens: $flashError');
        }

        final minZ = await newController.getMinZoomLevel();
        final maxZ = await newController.getMaxZoomLevel();
        _minZoomLevel = minZ;
        _maxZoomLevel = maxZ > minZ ? maxZ : minZ;
        _currentZoomLevel = _currentZoomLevel.clamp(_minZoomLevel, _maxZoomLevel);
        try {
          await newController.setZoomLevel(_currentZoomLevel);
        } catch (_) {}

        if (mounted) {
          setState(() {
            _controller = newController;
            _isCameraInitialized = true;
            _isCameraBusy = false;
            _cameraErrorMessage = null;
          });
        }
      } catch (e) {
        debugPrint('Error creating camera controller: $e');
        await newController.dispose();
        if (mounted) {
          setState(() {
            _controller = null;
            _isCameraInitialized = false;
            _isCameraBusy = false;
            _cameraErrorMessage = 'Không thể khởi tạo xem trước máy ảnh: $e';
          });
        }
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

  /// Safely finish video recording before disposing camera controller on app pause
  Future<void> _handleAppPaused() async {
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

  /// Safely handle app resume: re-check camera & location permissions and re-initialize camera if needed
  Future<void> _handleAppResumed() async {
    // 1. Re-check location permission in background
    LocationService.instance.checkAndRequestPermission();

    // 2. If camera was not initialized, re-initialize safely
    if (!_isCameraInitialized || _controller == null) {
      if (_isInitializingCamera) return;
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
    _zoomIndicatorTimer?.cancel();
    _recordingTimer?.cancel();
    _recordingPulseAnimController.dispose();
    _clockTimer?.cancel();
    _countdownTimer?.cancel();
    _gpsStatusSub?.cancel();
    _positionSub?.cancel();
    _addressSub?.cancel();
    _focusAnimController.dispose();
    _shutterFlashAnimController.dispose();
    _switchAnimController.dispose();
    _controller?.removeListener(_onCameraControllerChanged);
    _controller?.dispose();
    SettingsController.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  /// Toggle flash mode: off -> auto -> always (torch/on) -> off
  Future<void> _toggleFlash() async {
    if (_controller == null || !_isCameraInitialized) return;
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
      await _controller!.setFlashMode(nextMode);
      setState(() {
        _currentFlashMode = nextMode;
      });
    } catch (e) {
      debugPrint('Failed to set flash mode: $e');
    }
  }

  /// Flip between front and rear cameras with a subtle 180° rotation
  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _isCameraBusy || _isRecordingVideo) return;
    HapticFeedback.lightImpact();

    // Cancel self-timer countdown if running when flipping camera
    if (_countdownRemaining > 0) {
      _cancelCountdown();
    }

    _switchAnimController.forward(from: 0.0);

    final nextIndex = (_selectedCameraIndex + 1) % _cameras.length;
    _selectedCameraIndex = nextIndex;
    await _setupCameraController(_cameras[nextIndex]);
  }

  /// Tap-to-focus on preview with animated ring strictly aligned with active viewfinder
  Future<void> _handleViewfinderTap(TapUpDetails details, Rect vfRect) async {
    if (_controller == null || !_isCameraInitialized) return;

    final localOffset = details.localPosition;
    final double x = (localOffset.dx / vfRect.width).clamp(0.0, 1.0);
    final double y = (localOffset.dy / vfRect.height).clamp(0.0, 1.0);

    setState(() {
      _focusPoint = Offset(vfRect.left + localOffset.dx, vfRect.top + localOffset.dy);
    });

    _focusAnimController.forward(from: 0.0);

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
    final newZoom = (_baseScale * details.scale).clamp(_minZoomLevel, _maxZoomLevel);
    if ((newZoom - _currentZoomLevel).abs() > 0.02) {
      _onZoomChanged(newZoom);
    }
  }

  /// Smoothly apply zoom level change and display live zoom indicator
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

    _zoomIndicatorTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) {
        setState(() {
          _showZoomIndicator = false;
        });
      }
    });
  }

  /// Dynamically compute available quick zoom levels based on device hardware capabilities
  List<double> _getAvailableZoomLevels() {
    final levels = <double>[];

    // Ultra-wide camera support (< 0.9x)
    if (_minZoomLevel < 0.9) {
      if (_minZoomLevel <= 0.6) {
        levels.add(_minZoomLevel < 0.55 ? 0.5 : 0.6);
      } else {
        levels.add(double.parse(_minZoomLevel.toStringAsFixed(1)));
      }
    }

    // Standard 1x zoom is always included
    levels.add(1.0);

    // Higher zoom steps based on device max zoom capability
    if (_maxZoomLevel >= 2.0) levels.add(2.0);
    if (_maxZoomLevel >= 5.0) levels.add(5.0);
    if (_maxZoomLevel >= 10.0) levels.add(10.0);

    return levels;
  }

  /// Tap shutter button: checks timer first or shoots photo / toggles video recording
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

  /// Toggle video recording start / stop
  Future<void> _toggleVideoRecording() async {
    if (_controller == null || !_isCameraInitialized || _isCameraBusy) return;

    if (!_isRecordingVideo) {
      await _startVideoRecording();
    } else {
      await _stopVideoRecording();
    }
  }

  /// Start video recording with ticking timer
  Future<void> _startVideoRecording() async {
    if (_controller == null || !_isCameraInitialized || _isRecordingVideo || _isCameraBusy) {
      return;
    }

    try {
      // Request microphone permission for video audio
      await Permission.microphone.request();

      // Lock orientation for video capture if in landscape orientation
      if (_deviceQuarterTurns == 1) {
        try {
          await _controller?.lockCaptureOrientation(DeviceOrientation.landscapeLeft);
        } catch (_) {}
      } else if (_deviceQuarterTurns == 3) {
        try {
          await _controller?.lockCaptureOrientation(DeviceOrientation.landscapeRight);
        } catch (_) {}
      } else {
        try {
          await _controller?.unlockCaptureOrientation();
        } catch (_) {}
      }

      HapticFeedback.heavyImpact();
      await _controller!.startVideoRecording();
      _recordingSeconds = 0;
      _recordingTimer?.cancel();
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (mounted) {
          setState(() {
            _recordingSeconds++;
          });
        }
      });

      setState(() {
        _isRecordingVideo = true;
      });
    } catch (e) {
      debugPrint('Error starting video recording: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Không thể bắt đầu quay video: $e'),
            backgroundColor: const Color(0xFFE53935),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    }
  }

  /// Stop video recording and persist file
  Future<void> _stopVideoRecording() async {
    if (_controller == null || !_isRecordingVideo) return;

    HapticFeedback.heavyImpact();
    _recordingTimer?.cancel();
    _recordingTimer = null;

    setState(() {
      _isCameraBusy = true;
    });

    try {
      final XFile xfile = await _controller!.stopVideoRecording();
      setState(() {
        _isRecordingVideo = false;
        _recordingSeconds = 0;
      });

      final savedVideo = await StorageService.instance.saveVideo(File(xfile.path));

      if (mounted) {
        setState(() {
          _latestThumbnailPath = savedVideo.path;
        });
      }

      HapticFeedback.mediumImpact();
    } catch (e) {
      debugPrint('Error stopping video recording: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Không thể lưu video: $e'),
            backgroundColor: const Color(0xFFE53935),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    } finally {
      _recordingTimer?.cancel();
      _recordingTimer = null;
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
    if (mounted) {
      setState(() => _countdownRemaining = 0);
    }
    HapticFeedback.lightImpact();
  }

  /// Main shutter capture routine:
  /// Captures photo -> gets GPS fix -> applies watermark -> saves to album -> updates thumbnail
  Future<void> _capturePhoto() async {
    if (_isDemoMode) {
      HapticFeedback.heavyImpact();
      _shutterFlashAnimController.forward(from: 0.0);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Đã chụp ảnh mô phỏng thành công!'),
            backgroundColor: const Color(0xFF2563EB),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
      return;
    }

    if (_controller == null || !_isCameraInitialized || _isCapturing || _isCameraBusy) {
      return;
    }

    setState(() {
      _isCapturing = true;
    });

    // Tactile & visual feedback immediately
    HapticFeedback.heavyImpact();
    _shutterFlashAnimController.forward(from: 0.0);

    try {
      // Apply physical capture orientation lock if in landscape orientation
      if (_deviceQuarterTurns == 1) {
        try {
          await _controller?.lockCaptureOrientation(DeviceOrientation.landscapeLeft);
        } catch (_) {}
      } else if (_deviceQuarterTurns == 3) {
        try {
          await _controller?.lockCaptureOrientation(DeviceOrientation.landscapeRight);
        } catch (_) {}
      } else {
        try {
          await _controller?.unlockCaptureOrientation();
        } catch (_) {}
      }

      // 1. Take raw picture from camera sensor (instant snapshot)
      final XFile rawFile = await _controller!.takePicture();

      // Soft confirmation haptic
      HapticFeedback.mediumImpact();

      // 2. Capture instant GPS fix, address, and timestamp snapshot
      final position = _currentPosition ?? LocationService.instance.currentPosition;
      final address = _currentAddress ?? LocationService.instance.currentAddress;
      final settings = SettingsController.instance.settings;
      final timestamp = DateTime.now();

      // 3. Immediately unblock shutter (<200ms) so user can shoot next photo!
      if (mounted) {
        setState(() {
          _isCapturing = false;
        });
      }

      // 4. Asynchronously stamp watermark & save to gallery in background (zero UI blocking)
      _processAndSavePhotoInBackground(
        rawFilePath: rawFile.path,
        settings: settings,
        position: position,
        address: address,
        timestamp: timestamp,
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
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    }
  }

  /// Process watermark stamping and save to gallery in background without freezing UI
  Future<void> _processAndSavePhotoInBackground({
    required String rawFilePath,
    required SettingsModel settings,
    Position? position,
    String? address,
    required DateTime timestamp,
  }) async {
    try {
      final stampedFile = await WatermarkService.instance.applyWatermark(
        imagePath: rawFilePath,
        settings: settings,
        position: position,
        address: address,
        timestamp: timestamp,
      );

      final savedFile = await StorageService.instance.savePhoto(stampedFile);

      if (mounted) {
        setState(() {
          _latestThumbnailPath = savedFile.path;
        });
      }
    } catch (e) {
      debugPrint('Background photo watermark/save failed: $e');
    }
  }

  /// Open Gallery screen and refresh thumbnail upon return
  Future<void> _openGallery() async {
    if (_isRecordingVideo) return;
    HapticFeedback.lightImpact();
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const GalleryScreen()),
    );
    _loadLatestThumbnail();
  }

  /// Open Settings screen and reload settings upon return
  Future<void> _openSettings() async {
    if (_isRecordingVideo) return;
    HapticFeedback.lightImpact();
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
    await SettingsController.instance.load();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // If camera cannot be accessed or permission is denied, render clean dedicated screen
    if (_cameraErrorMessage != null) {
      return _buildDedicatedPermissionView();
    }

    // Sleek Pitch Black flagship background
    return Scaffold(
      backgroundColor: Colors.black,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: SafeArea(
          top: false,
          bottom: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final vfRect = _getViewfinderRect(constraints);
              return Stack(
                fit: StackFit.expand,
                children: [
                  // 1. Live Camera Viewfinder & Tap Focus
                  _buildCameraViewfinder(vfRect),

                  // 2. Rule of thirds grid
                  _buildRuleOfThirdsGrid(vfRect),

                  // 3. Live On-screen Watermark Preview Overlay (strictly inside viewfinder, 1:1 match with captured photo!)
                  _buildLiveWatermarkPreview(vfRect),

                  // 4. Tap-to-focus indicator ring
                  _buildFocusRing(),

                  // 5. Top Minimalist HUD (Flash toggle, Aspect ratio toggle, GPS indicator, Settings button)
                  _buildTopHud(),

                  // 6. Live Pinch-to-Zoom Indicator Overlay
                  _buildLiveZoomIndicatorOverlay(),

                  // 7. Bottom Control Bar (Zoom Pills, Mode Slider, Shutter, Switch Camera)
                  _buildBottomControlBar(),

                  // 7. Mechanical Shutter Blink Flash Overlay
                  _buildShutterFlashOverlay(),

                  // 8. Self-timer Countdown Overlay
                  _buildCountdownOverlay(),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// Calculate the viewfinder frame based on the active aspect ratio (4:3, 16:9, 1:1, Full)
  Rect _getViewfinderRect(BoxConstraints constraints) {
    final settings = SettingsController.instance.settings;
    final pRatio = settings.aspectRatio.portraitRatio;

    final screenWidth = constraints.maxWidth;
    final screenHeight = constraints.maxHeight;

    if (pRatio == null) {
      // Full screen mode
      return Rect.fromLTWH(0, 0, screenWidth, screenHeight);
    }

    final isWindowLandscape = screenWidth > screenHeight;
    final effectiveRatio = isWindowLandscape ? (1.0 / pRatio) : pRatio;

    double vfWidth;
    double vfHeight;

    if (!isWindowLandscape) {
      vfWidth = screenWidth;
      vfHeight = screenWidth / effectiveRatio;

      if (vfHeight > screenHeight) {
        vfHeight = screenHeight;
        vfWidth = screenHeight * effectiveRatio;
      }
    } else {
      vfHeight = screenHeight;
      vfWidth = screenHeight * effectiveRatio;

      if (vfWidth > screenWidth) {
        vfWidth = screenWidth;
        vfHeight = screenWidth / effectiveRatio;
      }
    }

    final left = (screenWidth - vfWidth) / 2.0;
    double top;

    if (!isWindowLandscape) {
      final topHudHeight = MediaQuery.of(context).padding.top + 52.0;
      final bottomBarHeight = MediaQuery.of(context).padding.bottom + 150.0;
      final availableHeight = screenHeight - topHudHeight - bottomBarHeight;

      if (vfHeight <= availableHeight) {
        top = topHudHeight + (availableHeight - vfHeight) / 2.0;
      } else {
        top = (screenHeight - vfHeight) / 2.0;
      }
    } else {
      top = (screenHeight - vfHeight) / 2.0;
    }

    return Rect.fromLTWH(left, top, vfWidth, vfHeight);
  }

  /// Responsive live camera viewfinder with hardware Skia clip matching aspect ratio
  Widget _buildCameraViewfinder(Rect vfRect) {
    if (_isDemoMode) {
      return Positioned.fromRect(
        rect: vfRect,
        child: GestureDetector(
          onTapUp: (details) => _handleViewfinderTap(details, vfRect),
          behavior: HitTestBehavior.opaque,
          child: Container(
            color: const Color(0xFF0F172A),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Container(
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
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset(
                        'assets/images/fulook_full_logo.png',
                        height: 60,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B).withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: const Text(
                          'KÍNH NGẮM XEM TRƯỚC (DEMO MODE)',
                          style: TextStyle(
                            color: Color(0xFF94A3B8),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                          ),
                        ),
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

    if (!_isCameraInitialized || _controller == null) {
      return const Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          valueColor: AlwaysStoppedAnimation<Color>(Colors.white70),
        ),
      );
    }

    final controller = _controller!;
    final isWindowLandscape = MediaQuery.of(context).orientation == Orientation.landscape;
    double previewW = vfRect.width;
    double previewH = vfRect.height;
    if (controller.value.previewSize != null) {
      if (isWindowLandscape) {
        previewW = controller.value.previewSize!.width;
        previewH = controller.value.previewSize!.height;
      } else {
        previewW = controller.value.previewSize!.height;
        previewH = controller.value.previewSize!.width;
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

  /// Dedicated full-screen permission view matching Figma Screen 32
  Widget _buildDedicatedPermissionView() {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: SafeArea(
          child: Stack(
            children: [
              // Top Right: Gallery button & Settings button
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

              // Centered clean permission card
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 108,
                        height: 108,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: const Color(0xFF2563EB).withValues(alpha: 0.5), width: 1.5),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF2563EB).withValues(alpha: 0.28),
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
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Fulook cần quyền truy cập máy ảnh và vị trí để chụp ảnh khảo sát và đóng dấu tọa độ chính xác.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 14,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 32),
                      // Primary button: Bắt đầu cấp quyền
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
                            final currentStatus = await Permission.camera.status;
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
                            } else {
                              if (mounted) {
                                setState(() {
                                  _cameraErrorMessage = 'Quyền máy ảnh chưa được cấp. Vui lòng cấp quyền trong Cài đặt.';
                                });
                              }
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF2563EB),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            elevation: 0,
                          ),
                          child: const Text(
                            'Bắt đầu cấp quyền',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      // Secondary button: Mở Cài đặt máy
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          onPressed: () async {
                            await openAppSettings();
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFCBD5E1),
                            side: const BorderSide(color: Color(0xFF334155)),
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text(
                            'Mở Cài đặt máy',
                            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                          ),
                        ),
                      ),
                      if (kIsWeb) ...[
                        const SizedBox(height: 12),
                        // Tertiary button: Chế độ xem trước giao diện máy ảnh (Chỉ dành cho trình duyệt Web trên PC)
                        SizedBox(
                          width: double.infinity,
                          child: TextButton.icon(
                            onPressed: () {
                              setState(() {
                                _isDemoMode = true;
                                _cameraErrorMessage = null;
                              });
                            },
                            icon: const Icon(Icons.remove_red_eye_outlined, size: 18),
                            label: const Text('Xem thử giao diện máy ảnh (Dành cho Web PC)'),
                            style: TextButton.styleFrom(
                              foregroundColor: const Color(0xFF60A5FA),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Animated focus/exposure indicator ring
  Widget _buildFocusRing() {
    if (_focusPoint == null) return const SizedBox.shrink();

    return Positioned(
      left: _focusPoint!.dx - 36,
      top: _focusPoint!.dy - 36,
      child: AnimatedBuilder(
        animation: _focusAnimController,
        builder: (context, child) {
          final opacity = _focusOpacityAnim.value;
          if (opacity <= 0) return const SizedBox.shrink();

          return Opacity(
            opacity: opacity,
            child: Transform.scale(
              scale: _focusScaleAnim.value,
              child: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: const Color(0xFFFFD600), // Vibrant camera focus yellow
                    width: 1.5,
                  ),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Infallible high-contrast watermark text drop shadows for pristine readability over any surface
  static const _kWatermarkShadows = [
    Shadow(color: Colors.black, offset: Offset(1.5, 1.5), blurRadius: 4.0),
    Shadow(color: Colors.black, offset: Offset(-1.0, -1.0), blurRadius: 3.0),
    Shadow(color: Colors.black87, offset: Offset(1.0, -1.0), blurRadius: 3.0),
    Shadow(color: Colors.black87, offset: Offset(-1.0, 1.0), blurRadius: 3.0),
  ];

  /// Live Watermark directly on camera viewfinder - strictly aligned 1:1 with captured photo output!
  Widget _buildLiveWatermarkPreview(Rect vfRect) {
    final settings = SettingsController.instance.settings;

    final timeStr = DateFormat('HH:mm:ss').format(_currentTimestamp);
    final dateStr = DateFormat('dd/MM/yyyy').format(_currentTimestamp);

    final coordStr = LocationService.formatCoordinates(_currentPosition);
    final altStr = LocationService.formatAltitude(_currentPosition);
    final headingStr = (_currentPosition != null && _currentPosition!.heading >= 0)
        ? LocationService.formatHeading(_currentPosition!.heading)
        : '';
    final accStr = (_currentPosition != null && _currentPosition!.accuracy > 0)
        ? LocationService.formatAccuracy(_currentPosition!.accuracy)
        : '';
    final addr = _currentAddress ?? LocationService.instance.currentAddress;
    final note = settings.showCustomNote && settings.customNote.trim().isNotEmpty
        ? settings.customNote.trim()
        : null;

    final minDim = vfRect.width < vfRect.height ? vfRect.width : vfRect.height;
    final margin = minDim * 0.04; // Proportional margin matching WatermarkService!

    // Prevent any overlap between watermark and top HUD or bottom control bar across all aspect ratios
    final screenHeight = MediaQuery.of(context).size.height;
    final bottomBarHeight = 220.0 + MediaQuery.of(context).padding.bottom;
    final topHudHeight = 64.0 + MediaQuery.of(context).padding.top;

    final bottomClearance = screenHeight - vfRect.bottom;
    final safeBottom = math.max(margin, bottomBarHeight - bottomClearance);

    final topClearance = vfRect.top;
    final safeTop = math.max(margin, topHudHeight - topClearance);

    double? left;
    double? right;
    double? top;
    double? bottom;
    int quarterTurns = 0;
    CrossAxisAlignment crossAlign = CrossAxisAlignment.start;

    if (_deviceQuarterTurns == 1) {
      // Landscape Left: user's bottom-left is Left-Top in portrait coordinate space
      left = margin + 8;
      top = safeTop + 8;
      quarterTurns = 1;
      crossAlign = CrossAxisAlignment.start;
    } else if (_deviceQuarterTurns == 3) {
      // Landscape Right: user's bottom-left is Right-Bottom in portrait coordinate space
      right = margin + 8;
      bottom = safeBottom + 8;
      quarterTurns = 3;
      crossAlign = CrossAxisAlignment.start;
    } else if (_deviceQuarterTurns == 2) {
      right = margin + 8;
      top = safeTop + 8;
      quarterTurns = 2;
      crossAlign = CrossAxisAlignment.start;
    } else {
      // Portrait mode: position according to user settings (default bottomLeft)
      quarterTurns = 0;
      switch (settings.watermarkPosition) {
        case WatermarkPosition.topLeft:
          left = margin;
          top = safeTop;
          crossAlign = CrossAxisAlignment.start;
          break;
        case WatermarkPosition.topRight:
          right = margin;
          top = safeTop;
          crossAlign = CrossAxisAlignment.end;
          break;
        case WatermarkPosition.bottomRight:
          right = margin;
          bottom = safeBottom;
          crossAlign = CrossAxisAlignment.end;
          break;
        case WatermarkPosition.bottomLeft:
          left = margin;
          bottom = safeBottom;
          crossAlign = CrossAxisAlignment.start;
          break;
      }
    }

    final maxContentWidth = _isLandscapeMode
        ? (vfRect.height * 0.70).clamp(240.0, 480.0)
        : (vfRect.width * 0.82).clamp(200.0, 360.0);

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
                    // App Name / Brand indicator with official Fulook icon
                    if (settings.showAppName && settings.appName.trim().isNotEmpty) ...[
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Image.asset(
                            'assets/images/fulook_icon.png',
                            width: 14,
                            height: 14,
                            fit: BoxFit.contain,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            settings.appName.trim().toUpperCase(),
                            style: const TextStyle(
                              color: Color(0xFF60A5FA),
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                              shadows: _kWatermarkShadows,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                    ],

                    // Big Clock "08:24:36" (bold 18sp white) + Date "28/11/2026"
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
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              fontFamily: 'monospace',
                              letterSpacing: 0.5,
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

                    // Coordinates "21.0275° N, 105.8142° E"
                    if (settings.showCoordinates && coordStr.isNotEmpty) ...[
                      Text(
                        coordStr,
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

                    // Altitude & Accuracy "Cao độ: 15m • Sai số: ±3m"
                    if ((settings.showAltitude && _currentPosition != null) ||
                        (settings.showAccuracy && accStr.isNotEmpty)) ...[
                      Text(
                        [
                          if (settings.showAltitude && _currentPosition != null) 'Cao độ: $altStr',
                          if (settings.showAccuracy && accStr.isNotEmpty) 'Sai số: $accStr',
                        ].join(' • '),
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

                    // Compass Heading "Hướng: 135° SE (Đông Nam)"
                    if (settings.showHeading && headingStr.isNotEmpty) ...[
                      Text(
                        'Hướng: $headingStr',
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

                    // Detailed street address with clean text wrap
                    if (settings.showAddress && addr != null && addr.trim().isNotEmpty) ...[
                      Text(
                        addr.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFF1F5F9),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w400,
                          height: 1.3,
                          shadows: _kWatermarkShadows,
                        ),
                      ),
                    ],

                    // Custom Survey Note
                    if (note != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Ghi chú: $note',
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

  /// Aspect ratio toggle button on Top HUD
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

    return GestureDetector(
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
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.20),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.25),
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
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ),
    );
  }

  /// Top minimalist HUD matching Figma Screen 5 & 7 (Flash toggle, Aspect ratio toggle, Compact GPS pill, Tools sheet, Settings)
  Widget _buildTopHud() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top + 6,
          left: 14,
          right: 14,
          bottom: 10,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.25),
              Colors.transparent,
            ],
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Left Controls: Flash toggle & Aspect ratio toggle (hidden during video recording)
            _isRecordingVideo
                ? const SizedBox(width: 38)
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedRotation(
                        turns: _deviceRotationTurns,
                        duration: const Duration(milliseconds: 250),
                        child: _buildFlashButton(),
                      ),
                      const SizedBox(width: 8),
                      AnimatedRotation(
                        turns: _deviceRotationTurns,
                        duration: const Duration(milliseconds: 250),
                        child: _buildAspectRatioButton(),
                      ),
                    ],
                  ),

            // Center: Video Recording Timer Pill + Persistent GPS Lock Indicator Pill
            Flexible(
              child: Center(
                child: AnimatedRotation(
                  turns: _deviceRotationTurns,
                  duration: const Duration(milliseconds: 250),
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
            ),

            // Right Controls: Quick Rotate, Tools button ("Công cụ chụp") & Settings button
            _isRecordingVideo
                ? const SizedBox(width: 38)
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedRotation(
                        turns: _deviceRotationTurns,
                        duration: const Duration(milliseconds: 250),
                        child: _buildIconButton(
                          icon: Icons.screen_rotation_rounded,
                          tooltip: _isLandscapeMode ? 'Chế độ xoay: Ngang' : 'Chế độ xoay: Dọc',
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            setState(() => _manualLandscape = !_manualLandscape);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      AnimatedRotation(
                        turns: _deviceRotationTurns,
                        duration: const Duration(milliseconds: 250),
                        child: _buildIconButton(
                          icon: Icons.grid_view_rounded,
                          tooltip: 'Công cụ chụp',
                          onPressed: _showShootingToolsSheet,
                        ),
                      ),
                      const SizedBox(width: 8),
                      AnimatedRotation(
                        turns: _deviceRotationTurns,
                        duration: const Duration(milliseconds: 250),
                        child: _buildIconButton(
                          icon: Icons.settings_outlined,
                          tooltip: 'Cài đặt',
                          onPressed: _openSettings,
                        ),
                      ),
                    ],
                  ),
          ],
        ),
      ),
    );
  }

  /// "Công cụ chụp" modal bottom sheet matching Figma Screen 7 (Timer, Grid 3x3, Flash, Note)
  void _showShootingToolsSheet() {
    HapticFeedback.lightImpact();
    final noteController = TextEditingController(
      text: SettingsController.instance.settings.customNote,
    );

    showModalBottomSheet(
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

            return SingleChildScrollView(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 12,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Drag Handle
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFF334155),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Sheet Header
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
                        icon: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8), size: 22),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 0. Tỉ lệ khung hình
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFF334155), width: 1.0),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.aspect_ratio_rounded, color: Color(0xFF3B82F6), size: 20),
                            SizedBox(width: 8),
                            Text(
                              'Tỉ lệ khung hình',
                              style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: CameraAspectRatio.values.map((r) {
                            final isSel = settings.aspectRatio == r;
                            return Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  SettingsController.instance.updateSettings(aspectRatio: r);
                                  setSheetState(() {});
                                  setState(() {});
                                },
                                child: Container(
                                  margin: const EdgeInsets.symmetric(horizontal: 3),
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  decoration: BoxDecoration(
                                    color: isSel ? const Color(0xFF2563EB) : const Color(0xFF0F172A),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: isSel ? const Color(0xFF3B82F6) : const Color(0xFF334155),
                                      width: 1,
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      r.displayName,
                                      style: TextStyle(
                                        color: isSel ? Colors.white : const Color(0xFF94A3B8),
                                        fontSize: 12,
                                        fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 1. Hẹn giờ chụp
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFF334155), width: 1.0),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.timer_outlined, color: Color(0xFF3B82F6), size: 20),
                            SizedBox(width: 8),
                            Text(
                              'Hẹn giờ chụp',
                              style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [0, 3, 5, 10].map((s) {
                            final isSel = timerSecs == s;
                            final label = s == 0 ? 'Tắt' : '${s}s';
                            return Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  SettingsController.instance.updateSettings(timerSeconds: s);
                                  setSheetState(() {});
                                  setState(() {});
                                },
                                child: Container(
                                  margin: const EdgeInsets.symmetric(horizontal: 3),
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  decoration: BoxDecoration(
                                    color: isSel ? const Color(0xFF2563EB) : const Color(0xFF0F172A),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: isSel ? const Color(0xFF3B82F6) : const Color(0xFF334155),
                                      width: 1,
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        color: isSel ? Colors.white : const Color(0xFF94A3B8),
                                        fontSize: 13,
                                        fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 2. Lưới căn chỉnh 3x3
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFF334155), width: 1.0),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.grid_on_rounded, color: Color(0xFF3B82F6), size: 20),
                            SizedBox(width: 8),
                            Text(
                              'Lưới căn chỉnh 3x3',
                              style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        Switch.adaptive(
                          value: showGrid,
                          activeTrackColor: const Color(0xFF2563EB),
                          activeThumbColor: Colors.white,
                          onChanged: (val) {
                            HapticFeedback.selectionClick();
                            SettingsController.instance.updateSettings(showGrid: val);
                            setSheetState(() {});
                            setState(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 3. Đèn Flash
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFF334155), width: 1.0),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.flash_on_rounded, color: Color(0xFF3B82F6), size: 20),
                            SizedBox(width: 8),
                            Text(
                              'Đèn Flash',
                              style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            _buildFlashSheetOption(FlashMode.off, 'Tắt', ctx, setSheetState),
                            _buildFlashSheetOption(FlashMode.auto, 'Tự động', ctx, setSheetState),
                            _buildFlashSheetOption(FlashMode.always, 'Bật', ctx, setSheetState),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 4. Ghi chú khảo sát
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFF334155), width: 1.0),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.edit_note_rounded, color: Color(0xFF3B82F6), size: 20),
                                SizedBox(width: 8),
                                Text(
                                  'Ghi chú khảo sát',
                                  style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                            Switch.adaptive(
                              value: showNote,
                              activeTrackColor: const Color(0xFF2563EB),
                              activeThumbColor: Colors.white,
                              onChanged: (val) {
                                HapticFeedback.selectionClick();
                                SettingsController.instance.updateSettings(showCustomNote: val);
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
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              hintText: 'Nhập ghi chú hoặc tên dự án...',
                              hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                              filled: true,
                              fillColor: const Color(0xFF0F172A),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: Color(0xFF334155)),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: Color(0xFF334155)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: Color(0xFF3B82F6), width: 1.5),
                              ),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            ),
                            onChanged: (text) {
                              SettingsController.instance.updateSettings(customNote: text.trim());
                              setState(() {});
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildFlashSheetOption(FlashMode mode, String label, BuildContext ctx, StateSetter setSheetState) {
    final isSel = _currentFlashMode == mode;
    return Expanded(
      child: GestureDetector(
        onTap: () async {
          HapticFeedback.selectionClick();
          if (_controller != null && _isCameraInitialized) {
            try {
              await _controller!.setFlashMode(mode);
            } catch (_) {}
          }
          setState(() => _currentFlashMode = mode);
          setSheetState(() {});
        },
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 3),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSel ? const Color(0xFF2563EB) : const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSel ? const Color(0xFF3B82F6) : const Color(0xFF334155),
              width: 1,
            ),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: isSel ? Colors.white : const Color(0xFF94A3B8),
                fontSize: 13,
                fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Video recording timer pill with pulsing red dot and mm:ss time display
  Widget _buildRecordingTimerPill() {
    final minutes = (_recordingSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (_recordingSeconds % 60).toString().padLeft(2, '0');
    final timeStr = '$minutes:$seconds';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: const Color(0xFFFF3B30).withValues(alpha: 0.6),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: _recordingPulseAnimController,
            child: Container(
              width: 10,
              height: 10,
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
          const SizedBox(width: 8),
          Text(
            timeStr,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
              letterSpacing: 1.0,
            ),
          ),
        ],
      ),
    );
  }

  /// Flash toggle button with glassmorphism feel
  Widget _buildFlashButton() {
    IconData icon;
    Color iconColor = Colors.white;
    String flashLabel;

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

    return _buildIconButton(
      icon: icon,
      iconColor: iconColor,
      tooltip: 'Đèn flash: $flashLabel',
      onPressed: _toggleFlash,
    );
  }

  /// GPS status indicator with soft glowing status dot
  Widget _buildGpsIndicatorPill() {
    Color dotColor;
    String statusText;
    bool isGlowing = false;

    // Strict lock verification: accuracy must be <= 100m to prevent showing "ĐÃ KHÓA GPS" on coarse fixes
    final bool isAccurateLock = _gpsStatus == GpsStatus.locked &&
        _currentPosition != null &&
        _currentPosition!.accuracy > 0 &&
        _currentPosition!.accuracy <= 100;

    if (isAccurateLock) {
      dotColor = const Color(0xFF34C759); // Apple-style emerald green
      statusText = 'ĐÃ KHÓA GPS';
      isGlowing = true;
    } else {
      switch (_gpsStatus) {
        case GpsStatus.locked:
        case GpsStatus.searching:
          dotColor = const Color(0xFFFFB300); // Amber searching
          statusText = 'TÌM TỌA ĐỘ';
          isGlowing = true;
          break;
        case GpsStatus.disabled:
          dotColor = const Color(0xFFE53935);
          statusText = 'TẮT ĐỊNH VỊ';
          break;
        case GpsStatus.denied:
          dotColor = const Color(0xFF757575);
          statusText = 'CHƯA CẤP QUYỀN';
          break;
      }
    }

    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        LocationService.instance.checkAndRequestPermission();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.20),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.25),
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
                          color: dotColor.withValues(alpha: 0.6),
                          blurRadius: 5,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                statusText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Sleek circular icon button for HUD controls with transparent frosted glass feel
  Widget _buildIconButton({
    required IconData icon,
    required VoidCallback onPressed,
    String? tooltip,
    Color iconColor = Colors.white,
    double size = 40,
    double iconSize = 20,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(size / 2),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.28),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.20),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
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
  }

  /// Bottom flagship control bar: Zoom Pills, Mode Slider, Thumbnail, Shutter Button, Switch Camera
  Widget _buildBottomControlBar() {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).padding.bottom + 12,
          top: 10,
          left: 32,
          right: 32,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              Colors.black.withValues(alpha: 0.28),
              Colors.transparent,
            ],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Floating Flagship Quick-Zoom Pills
            AnimatedRotation(
              turns: _deviceRotationTurns,
              duration: const Duration(milliseconds: 250),
              child: _buildQuickZoomPills(),
            ),
            const SizedBox(height: 10),

            // Mode selector: ẢNH | VIDEO
            AnimatedRotation(
              turns: _deviceRotationTurns,
              duration: const Duration(milliseconds: 250),
              child: _buildModeSelector(),
            ),
            const SizedBox(height: 14),

            // Controls row: Thumbnail, Shutter Button, Switch Camera
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Left: Recent photo / video thumbnail
                AnimatedRotation(
                  turns: _deviceRotationTurns,
                  duration: const Duration(milliseconds: 250),
                  child: _buildThumbnailButton(),
                ),

                // Center: Tactile circular shutter button (Photo / Video transform)
                AnimatedRotation(
                  turns: _deviceRotationTurns,
                  duration: const Duration(milliseconds: 250),
                  child: _buildShutterButton(),
                ),

                // Right: Camera flip switch button
                AnimatedRotation(
                  turns: _deviceRotationTurns,
                  duration: const Duration(milliseconds: 250),
                  child: _buildCameraSwitchButton(),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Floating Flagship Quick-Zoom Pills (e.g. 0.5x, 1x, 2x, 5x, 10x)
  Widget _buildQuickZoomPills() {
    final levels = _getAvailableZoomLevels();
    if (levels.length <= 1) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.40),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.10),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: levels.map((zoom) {
          final isSelected = (_currentZoomLevel - zoom).abs() < 0.2;
          final label = zoom < 1.0
              ? '${zoom.toStringAsFixed(1)}x'
              : (zoom % 1 == 0 ? '${zoom.toInt()}x' : '${zoom.toStringAsFixed(1)}x');

          return GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              _onZoomChanged(zoom);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 36,
              height: 36,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isSelected
                    ? const Color(0xFF2563EB)
                    : Colors.transparent,
              ),
              child: Center(
                child: Text(
                  label,
                  style: TextStyle(
                    color: isSelected ? Colors.white : const Color(0xFF94A3B8),
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  /// Sleek floating live zoom indicator pill (e.g. 1.8x, 3.4x) fading out after 1.5s
  Widget _buildLiveZoomIndicatorOverlay() {
    return Positioned(
      bottom: 220, // Centered just above quick zoom pills & bottom controls
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 250),
          opacity: _showZoomIndicator ? 1.0 : 0.0,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF0D131D).withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.6),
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
                  color: Color(0xFF3B82F6),
                  fontSize: 14,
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

  /// Photo / Video mode slider/selector above shutter button (Figma style with blue pill indicator)
  Widget _buildModeSelector() {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: _isRecordingVideo ? 0.0 : 1.0,
      child: IgnorePointer(
        ignoring: _isRecordingVideo,
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: const Color(0xFF141C28).withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0xFF243248), width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 10,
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

  /// Mode selection button pill with active Electric Dodger Blue (#2563EB) indicator
  Widget _buildModeOption(CameraMode mode, String label) {
    final isSelected = _cameraMode == mode;
    return GestureDetector(
      onTap: () {
        if (_countdownRemaining > 0) {
          _cancelCountdown();
        }
        if (_cameraMode != mode && !_isRecordingVideo && !_isCapturing) {
          HapticFeedback.selectionClick();
          setState(() {
            _cameraMode = mode;
          });
          if (mode == CameraMode.video) {
            // Proactively request microphone permission on mode switch so video starts instantly
            Permission.microphone.request();
          }
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF2563EB) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : const Color(0xFF94A3B8),
            fontSize: 13,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            letterSpacing: 1.2,
          ),
        ),
      ),
    );
  }

  /// Recent photo or video thumbnail button linking to GalleryScreen
  Widget _buildThumbnailButton() {
    final hasThumbnail = _latestThumbnailPath != null &&
        File(_latestThumbnailPath!).existsSync();
    final isVideo = _latestThumbnailPath != null &&
        StorageService.isVideo(_latestThumbnailPath!);

    return Opacity(
      opacity: _isRecordingVideo ? 0.3 : 1.0,
      child: IgnorePointer(
        ignoring: _isRecordingVideo,
        child: GestureDetector(
          onTap: _openGallery,
          child: Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: const Color(0xFF334155),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: hasThumbnail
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
                            size: 28,
                          ),
                        ),
                      )
                    : Image.file(
                        File(_latestThumbnailPath!),
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) => const Icon(
                          Icons.photo_library_outlined,
                          color: Color(0xFF94A3B8),
                          size: 24,
                        ),
                      ))
                : const Icon(
                    Icons.photo_library_outlined,
                    color: Color(0xFF94A3B8),
                    size: 24,
                  ),
          ),
        ),
      ),
    );
  }

  /// Tactile flagship circular shutter button
  /// In photo mode: white circular button
  /// In video mode: idle red circle; recording red rounded square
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
        setState(() => _isShutterPressed = false);
      },
      child: AnimatedScale(
        scale: _isShutterPressed ? 0.90 : 1.0,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeOutCubic,
        child: Container(
          width: 80,
          height: 80,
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
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOutCubic,
                    width: _isRecordingVideo ? 32 : 62,
                    height: _isRecordingVideo ? 32 : 62,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFF3B30),
                      borderRadius: BorderRadius.circular(_isRecordingVideo ? 8 : 31),
                    ),
                  )
                : Container(
                    width: 62,
                    height: 62,
                    decoration: BoxDecoration(
                      color: _isCapturing ? Colors.white70 : Colors.white,
                      shape: BoxShape.circle,
                    ),
                    child: _isCapturing
                        ? const Center(
                            child: SizedBox(
                              width: 28,
                              height: 28,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.8,
                                valueColor: AlwaysStoppedAnimation<Color>(Colors.black87),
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

  /// Camera flip switch button with 180° rotation
  Widget _buildCameraSwitchButton() {
    return Opacity(
      opacity: _isRecordingVideo ? 0.3 : 1.0,
      child: IgnorePointer(
        ignoring: _isRecordingVideo,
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
            onPressed: _switchCamera,
          ),
        ),
      ),
    );
  }

  /// Mechanical shutter blink flash overlay (only renders during active shutter press)
  Widget _buildShutterFlashOverlay() {
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _shutterFlashAnimController,
          builder: (context, child) {
            if (!_shutterFlashAnimController.isAnimating) return const SizedBox.shrink();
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

  /// Rule-of-thirds grid line overlay inside active viewfinder
  Widget _buildRuleOfThirdsGrid(Rect vfRect) {
    if (!SettingsController.instance.settings.showGrid) return const SizedBox.shrink();

    return Positioned.fromRect(
      rect: vfRect,
      child: IgnorePointer(
        child: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.5)))),
                  Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.5)))),
                  Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.5)))),
                ],
              ),
            ),
            Expanded(
              child: Row(
                children: [
                  Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.5)))),
                  Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.5)))),
                  Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.5)))),
                ],
              ),
            ),
            Expanded(
              child: Row(
                children: [
                  Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.5)))),
                  Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.5)))),
                  Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.5)))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Self-timer visual countdown overlay
  Widget _buildCountdownOverlay() {
    if (_countdownRemaining <= 0) return const SizedBox.shrink();

    return Positioned.fill(
      child: Container(
        color: Colors.black.withValues(alpha: 0.55),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 128,
                height: 128,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFFFFD600), width: 3),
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
                      fontSize: 68,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -1,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 28),
              TextButton.icon(
                onPressed: _cancelCountdown,
                icon: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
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
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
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
