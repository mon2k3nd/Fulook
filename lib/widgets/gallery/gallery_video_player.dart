import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/services/location_service.dart';
import 'package:fulook/services/storage_service.dart';
import 'package:fulook/services/watermark_service.dart';
import 'package:fulook/theme/fulook_theme.dart';
import 'package:fulook/widgets/fulook_feedback.dart';
import 'package:fulook/widgets/fulook_watermark_widget.dart';

String _formatVideoDuration(Duration duration) {
  if (duration.inMilliseconds <= 0) return '00:00';
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

/// In-app video player with recorded watermark overlay, scrubbing, speed
/// control, and still-frame extraction for [GalleryScreen].
class FulookInAppVideoPlayer extends StatefulWidget {
  final File videoFile;
  final bool isActive;
  final bool? showControls;
  final ValueChanged<bool>? onControlsVisibilityChanged;
  final ValueListenable<int>? pauseSignal;
  final double bottomInset;
  final VoidCallback? onTap;
  final void Function(Duration duration, Size size, MediaMetadata? metadata)?
  onVideoInfoReady;

  const FulookInAppVideoPlayer({
    super.key,
    required this.videoFile,
    this.isActive = true,
    this.showControls,
    this.onControlsVisibilityChanged,
    this.pauseSignal,
    this.bottomInset = 14.0,
    this.onTap,
    this.onVideoInfoReady,
  });

  @override
  State<FulookInAppVideoPlayer> createState() => _FulookInAppVideoPlayerState();
}

class _FulookInAppVideoPlayerState extends State<FulookInAppVideoPlayer> {
  VideoPlayerController? _controller;
  MediaMetadata? _metadata;
  bool _metadataLoaded = false;

  bool _isInitialized = false;
  bool _hasError = false;
  String _errorMessage = '';
  bool _localShowControls = true;
  bool _isMuted = false;
  double _playbackSpeed = 1.0;
  bool _isScrubbing = false;
  bool _isCapturingFrame = false;
  double _scrubMs = 0.0;
  bool _wasEnded = false;
  Timer? _hideControlsTimer;
  Timer? _skipFeedbackTimer;
  String? _skipFeedbackLabel;
  TapDownDetails? _videoDoubleTapDetails;
  int _loadGeneration = 0;
  DateTime? _fallbackLastModified;

  static const List<double> _speedOptions = [0.5, 1.0, 1.5, 2.0];
  static const MethodChannel _audioCh = MethodChannel(
    'com.fulook.fulook/audio',
  );

  bool get _controlsVisible => widget.showControls ?? _localShowControls;

  @override
  void initState() {
    super.initState();
    _localShowControls = widget.showControls ?? true;
    widget.pauseSignal?.addListener(_handleExternalPause);
    _loadMedia();
  }

  @override
  void didUpdateWidget(covariant FulookInAppVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.pauseSignal != widget.pauseSignal) {
      oldWidget.pauseSignal?.removeListener(_handleExternalPause);
      widget.pauseSignal?.addListener(_handleExternalPause);
    }

    if (oldWidget.videoFile.path != widget.videoFile.path) {
      _loadMedia();
      return;
    }

    if (!widget.isActive && oldWidget.isActive) {
      _hideControlsTimer?.cancel();
      _controller?.pause();
    } else if (widget.isActive && !oldWidget.isActive) {
      final c = _controller;
      if (c != null &&
          c.value.isInitialized &&
          !c.value.isPlaying &&
          !_wasEnded) {
        c.play();
        _startHideControlsTimer();
      }
    }

    if (widget.showControls != null &&
        widget.showControls != oldWidget.showControls) {
      _localShowControls = widget.showControls!;
      if (_localShowControls && (_controller?.value.isPlaying ?? false)) {
        _startHideControlsTimer();
      } else if (!_localShowControls) {
        _hideControlsTimer?.cancel();
      }
    }
  }

  void _handleExternalPause() {
    if (_controller?.value.isPlaying ?? false) {
      _controller?.pause();
      _hideControlsTimer?.cancel();
      _setControlsVisible(true);
    }
  }

  Future<void> _loadMedia() async {
    final gen = ++_loadGeneration;
    _hideControlsTimer?.cancel();

    final oldController = _controller;
    _controller = null;
    oldController?.removeListener(_onVideoTick);
    if (oldController != null) unawaited(oldController.dispose());

    if (mounted) {
      setState(() {
        _metadata = null;
        _metadataLoaded = false;
        _fallbackLastModified = null;
        _isInitialized = false;
        _hasError = false;
        _errorMessage = '';
        _isScrubbing = false;
        _scrubMs = 0.0;
        _wasEnded = false;
        _playbackSpeed = 1.0;
        _skipFeedbackLabel = null;
      });
    }

    unawaited(_loadMetadata(gen));
    await _initPlayer(gen);
  }

  Future<void> _loadMetadata(int gen) async {
    MediaMetadata? loaded;
    DateTime? fallbackModified;
    try {
      loaded = await StorageService.instance.loadMediaMetadata(
        widget.videoFile,
      );
    } catch (_) {}

    if (loaded == null) {
      try {
        fallbackModified = await widget.videoFile.lastModified();
      } catch (_) {}
    }

    if (!mounted || gen != _loadGeneration) return;
    setState(() {
      _metadata = loaded;
      _fallbackLastModified = fallbackModified;
      _metadataLoaded = true;
    });
    _reportVideoInfo();
  }

  Future<void> _initPlayer(int gen) async {
    VideoPlayerController? controller;
    try {
      if (!await widget.videoFile.exists()) {
        if (!mounted || gen != _loadGeneration) return;
        setState(() {
          _hasError = true;
          _errorMessage = AppStrings.t('Tệp video không tồn tại.', 'Video file does not exist.');
        });
        return;
      }
      controller = VideoPlayerController.file(widget.videoFile);
      await controller.initialize();

      if (!mounted || gen != _loadGeneration) {
        await controller.dispose();
        return;
      }

      if (_isMuted) await controller.setVolume(0.0);
      if (_playbackSpeed != 1.0) {
        await controller.setPlaybackSpeed(_playbackSpeed);
      }

      if (!mounted || gen != _loadGeneration) {
        await controller.dispose();
        return;
      }

      controller.addListener(_onVideoTick);
      setState(() {
        _controller = controller;
        _isInitialized = true;
        _hasError = false;
      });

      _reportVideoInfo();

      if (widget.isActive) {
        await controller.play();
        if (mounted && gen == _loadGeneration) _startHideControlsTimer();
      }
    } catch (e) {
      controller?.removeListener(_onVideoTick);
      if (identical(_controller, controller)) {
        _controller = null;
      }
      try {
        await controller?.dispose();
      } catch (_) {}
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _isInitialized = false;
        _hasError = true;
        _errorMessage = FulookFeedback.friendlyError(
          e,
          fallback: AppStrings.t('Không thể phát video này trên thiết bị.', 'Unable to play this video on this device.'),
        );
      });
    }
  }

  void _reportVideoInfo() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final dur = c.value.duration;
    final sz = c.value.size;
    widget.onVideoInfoReady?.call(dur, sz, _metadata);
  }

  void _onVideoTick() {
    final c = _controller;
    if (!mounted || c == null) return;
    final value = c.value;

    if (value.hasError && !_hasError) {
      _hideControlsTimer?.cancel();
      setState(() {
        _hasError = true;
        _errorMessage = FulookFeedback.friendlyError(
          value.errorDescription,
          fallback: AppStrings.t('Không thể phát video này trên thiết bị.', 'Unable to play this video on this device.'),
        );
      });
      return;
    }

    final duration = value.duration;
    final position = value.position;
    final isEnded =
        duration.inMilliseconds > 0 &&
        position.inMilliseconds >= duration.inMilliseconds - 80 &&
        !value.isPlaying;

    if (isEnded && !_wasEnded) {
      _wasEnded = true;
      _hideControlsTimer?.cancel();
      _setControlsVisible(true);
    } else if (!isEnded && _wasEnded) {
      _wasEnded = false;
    }

    if (mounted) setState(() {});
  }

  void _setControlsVisible(bool visible) {
    if (_localShowControls != visible) {
      setState(() => _localShowControls = visible);
    }
    widget.onControlsVisibilityChanged?.call(visible);
  }

  void _startHideControlsTimer() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || _isScrubbing) return;
      if (_controller?.value.isPlaying ?? false) _setControlsVisible(false);
    });
  }

  void _toggleControls() {
    widget.onTap?.call();
    final nextVisible = !_controlsVisible;
    _setControlsVisible(nextVisible);
    if (nextVisible && (_controller?.value.isPlaying ?? false)) {
      _startHideControlsTimer();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _togglePlayPause() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    HapticFeedback.selectionClick();
    final duration = c.value.duration;
    final position = c.value.position;
    final isEnded =
        duration.inMilliseconds > 0 &&
        position.inMilliseconds >= duration.inMilliseconds - 80;

    if (isEnded) {
      c.seekTo(Duration.zero);
      c.play();
      _wasEnded = false;
      _startHideControlsTimer();
      setState(() {});
      return;
    }

    if (c.value.isPlaying) {
      c.pause();
      _hideControlsTimer?.cancel();
      _setControlsVisible(true);
    } else {
      c.play();
      _startHideControlsTimer();
    }
    setState(() {});
  }

  void _toggleMute() {
    final c = _controller;
    if (c == null) return;
    HapticFeedback.selectionClick();
    final nextMuted = !_isMuted;
    c.setVolume(nextMuted ? 0.0 : 1.0);
    setState(() => _isMuted = nextMuted);
    if (c.value.isPlaying) _startHideControlsTimer();
  }

  Future<void> _cyclePlaybackSpeed() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    HapticFeedback.selectionClick();
    final idx = _speedOptions.indexOf(_playbackSpeed);
    final next = _speedOptions[(idx + 1) % _speedOptions.length];
    try {
      await c.setPlaybackSpeed(next);
    } catch (_) {}
    if (!mounted || c != _controller) return;
    setState(() => _playbackSpeed = next);
    if (c.value.isPlaying) _startHideControlsTimer();
  }

  String _formatSpeedLabel(double speed) {
    if (speed == 0.5) return '0.5×';
    if (speed == 1.5) return '1.5×';
    if (speed == 2.0) return '2×';
    return '1×';
  }

  Future<void> _skipBy(Duration delta) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    HapticFeedback.selectionClick();
    final total = c.value.duration;
    final current = c.value.position;
    final rawMs = current.inMilliseconds + delta.inMilliseconds;
    final clampedMs = total.inMilliseconds > 0
        ? rawMs.clamp(0, total.inMilliseconds)
        : math.max(0, rawMs);
    await c.seekTo(Duration(milliseconds: clampedMs));
    _wasEnded = false;
    _skipFeedbackTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _skipFeedbackLabel = delta.isNegative ? '-5s' : '+5s';
    });
    _skipFeedbackTimer = Timer(const Duration(milliseconds: 550), () {
      if (mounted) setState(() => _skipFeedbackLabel = null);
    });
    if (c.value.isPlaying) _startHideControlsTimer();
  }

  Future<void> _openInSystemGallery() async {
    try {
      await Gal.open();
    } catch (e) {
      if (mounted) {
        FulookFeedback.showError(
          context,
          e,
          fallback: AppStrings.t('Không thể mở trình phát khác trên thiết bị này.', 'Unable to open an external player on this device.'),
        );
      }
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    widget.pauseSignal?.removeListener(_handleExternalPause);
    _hideControlsTimer?.cancel();
    _skipFeedbackTimer?.cancel();
    final ctrl = _controller;
    _controller = null;
    ctrl?.removeListener(_onVideoTick);
    if (ctrl != null) {
      unawaited(
        ctrl.dispose().whenComplete(() async {
          if (!kIsWeb && Platform.isIOS) {
            try {
              await _audioCh.invokeMethod<void>('resetAudioSession');
            } catch (_) {}
          }
        }),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    if (_hasError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, color: c.danger, size: 38),
                const SizedBox(height: 10),
                Text(
                  AppStrings.t('Không thể phát video', 'Cannot play video'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (_errorMessage.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    _errorMessage,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: c.ink2, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed: _loadMedia,
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: Text(AppStrings.t('Thử lại', 'Retry')),
                      style: TextButton.styleFrom(
                        backgroundColor: c.bgControl,
                        foregroundColor: c.ink,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: _openInSystemGallery,
                      icon: const Icon(Icons.open_in_new_rounded, size: 17),
                      label: Text(AppStrings.t('Mở trình phát khác', 'Open External Player')),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: c.skyDeep,
                        foregroundColor: Colors.white,
                        elevation: 0,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    final controller = _controller;
    if (!_isInitialized || controller == null) {
      return Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.2,
          valueColor: AlwaysStoppedAnimation<Color>(c.skyDeep),
        ),
      );
    }

    final value = controller.value;
    final isPlaying = value.isPlaying;
    final duration = value.duration;
    final durationMs = duration.inMilliseconds.toDouble();
    final position = _isScrubbing
        ? Duration(milliseconds: _scrubMs.round())
        : value.position;
    final sliderValue = durationMs > 0
        ? position.inMilliseconds.toDouble().clamp(0.0, durationMs)
        : 0.0;
    final isEnded =
        duration.inMilliseconds > 0 &&
        value.position.inMilliseconds >= duration.inMilliseconds - 80 &&
        !isPlaying;

    final aspectRatio = (value.aspectRatio.isFinite && value.aspectRatio > 0)
        ? value.aspectRatio
        : 16 / 9;

    final padding = MediaQuery.paddingOf(context);
    final isLandscape =
        MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
    final showCenterButton = _controlsVisible || !isPlaying;

    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          onTap: _toggleControls,
          onDoubleTapDown: (details) => _videoDoubleTapDetails = details,
          onDoubleTap: () {
            final localX = _videoDoubleTapDetails?.localPosition.dx;
            if (localX == null || constraints.maxWidth <= 0) return;
            final isLeft = localX < constraints.maxWidth * 0.5;
            _skipBy(Duration(seconds: isLeft ? -5 : 5));
          },
          behavior: HitTestBehavior.opaque,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: AspectRatio(
                  aspectRatio: aspectRatio,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      VideoPlayer(controller),
                      _buildRecordedWatermarkOverlay(),
                    ],
                  ),
                ),
              ),
              if (_skipFeedbackLabel != null)
                IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.68),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        _skipFeedbackLabel!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ),
                ),
              AnimatedOpacity(
                opacity: showCenterButton ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 140),
                child: IgnorePointer(
                  ignoring: !showCenterButton,
                  child: Center(
                    child: GestureDetector(
                      onTap: _togglePlayPause,
                      child: Container(
                        width: isLandscape ? 52 : 60,
                        height: isLandscape ? 52 : 60,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.black.withValues(alpha: 0.68),
                        ),
                        child: Icon(
                          isEnded
                              ? Icons.replay_rounded
                              : (isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded),
                          color: Colors.white,
                          size: isLandscape ? 28 : 34,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              AnimatedPositioned(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
                bottom: _controlsVisible ? widget.bottomInset : -130,
                left: padding.left + 12,
                right: padding.right + 12,
                child: IgnorePointer(
                  ignoring: !_controlsVisible,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: isLandscape ? 5 : 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.68),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                GestureDetector(
                                  onTap: _togglePlayPause,
                                  behavior: HitTestBehavior.opaque,
                                  child: Padding(
                                    padding: const EdgeInsets.all(2),
                                    child: Icon(
                                      isEnded
                                          ? Icons.replay_rounded
                                          : (isPlaying
                                                ? Icons.pause_rounded
                                                : Icons.play_arrow_rounded),
                                      color: Colors.white,
                                      size: 21,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                GestureDetector(
                                  onTap: () =>
                                      _skipBy(const Duration(seconds: -5)),
                                  behavior: HitTestBehavior.opaque,
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 3,
                                      vertical: 2,
                                    ),
                                    child: Icon(
                                      Icons.replay_5_rounded,
                                      color: Colors.white70,
                                      size: 19,
                                    ),
                                  ),
                                ),
                                GestureDetector(
                                  onTap: () =>
                                      _skipBy(const Duration(seconds: 5)),
                                  behavior: HitTestBehavior.opaque,
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 3,
                                      vertical: 2,
                                    ),
                                    child: Icon(
                                      Icons.forward_5_rounded,
                                      color: Colors.white70,
                                      size: 19,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '${_formatVideoDuration(position)} / ${_formatVideoDuration(duration)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                GestureDetector(
                                  onTap: _cyclePlaybackSpeed,
                                  behavior: HitTestBehavior.opaque,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _playbackSpeed != 1.0
                                          ? c.skyDeep.withValues(alpha: 0.35)
                                          : Colors.white.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      _formatSpeedLabel(_playbackSpeed),
                                      style: TextStyle(
                                        color: _playbackSpeed != 1.0
                                            ? c.sky
                                            : Colors.white,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        fontFamily: 'monospace',
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Tooltip(
                                  message: AppStrings.t(
                                    'Chụp khung hình hiện tại',
                                    'Capture current frame',
                                  ),
                                  child: GestureDetector(
                                    key: const ValueKey('video_capture_frame_btn'),
                                    onTap: () async {
                                      final ctrl = _controller;
                                      if (_isCapturingFrame ||
                                          ctrl == null ||
                                          !ctrl.value.isInitialized) {
                                        return;
                                      }
                                      setState(() => _isCapturingFrame = true);
                                      try {
                                        HapticFeedback.mediumImpact();
                                        final posMs =
                                            ctrl.value.position.inMilliseconds;
                                        final bytes = await StorageService
                                            .instance
                                            .extractVideoFrame(
                                          widget.videoFile.path,
                                          posMs,
                                        );
                                        if (!mounted) return;
                                        if (bytes == null || bytes.isEmpty) {
                                          FulookFeedback.showError(
                                            this.context,
                                            AppStrings.t(
                                              'Không thể trích xuất khung hình video',
                                              'Failed to extract video frame',
                                            ),
                                          );
                                          return;
                                        }
                                      final baseMeta = _metadata;
                                      final frameTime =
                                          baseMeta?.timestamp ?? DateTime.now();
                                      Position? pos;
                                      if (baseMeta?.latitude != null &&
                                          baseMeta?.longitude != null) {
                                        final lat = baseMeta!.latitude!;
                                        final lng = baseMeta.longitude!;
                                        final needsGeoidOffset =
                                            defaultTargetPlatform !=
                                                TargetPlatform.iOS &&
                                            defaultTargetPlatform !=
                                                TargetPlatform.macOS;
                                        final rawWgsAlt = baseMeta.altitude !=
                                                null
                                            ? baseMeta.altitude! +
                                                  (needsGeoidOffset
                                                      ? LocationService
                                                            .estimateGeoidUndulation(
                                                          lat,
                                                          lng,
                                                        )
                                                      : 0.0)
                                            : 0.0;
                                        pos = Position(
                                          latitude: lat,
                                          longitude: lng,
                                          timestamp: frameTime,
                                          accuracy: baseMeta.accuracy ?? 0.0,
                                          altitude: rawWgsAlt,
                                          altitudeAccuracy:
                                              baseMeta.altitude != null
                                                  ? 5.0
                                                  : 0.0,
                                          heading: baseMeta.heading ?? -1.0,
                                          headingAccuracy: 0.0,
                                          speed: 0.0,
                                          speedAccuracy: 0.0,
                                        );
                                      }
                                      final curSettings =
                                          SettingsController.instance.settings;
                                      final bool alreadyBurned =
                                          baseMeta?.burnedIn ?? false;
                                      final Uint8List finalFrameBytes;
                                      if (alreadyBurned) {
                                        // Video already has watermark burned in; keep crisp original frame
                                        // without cropping to active camera aspect ratio or double-stamping.
                                        finalFrameBytes = bytes;
                                      } else {
                                        final stampSettings =
                                            curSettings.copyWith(
                                          showWatermark: true,
                                          aspectRatio:
                                              CameraAspectRatio.ratioFull,
                                          colorFilter: CameraFilterPreset.none,
                                          projectName: baseMeta?.projectName ??
                                              curSettings.projectName,
                                          inspectorName:
                                              baseMeta?.inspectorName ??
                                                  curSettings.inspectorName,
                                          customNote: baseMeta?.customNote ??
                                              curSettings.customNote,
                                          showProject:
                                              (baseMeta?.projectName ?? '')
                                                  .trim()
                                                  .isNotEmpty,
                                          showInspector:
                                              (baseMeta?.inspectorName ?? '')
                                                  .trim()
                                                  .isNotEmpty,
                                          showCustomNote:
                                              (baseMeta?.customNote ?? '')
                                                  .trim()
                                                  .isNotEmpty,
                                        );
                                        final shortHash =
                                            StorageService.shortSha256(
                                          StorageService.computeBytesSha256(
                                            bytes,
                                          ),
                                        );
                                        finalFrameBytes = await WatermarkService
                                            .instance
                                            .applyWatermarkToBytes(
                                          imageBytes: bytes,
                                          settings: stampSettings,
                                          position: pos,
                                          address: baseMeta?.address,
                                          compassHeading: baseMeta?.heading,
                                          timestamp: frameTime,
                                          shortHash: shortHash,
                                        );
                                      }
                                      final cleanPhotoMeta = MediaMetadata(
                                        timestamp: frameTime,
                                        latitude: baseMeta?.latitude,
                                        longitude: baseMeta?.longitude,
                                        altitude: baseMeta?.altitude,
                                        accuracy: baseMeta?.accuracy,
                                        heading: baseMeta?.heading,
                                        address: baseMeta?.address,
                                        coordinateFormat:
                                            baseMeta?.coordinateFormat ??
                                                curSettings
                                                    .coordinateFormat
                                                    .name,
                                        projectName: baseMeta?.projectName ?? '',
                                        inspectorName:
                                            baseMeta?.inspectorName ?? '',
                                        customNote: baseMeta?.customNote ?? '',
                                        burnedIn: true,
                                      );
                                      await StorageService.instance
                                          .savePhotoBytes(
                                        finalFrameBytes,
                                        metadata: cleanPhotoMeta,
                                      );
                                      if (mounted) {
                                        FulookFeedback.showSuccess(
                                          this.context,
                                          AppStrings.t(
                                            'Đã lưu khung hình kèm tem từ video',
                                            'Saved stamped frame from video',
                                          ),
                                        );
                                      }
                                    } catch (e) {
                                      if (mounted) {
                                        FulookFeedback.showError(
                                          this.context,
                                          e,
                                          fallback: AppStrings.t(
                                            'Không thể lưu khung hình từ video',
                                            'Unable to save extracted frame',
                                          ),
                                        );
                                      }
                                    } finally {
                                      if (mounted) {
                                        setState(() => _isCapturingFrame = false);
                                      } else {
                                        _isCapturingFrame = false;
                                      }
                                    }
                                  },
                                  behavior: HitTestBehavior.opaque,
                                  child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: _isCapturingFrame
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2.0,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.camera_alt_outlined,
                                            color: Colors.white,
                                            size: 20,
                                          ),
                                  ),
                                ),
                                ),
                                const SizedBox(width: 6),
                                GestureDetector(
                                  onTap: _toggleMute,
                                  behavior: HitTestBehavior.opaque,
                                  child: Padding(
                                    padding: const EdgeInsets.all(2),
                                    child: Icon(
                                      _isMuted
                                          ? Icons.volume_off_rounded
                                          : Icons.volume_up_rounded,
                                      color: _isMuted
                                          ? const Color(0xFF94A3B8)
                                          : Colors.white,
                                      size: 20,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3.0,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 6.0,
                                ),
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 12.0,
                                ),
                                activeTrackColor: c.skyDeep,
                                inactiveTrackColor: Colors.white24,
                                thumbColor: Colors.white,
                                overlayColor: c.sky.withValues(alpha: 0.28),
                              ),
                              child: Slider(
                                min: 0.0,
                                max: durationMs > 0 ? durationMs : 1.0,
                                value: sliderValue,
                                onChangeStart: durationMs > 0
                                    ? (val) {
                                        _hideControlsTimer?.cancel();
                                        setState(() {
                                          _isScrubbing = true;
                                          _scrubMs = val;
                                        });
                                      }
                                    : null,
                                onChanged: durationMs > 0
                                    ? (val) => setState(() => _scrubMs = val)
                                    : null,
                                onChangeEnd: durationMs > 0
                                    ? (val) async {
                                        try {
                                          await controller.seekTo(
                                            Duration(milliseconds: val.round()),
                                          );
                                        } finally {
                                          if (mounted &&
                                              controller == _controller) {
                                            setState(
                                              () => _isScrubbing = false,
                                            );
                                            if (controller.value.isPlaying) {
                                              _startHideControlsTimer();
                                            }
                                          }
                                        }
                                      }
                                    : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRecordedWatermarkOverlay() {
    if (!_metadataLoaded) return const SizedBox.shrink();

    final meta = _metadata;
    if (meta != null && meta.burnedIn) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final frameWidth = constraints.maxWidth;
        final frameHeight = constraints.maxHeight;
        final minDim = math.min(frameWidth, frameHeight);
        final scale = (minDim / FulookWatermarkFormatter.referenceShortEdge)
            .clamp(0.62, 1.05);
        final margin = (minDim * FulookWatermarkFormatter.marginFraction)
            .clamp(8.0, 20.0);
        final availWidth = math.max(1.0, frameWidth - margin * 2);
        final maxContentWidth =
            (minDim * FulookWatermarkFormatter.maxWidthFraction)
                .clamp(math.min(160.0, availWidth), availWidth)
                .toDouble();

        final position =
            meta?.watermarkPosition ?? WatermarkPosition.bottomLeft;
        final isRight =
            position == WatermarkPosition.topRight ||
            position == WatermarkPosition.bottomRight;
        final isTop =
            position == WatermarkPosition.topLeft ||
            position == WatermarkPosition.topRight;

        DateTime recordedDate;
        if (meta != null) {
          recordedDate = meta.timestamp;
        } else {
          recordedDate = _fallbackLastModified ?? DateTime.now();
        }

        final coordFmt = CoordinateFormat.values.firstWhere(
          (e) => e.name == meta?.coordinateFormat,
          orElse: () => CoordinateFormat.dec,
        );

        final hasLatLng = meta?.latitude != null && meta?.longitude != null;
        Position? recordedPos;
        if (hasLatLng) {
          final lat = meta!.latitude!;
          final lng = meta.longitude!;
          final needsGeoidOffset =
              defaultTargetPlatform != TargetPlatform.iOS &&
              defaultTargetPlatform != TargetPlatform.macOS;
          final rawWgsAlt = meta.altitude != null
              ? meta.altitude! +
                    (needsGeoidOffset
                        ? LocationService.estimateGeoidUndulation(lat, lng)
                        : 0.0)
              : 0.0;
          recordedPos = Position(
            latitude: lat,
            longitude: lng,
            timestamp: recordedDate,
            accuracy: meta.accuracy ?? 0.0,
            altitude: rawWgsAlt,
            altitudeAccuracy: meta.altitude != null ? 5.0 : 0.0,
            heading: -1.0,
            headingAccuracy: 0.0,
            speed: 0.0,
            speedAccuracy: 0.0,
          );
        }

        final recordedSettings = SettingsModel(
          showAppName: meta == null ? true : meta.showAppName,
          appName: meta?.appName ?? 'FULOOK',
          showDateTime: true,
          showCoordinates: hasLatLng,
          showAltitude: meta?.altitude != null,
          showAccuracy: meta?.accuracy != null && meta!.accuracy! > 0,
          showHeading: meta?.heading != null && meta!.heading! >= 0,
          showAddress:
              meta?.address != null && meta!.address!.trim().isNotEmpty,
          showCustomNote:
              meta != null &&
              meta.showCustomNote &&
              meta.customNote.trim().isNotEmpty,
          customNote: meta?.customNote ?? '',
          showProject: meta != null && meta.projectName.trim().isNotEmpty,
          projectName: meta?.projectName ?? '',
          showInspector: meta != null && meta.inspectorName.trim().isNotEmpty,
          inspectorName: meta?.inspectorName ?? '',
          showHash: meta?.sha256Hash != null && meta!.sha256Hash!.isNotEmpty,
          showSensorData: false,
          watermarkPosition: position,
          watermarkStyle: meta?.watermarkStyle ?? 0,
          coordinateFormat: coordFmt,
        );

        final shortHash =
            (meta?.sha256Hash != null && meta!.sha256Hash!.isNotEmpty)
            ? StorageService.shortSha256(meta.sha256Hash!)
            : null;

        return IgnorePointer(
          child: Stack(
            children: [
              Positioned(
                left: isRight ? null : margin,
                right: isRight ? margin : null,
                top: isTop ? margin : null,
                bottom: isTop ? null : margin,
                child: FulookWatermarkWidget(
                  settings: recordedSettings,
                  timestamp: recordedDate,
                  position: recordedPos,
                  address: meta?.address,
                  compassHeading: (meta?.heading != null && meta!.heading! >= 0)
                      ? meta.heading
                      : null,
                  shortHash: shortHash,
                  previewScale: scale,
                  rightAligned: isRight,
                  maxWidth: maxContentWidth,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
