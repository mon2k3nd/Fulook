import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import 'package:fulook/services/seasonal_icon_service.dart';
import 'package:fulook/theme/fulook_theme.dart';

/// Non-blocking app launch intro overlay that plays a theme-matched full-screen
/// MP4 intro on Android/iOS (`soft` / `white` / `dark`) and reveals [child]
/// smoothly once finished (or immediately on tap).
///
/// Falls back automatically to a crisp emblem & aperture-halo animation if
/// video playback is unavailable (e.g. unsupported platform, decoder failure,
/// or headless widget tests).
///
/// Keeps [child] mounted at the exact same slot in a [Stack] so `CameraScreen`
/// warms up in parallel underneath with zero startup lag or state reset.
class FulookIntroOverlay extends StatefulWidget {
  final Widget child;
  final FulookThemeMode? themeMode;
  final Duration duration;
  final VoidCallback? onFinished;
  final bool enableVideo;

  @visibleForTesting
  final VideoPlayerController Function(String assetPath)? videoControllerFactory;

  const FulookIntroOverlay({
    super.key,
    required this.child,
    this.themeMode,
    this.duration = const Duration(milliseconds: 950),
    this.onFinished,
    this.enableVideo = true,
    this.videoControllerFactory,
  });

  static int _activeOverlayCount = 0;

  /// True while any launch intro overlay is still covering the screen.
  static bool get isCurrentlyShowing => _activeOverlayCount > 0;

  /// Maps each [FulookThemeMode] to its dedicated bundled MP4 intro asset.
  static String assetPathForTheme(FulookThemeMode mode) => switch (mode) {
        FulookThemeMode.soft => 'assets/videos/intro_soft.mp4',
        FulookThemeMode.white => 'assets/videos/intro_white.mp4',
        FulookThemeMode.dark => 'assets/videos/intro_dark.mp4',
      };

  /// The bundled MP4 intro assets are 9:16 portrait (`1080×1920`). Playing a
  /// narrow portrait video inside a wide/near-square Fold inner screen or
  /// tablet produces vertical pillarbox seams ("kẻ dọc") or severe cropping.
  /// Only use the portrait MP4 on portrait phone / narrow cover screens;
  /// unfolded Fold inner screens, tablets, and landscape viewports render the
  /// seamless full-canvas emblem & aperture halo animation instead.
  static bool shouldUseVideoForViewport(Size viewportSize) {
    if (viewportSize.width <= 0 || viewportSize.height <= 0) return false;
    final aspect = viewportSize.width / viewportSize.height;
    return viewportSize.shortestSide < 560.0 && aspect <= 0.72;
  }

  /// Resolves the effective [FulookThemeMode] from [explicit] or [context.fulook].
  static FulookThemeMode resolveThemeMode(
    BuildContext context, [
    FulookThemeMode? explicit,
  ]) {
    if (explicit != null) return explicit;
    final c = context.fulook;
    if (c.isDark) return FulookThemeMode.dark;
    if (c.bgChrome.toARGB32() == FulookColors.white.bgChrome.toARGB32()) {
      return FulookThemeMode.white;
    }
    return FulookThemeMode.soft;
  }

  @override
  State<FulookIntroOverlay> createState() => _FulookIntroOverlayState();
}

class _FulookIntroOverlayState extends State<FulookIntroOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _fallbackCtrl;
  late final Animation<double> _logoOpacity;
  late final Animation<double> _logoEnterScale;
  late final Animation<double> _logoExitScale;
  late final Animation<double> _haloScale;
  late final Animation<double> _haloOpacityIn;
  late final Animation<double> _haloOpacityOut;
  late final Animation<double> _fallbackFadeOut;

  late final AnimationController _videoFadeCtrl;
  late final Animation<double> _videoFadeOut;

  VideoPlayerController? _videoCtrl;
  Timer? _initWatchdogTimer;
  Timer? _playbackSafetyTimer;
  bool _started = false;
  bool _usingVideo = false;
  bool _videoReady = false;
  bool _isFadingOut = false;
  bool _finished = false;
  bool _countedActive = false;

  @override
  void initState() {
    super.initState();
    _countedActive = true;
    FulookIntroOverlay._activeOverlayCount++;

    _fallbackCtrl = AnimationController(vsync: this, duration: widget.duration);
    _logoOpacity = CurvedAnimation(
      parent: _fallbackCtrl,
      curve: const Interval(0.0, 0.28, curve: Curves.easeOutCubic),
    );
    _logoEnterScale = Tween<double>(begin: 0.84, end: 1.0).animate(
      CurvedAnimation(
        parent: _fallbackCtrl,
        curve: const Interval(0.0, 0.36, curve: Curves.easeOutBack),
      ),
    );
    _logoExitScale = Tween<double>(begin: 1.0, end: 1.08).animate(
      CurvedAnimation(
        parent: _fallbackCtrl,
        curve: const Interval(0.68, 1.0, curve: Curves.easeInCubic),
      ),
    );
    _haloScale = Tween<double>(begin: 0.78, end: 1.52).animate(
      CurvedAnimation(
        parent: _fallbackCtrl,
        curve: const Interval(0.10, 0.74, curve: Curves.easeOutCubic),
      ),
    );
    _haloOpacityIn = CurvedAnimation(
      parent: _fallbackCtrl,
      curve: const Interval(0.10, 0.28, curve: Curves.easeOut),
    );
    _haloOpacityOut = CurvedAnimation(
      parent: _fallbackCtrl,
      curve: const Interval(0.30, 0.74, curve: Curves.easeOutCubic),
    );
    _fallbackFadeOut = CurvedAnimation(
      parent: _fallbackCtrl,
      curve: const Interval(0.68, 1.0, curve: Curves.easeInOutCubic),
    );
    _fallbackCtrl.addStatusListener(_handleFallbackStatus);

    _videoFadeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    _videoFadeOut = CurvedAnimation(
      parent: _videoFadeCtrl,
      curve: Curves.easeInOutCubic,
    );
    _videoFadeCtrl.addStatusListener(_handleVideoFadeStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;

    final viewportSize = MediaQuery.sizeOf(context);
    final viewportSupportsPortraitVideo =
        FulookIntroOverlay.shouldUseVideoForViewport(viewportSize);
    final canUseVideo = widget.enableVideo &&
        viewportSupportsPortraitVideo &&
        (widget.videoControllerFactory != null ||
            (!kIsWeb && (Platform.isAndroid || Platform.isIOS)));
    if (canUseVideo) {
      final mode = FulookIntroOverlay.resolveThemeMode(
        context,
        widget.themeMode,
      );
      final assetPath = FulookIntroOverlay.assetPathForTheme(mode);
      _usingVideo = true;
      unawaited(_initAndPlayVideo(assetPath));
    } else {
      _startFallbackAnimation();
    }
  }

  void _startFallbackAnimation() {
    if (_finished || !mounted) return;
    _disposeVideoController();
    _initWatchdogTimer?.cancel();
    _initWatchdogTimer = null;
    _playbackSafetyTimer?.cancel();
    _playbackSafetyTimer = null;
    if (_usingVideo) {
      setState(() {
        _usingVideo = false;
        _videoReady = false;
      });
    }
    if (!_fallbackCtrl.isAnimating && !_fallbackCtrl.isCompleted) {
      _fallbackCtrl.forward();
    }
  }

  Future<void> _initAndPlayVideo(String assetPath) async {
    _initWatchdogTimer?.cancel();
    _initWatchdogTimer = Timer(const Duration(milliseconds: 900), () {
      if (!mounted || _finished || _videoReady) return;
      _startFallbackAnimation();
    });

    VideoPlayerController? controller;
    try {
      controller = widget.videoControllerFactory != null
          ? widget.videoControllerFactory!(assetPath)
          : VideoPlayerController.asset(
              assetPath,
              videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
            );
      _videoCtrl = controller;
      await controller.initialize();
      _initWatchdogTimer?.cancel();
      _initWatchdogTimer = null;

      if (!mounted || _finished || !identical(_videoCtrl, controller)) {
        await _disposeSpecificVideoController(controller);
        return;
      }

      await controller.setLooping(false);
      await controller.setVolume(0.0);
      controller.addListener(_onVideoTick);

      if (!mounted || _finished || !identical(_videoCtrl, controller)) {
        await _disposeSpecificVideoController(controller);
        return;
      }

      final dur = controller.value.duration;
      final safetyWait = (dur > Duration.zero
              ? dur
              : const Duration(milliseconds: 3000)) +
          const Duration(milliseconds: 900);
      _playbackSafetyTimer?.cancel();
      _playbackSafetyTimer = Timer(safetyWait, () {
        if (!mounted || _finished) return;
        _startVideoFadeOut();
      });

      setState(() => _videoReady = true);
      await controller.play();
    } catch (_) {
      _initWatchdogTimer?.cancel();
      _initWatchdogTimer = null;
      if (controller != null && identical(_videoCtrl, controller)) {
        _videoCtrl = null;
        unawaited(_disposeSpecificVideoController(controller));
      }
      _startFallbackAnimation();
    }
  }

  void _onVideoTick() {
    if (_finished || _isFadingOut || !mounted) return;
    final controller = _videoCtrl;
    if (controller == null) return;
    final value = controller.value;
    if (value.hasError) {
      _startVideoFadeOut();
      return;
    }
    if (!value.isInitialized) return;
    final dur = value.duration;
    final nearEnd = dur > Duration.zero &&
        value.position >= dur - const Duration(milliseconds: 220);
    if (value.isCompleted || nearEnd) {
      _startVideoFadeOut();
    }
  }

  void _startVideoFadeOut() {
    if (_finished || _isFadingOut) return;
    _playbackSafetyTimer?.cancel();
    _playbackSafetyTimer = null;
    if (mounted) {
      setState(() => _isFadingOut = true);
    } else {
      _isFadingOut = true;
    }
    _videoFadeCtrl.forward();
  }

  void _handleFallbackStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _finish();
    }
  }

  void _handleVideoFadeStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _finish();
    }
  }

  void _skipNow() {
    if (_finished) return;
    HapticFeedback.selectionClick();
    _fallbackCtrl.stop();
    _videoFadeCtrl.stop();
    _finish();
  }

  void _finish() {
    if (_finished) return;
    _initWatchdogTimer?.cancel();
    _initWatchdogTimer = null;
    _playbackSafetyTimer?.cancel();
    _playbackSafetyTimer = null;
    _disposeVideoController();
    _decrementActiveCount();
    if (mounted) {
      setState(() => _finished = true);
    } else {
      _finished = true;
    }
    widget.onFinished?.call();
  }

  void _decrementActiveCount() {
    if (!_countedActive) return;
    _countedActive = false;
    if (FulookIntroOverlay._activeOverlayCount > 0) {
      FulookIntroOverlay._activeOverlayCount--;
    }
  }

  void _disposeVideoController() {
    final controller = _videoCtrl;
    _videoCtrl = null;
    if (controller != null) {
      unawaited(_disposeSpecificVideoController(controller));
    }
  }

  static const MethodChannel _audioCh = MethodChannel(
    'com.fulook.fulook/audio',
  );

  Future<void> _disposeSpecificVideoController(
    VideoPlayerController controller,
  ) async {
    try {
      controller.removeListener(_onVideoTick);
    } catch (_) {}
    try {
      await controller.dispose();
    } catch (_) {}
    // video_player_avfoundation sets AVAudioSession category to .playback
    // during intro playback, which overrides the iPhone hardware Silent Switch
    // and can leave camera shutter sounds audible. Restore .ambient once the
    // muted launch intro finishes.
    if (!kIsWeb && Platform.isIOS && widget.videoControllerFactory == null) {
      try {
        await _audioCh.invokeMethod<void>('resetAudioSession');
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _initWatchdogTimer?.cancel();
    _playbackSafetyTimer?.cancel();
    _disposeVideoController();
    _decrementActiveCount();
    _fallbackCtrl.removeStatusListener(_handleFallbackStatus);
    _fallbackCtrl.dispose();
    _videoFadeCtrl.removeStatusListener(_handleVideoFadeStatus);
    _videoFadeCtrl.dispose();
    super.dispose();
  }

  Widget _buildVideoOverlay(BuildContext context, FulookColors c) {
    return AnimatedBuilder(
      animation: _videoFadeCtrl,
      builder: (context, _) {
        final overlayOpacity = (1.0 - _videoFadeOut.value).clamp(0.0, 1.0);
        final controller = _videoCtrl;
        final isReady =
            _videoReady && controller != null && controller.value.isInitialized;
        final videoSize = isReady ? controller.value.size : Size.zero;
        final vw = videoSize.width > 0 ? videoSize.width : 1080.0;
        final vh = videoSize.height > 0 ? videoSize.height : 1920.0;
        final screenSize = MediaQuery.sizeOf(context);
        if (!FulookIntroOverlay.shouldUseVideoForViewport(screenSize)) {
          // If the user unfolded or rotated to landscape mid-intro, transition
          // cleanly to the seamless emblem animation so no vertical pillarbox
          // stripe ever flashes on screen.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _usingVideo && !_finished) {
              _startFallbackAnimation();
            }
          });
          return ColoredBox(color: c.bgChrome);
        }

        return IgnorePointer(
          ignoring: _isFadingOut,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _skipNow,
            child: Opacity(
              opacity: overlayOpacity,
              child: ColoredBox(
                color: c.bgChrome,
                child: AnimatedOpacity(
                  opacity: isReady ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOut,
                  child: isReady
                      ? ClipRect(
                          child: Transform.scale(
                            // 2% overscan removes H.264 macroblock edge seams
                            scale: 1.02,
                            child: SizedBox.expand(
                              child: FittedBox(
                                fit: BoxFit.cover,
                                clipBehavior: Clip.hardEdge,
                                child: SizedBox(
                                  width: vw,
                                  height: vh,
                                  child: VideoPlayer(
                                    controller,
                                    key: const ValueKey('fulook_intro_video'),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.expand(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildFallbackOverlay(BuildContext context, FulookColors c) {
    return AnimatedBuilder(
      animation: _fallbackCtrl,
      builder: (context, _) {
        final overlayOpacity = (1.0 - _fallbackFadeOut.value).clamp(0.0, 1.0);
        final logoOpacity = (_logoOpacity.value * overlayOpacity).clamp(
          0.0,
          1.0,
        );
        final logoScale = _logoEnterScale.value * _logoExitScale.value;
        final haloOpacity = (_haloOpacityIn.value *
                (1.0 - _haloOpacityOut.value) *
                0.34 *
                overlayOpacity)
            .clamp(0.0, 1.0);
        final shortest = MediaQuery.sizeOf(context).shortestSide;
        final emblemSize = (shortest * 0.22).clamp(68.0, 96.0);

        return IgnorePointer(
          ignoring: _fallbackCtrl.value >= 0.72,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _skipNow,
            child: Opacity(
              opacity: overlayOpacity,
              child: ColoredBox(
                color: c.bgChrome,
                child: Center(
                  child: RepaintBoundary(
                    child: SizedBox(
                      width: emblemSize * 1.6,
                      height: emblemSize * 1.6,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Transform.scale(
                            scale: _haloScale.value,
                            child: Opacity(
                              opacity: haloOpacity,
                              child: Container(
                                width: emblemSize * 1.38,
                                height: emblemSize * 1.38,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: c.skyDeep.withValues(alpha: 0.06),
                                  border: Border.all(
                                    color: c.skyDeep.withValues(alpha: 0.42),
                                    width: 1.5,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Transform.scale(
                            scale: logoScale,
                            child: Opacity(
                              opacity: logoOpacity,
                              child: Container(
                                width: emblemSize,
                                height: emblemSize,
                                padding: EdgeInsets.all(emblemSize * 0.14),
                                decoration: BoxDecoration(
                                  color: c.bgElevated,
                                  borderRadius: BorderRadius.circular(
                                    emblemSize * 0.28,
                                  ),
                                  border: Border.all(
                                    color: c.hairline,
                                    width: 1.0,
                                  ),
                                  boxShadow: c.isDark
                                      ? null
                                      : [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: 0.08,
                                            ),
                                            blurRadius: 20,
                                            offset: const Offset(0, 8),
                                          ),
                                        ],
                                ),
                                child: Image.asset(
                                  SeasonalIconService
                                      .instance.activeInAppAssetPath,
                                  key: const ValueKey('fulook_intro_logo'),
                                  cacheWidth: 256,
                                  fit: BoxFit.contain,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, _, _) => Icon(
                                    Icons.camera_alt_rounded,
                                    size: emblemSize * 0.46,
                                    color: c.skyDeep,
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
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fulook;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (!_finished)
          Positioned.fill(
            key: const ValueKey('fulook_intro_overlay'),
            child: _usingVideo
                ? _buildVideoOverlay(context, c)
                : _buildFallbackOverlay(context, c),
          ),
      ],
    );
  }
}
