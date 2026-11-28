import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/settings_model.dart';
import '../services/location_service.dart';
import '../services/storage_service.dart';
import '../services/watermark_service.dart';
import 'gallery_screen.dart';
import 'settings_screen.dart';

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
  String? _cameraErrorMessage;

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
      final cameras = await availableCameras();
      if (!mounted) return;

      if (cameras.isEmpty) {
        setState(() {
          _cameraErrorMessage = 'No camera found on this device.';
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
          _cameraErrorMessage = 'Unable to access camera: $e';
        });
      }
    }
  }

  Future<void> _setupCameraController(CameraDescription cameraDescription) async {
    final prevController = _controller;
    _controller = null;
    if (mounted) {
      setState(() {
        _isCameraInitialized = false;
        _isCameraBusy = true;
      });
    }

    await prevController?.dispose();

    final newController = CameraController(
      cameraDescription,
      ResolutionPreset.veryHigh,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );

    try {
      await newController.initialize();
      // Apply preferred flash mode
      await newController.setFlashMode(_currentFlashMode);
      final minZ = await newController.getMinZoomLevel();
      final maxZ = (await newController.getMaxZoomLevel()).clamp(1.0, 8.0);
      _minZoomLevel = minZ;
      _maxZoomLevel = maxZ;
      _currentZoomLevel = 1.0;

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
          _cameraErrorMessage = 'Failed to initialize camera preview: $e';
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      controller.dispose();
      setState(() {
        _isCameraInitialized = false;
      });
    } else if (state == AppLifecycleState.resumed) {
      if (_cameras.isNotEmpty) {
        _setupCameraController(_cameras[_selectedCameraIndex]);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _gpsStatusSub?.cancel();
    _positionSub?.cancel();
    _addressSub?.cancel();
    _focusAnimController.dispose();
    _shutterFlashAnimController.dispose();
    _switchAnimController.dispose();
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
    if (_cameras.length < 2 || _isCameraBusy) return;
    HapticFeedback.lightImpact();

    _switchAnimController.forward(from: 0.0);

    final nextIndex = (_selectedCameraIndex + 1) % _cameras.length;
    _selectedCameraIndex = nextIndex;
    await _setupCameraController(_cameras[nextIndex]);
  }

  /// Tap-to-focus on preview with animated ring
  Future<void> _handleViewfinderTap(TapUpDetails details, BoxConstraints constraints) async {
    if (_controller == null || !_isCameraInitialized) return;

    final offset = details.localPosition;
    final double x = (offset.dx / constraints.maxWidth).clamp(0.0, 1.0);
    final double y = (offset.dy / constraints.maxHeight).clamp(0.0, 1.0);

    setState(() {
      _focusPoint = offset;
    });

    _focusAnimController.forward(from: 0.0);

    try {
      await _controller!.setFocusPoint(Offset(x, y));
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
    if ((newZoom - _currentZoomLevel).abs() > 0.05) {
      _currentZoomLevel = newZoom;
      try {
        await _controller!.setZoomLevel(_currentZoomLevel);
        if (mounted) setState(() {});
      } catch (_) {}
    }
  }

  /// Main shutter capture routine:
  /// Captures photo -> gets GPS fix -> applies watermark -> saves to album -> updates thumbnail
  Future<void> _capturePhoto() async {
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
      // 1. Take raw picture from camera sensor
      final XFile rawFile = await _controller!.takePicture();

      // 2. Fetch fresh GPS fix (with fallback to last known)
      final position = await LocationService.instance.getCurrentPosition(
        timeout: const Duration(seconds: 2),
      );

      // 3. Apply offline pixel watermark stamping in background isolate
      final settings = SettingsController.instance.settings;
      final stampedFile = await WatermarkService.instance.applyWatermark(
        imagePath: rawFile.path,
        settings: settings,
        position: position,
        address: _currentAddress ?? LocationService.instance.currentAddress,
        timestamp: DateTime.now(),
      );

      // 4. Save to Fulook app storage and device native gallery album
      final savedFile = await StorageService.instance.savePhoto(stampedFile);

      // 5. Update bottom control bar thumbnail
      if (mounted) {
        setState(() {
          _latestThumbnailPath = savedFile.path;
        });
      }

      // Soft confirmation haptic
      HapticFeedback.mediumImpact();
    } catch (e) {
      debugPrint('Photo capture failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save photo: $e'),
            backgroundColor: const Color(0xFFE53935),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isCapturing = false;
        });
      }
    }
  }

  /// Open Gallery screen and refresh thumbnail upon return
  Future<void> _openGallery() async {
    HapticFeedback.lightImpact();
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const GalleryScreen()),
    );
    _loadLatestThumbnail();
  }

  /// Open Settings screen and reload settings upon return
  Future<void> _openSettings() async {
    HapticFeedback.lightImpact();
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
    await SettingsController.instance.load();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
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
              return Stack(
                fit: StackFit.expand,
                children: [
                  // 1. Live Camera Viewfinder & Tap Focus
                  _buildCameraViewfinder(constraints),

                  // 2. Live On-screen Watermark Preview Overlay
                  _buildLiveWatermarkPreview(),

                  // 3. Tap-to-focus indicator ring
                  _buildFocusRing(),

                  // 4. Top Minimalist HUD (Flash toggle, GPS indicator, Settings button)
                  _buildTopHud(),

                  // 5. Bottom Control Bar (Thumbnail, Shutter Button, Switch Camera)
                  _buildBottomControlBar(),

                  // 6. Mechanical Shutter Blink Flash Overlay
                  _buildShutterFlashOverlay(),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// Responsive live camera viewfinder with letterboxed/aspect-fitted layout
  Widget _buildCameraViewfinder(BoxConstraints constraints) {
    if (_cameraErrorMessage != null) {
      return _buildCameraErrorView();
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
    final previewRatio = controller.value.aspectRatio;

    return GestureDetector(
      onTapUp: (details) => _handleViewfinderTap(details, constraints),
      onScaleStart: _handleScaleStart,
      onScaleUpdate: _handleScaleUpdate,
      behavior: HitTestBehavior.opaque,
      child: Center(
        child: ClipRect(
          child: AspectRatio(
            aspectRatio: 1 / previewRatio,
            child: CameraPreview(controller),
          ),
        ),
      ),
    );
  }

  /// Sleek dark error empty-state with permission retry
  Widget _buildCameraErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.photo_camera_outlined,
                size: 48,
                color: Colors.white70,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Camera Access',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _cameraErrorMessage ?? 'Camera permission is required.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 14,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () {
                setState(() => _cameraErrorMessage = null);
                _initCameras();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                elevation: 0,
              ),
              child: const Text(
                'Retry Access',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
          ],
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

  /// Live on-screen watermark preview text matching user settings
  Widget _buildLiveWatermarkPreview() {
    final settings = SettingsController.instance.settings;

    final lines = <String>[];
    if (settings.showAppName && settings.appName.trim().isNotEmpty) {
      lines.add(settings.appName.trim().toUpperCase());
    }
    if (settings.showDateTime) {
      lines.add(DateFormat('yyyy-MM-dd  HH:mm:ss').format(_currentTimestamp));
    }
    if (settings.showCoordinates) {
      lines.add(LocationService.formatCoordinates(_currentPosition));
    }
    if (settings.showAltitude) {
      lines.add(LocationService.formatAltitude(_currentPosition));
    }
    if (settings.showAddress) {
      final addr = _currentAddress ?? LocationService.instance.currentAddress;
      if (addr != null && addr.trim().isNotEmpty) {
        lines.add(addr.trim());
      }
    }

    if (lines.isEmpty) return const SizedBox.shrink();

    Alignment alignment;
    CrossAxisAlignment crossAlign;
    switch (settings.watermarkPosition) {
      case WatermarkPosition.topLeft:
        alignment = Alignment.topLeft;
        crossAlign = CrossAxisAlignment.start;
        break;
      case WatermarkPosition.topRight:
        alignment = Alignment.topRight;
        crossAlign = CrossAxisAlignment.end;
        break;
      case WatermarkPosition.bottomRight:
        alignment = Alignment.bottomRight;
        crossAlign = CrossAxisAlignment.end;
        break;
      case WatermarkPosition.bottomLeft:
        alignment = Alignment.bottomLeft;
        crossAlign = CrossAxisAlignment.start;
        break;
    }

    return Positioned.fill(
      child: IgnorePointer(
        child: Padding(
          padding: const EdgeInsets.only(
            left: 20,
            right: 20,
            top: 100,
            bottom: 150,
          ),
          child: Align(
            alignment: alignment,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: crossAlign,
                children: lines.map((line) {
                  return Text(
                    line,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.6,
                      height: 1.35,
                      shadows: [
                        Shadow(
                          color: Colors.black,
                          offset: Offset(1, 1),
                          blurRadius: 3,
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Top minimalist HUD with Flash toggle, GPS pill, and Settings button
  Widget _buildTopHud() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top + 8,
          left: 16,
          right: 16,
          bottom: 12,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.7),
              Colors.transparent,
            ],
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Flash Mode Toggle Button
            _buildFlashButton(),

            // Hardware GPS Status Pill
            _buildGpsIndicatorPill(),

            // Settings Screen Button
            _buildIconButton(
              icon: Icons.tune_rounded,
              tooltip: 'Settings',
              onPressed: _openSettings,
            ),
          ],
        ),
      ),
    );
  }

  /// Flash toggle button with glassmorphism feel
  Widget _buildFlashButton() {
    IconData icon;
    Color iconColor = Colors.white;

    switch (_currentFlashMode) {
      case FlashMode.off:
        icon = Icons.flash_off_rounded;
        iconColor = Colors.white70;
        break;
      case FlashMode.auto:
        icon = Icons.flash_auto_rounded;
        iconColor = const Color(0xFFFFD600);
        break;
      case FlashMode.always:
      case FlashMode.torch:
        icon = Icons.flash_on_rounded;
        iconColor = const Color(0xFFFFD600);
        break;
    }

    return _buildIconButton(
      icon: icon,
      iconColor: iconColor,
      tooltip: 'Flash: ${_currentFlashMode.name}',
      onPressed: _toggleFlash,
    );
  }

  /// GPS status indicator with soft glowing status dot
  Widget _buildGpsIndicatorPill() {
    Color dotColor;
    String statusText;
    bool isGlowing = false;

    switch (_gpsStatus) {
      case GpsStatus.locked:
        dotColor = const Color(0xFF34C759); // Apple-style emerald green
        statusText = 'GPS LOCKED';
        isGlowing = true;
        break;
      case GpsStatus.searching:
        dotColor = const Color(0xFFFFB300); // Amber searching
        statusText = 'SEARCHING GPS';
        isGlowing = true;
        break;
      case GpsStatus.disabled:
        dotColor = const Color(0xFFE53935);
        statusText = 'GPS DISABLED';
        break;
      case GpsStatus.denied:
        dotColor = const Color(0xFF757575);
        statusText = 'NO GPS PERMISSION';
        break;
    }

    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        LocationService.instance.checkAndRequestPermission();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.12),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
                boxShadow: isGlowing
                    ? [
                        BoxShadow(
                          color: dotColor.withValues(alpha: 0.6),
                          blurRadius: 6,
                          spreadRadius: 1.5,
                        ),
                      ]
                    : null,
              ),
            ),
            const SizedBox(width: 7),
            Text(
              statusText,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.9),
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Sleek circular icon button for HUD controls
  Widget _buildIconButton({
    required IconData icon,
    required VoidCallback onPressed,
    String? tooltip,
    Color iconColor = Colors.white,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(24),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.35),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.12),
              width: 0.8,
            ),
          ),
          child: Icon(
            icon,
            color: iconColor,
            size: 21,
          ),
        ),
      ),
    );
  }

  /// Bottom flagship control bar: Thumbnail / Shutter / Camera Switch
  Widget _buildBottomControlBar() {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).padding.bottom + 20,
          top: 24,
          left: 36,
          right: 36,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              Colors.black.withValues(alpha: 0.85),
              Colors.transparent,
            ],
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Left: Recent photo thumbnail
            _buildThumbnailButton(),

            // Center: Tactile circular shutter button
            _buildShutterButton(),

            // Right: Camera switch button
            _buildCameraSwitchButton(),
          ],
        ),
      ),
    );
  }

  /// Recent photo thumbnail button linking to GalleryScreen
  Widget _buildThumbnailButton() {
    final hasThumbnail = _latestThumbnailPath != null &&
        File(_latestThumbnailPath!).existsSync();

    return GestureDetector(
      onTap: _openGallery,
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.25),
            width: 1.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: hasThumbnail
            ? Image.file(
                File(_latestThumbnailPath!),
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => const Icon(
                  Icons.photo_library_outlined,
                  color: Colors.white70,
                  size: 24,
                ),
              )
            : const Icon(
                Icons.photo_library_outlined,
                color: Colors.white70,
                size: 24,
              ),
      ),
    );
  }

  /// Tactile flagship circular shutter button
  Widget _buildShutterButton() {
    return GestureDetector(
      onTapDown: (_) {
        if (!_isCapturing) {
          setState(() => _isShutterPressed = true);
          HapticFeedback.lightImpact();
        }
      },
      onTapUp: (_) {
        if (_isShutterPressed) {
          setState(() => _isShutterPressed = false);
          _capturePhoto();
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
          ),
          padding: const EdgeInsets.all(4),
          child: Container(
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
    );
  }

  /// Camera flip switch button with 180° rotation
  Widget _buildCameraSwitchButton() {
    return RotationTransition(
      turns: Tween<double>(begin: 0.0, end: 0.5).animate(
        CurvedAnimation(
          parent: _switchAnimController,
          curve: Curves.easeInOutCubic,
        ),
      ),
      child: _buildIconButton(
        icon: Icons.flip_camera_ios_rounded,
        tooltip: 'Switch Camera',
        onPressed: _switchCamera,
      ),
    );
  }

  /// Mechanical shutter blink flash overlay
  Widget _buildShutterFlashOverlay() {
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _shutterFlashAnimController,
          builder: (context, child) {
            final opacity = _shutterFlashOpacityAnim.value;
            if (opacity <= 0.0) return const SizedBox.shrink();
            return Container(
              color: Colors.white.withValues(alpha: opacity),
            );
          },
        ),
      ),
    );
  }
}
