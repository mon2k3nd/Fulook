import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/theme/fulook_theme.dart';

class CoachMarkStep {
  final GlobalKey targetKey;
  final String title;
  final String description;

  const CoachMarkStep({
    required this.targetKey,
    required this.title,
    required this.description,
  });
}

class FulookCoachMarksOverlay extends StatefulWidget {
  final List<CoachMarkStep> steps;
  final VoidCallback onFinish;

  const FulookCoachMarksOverlay({
    super.key,
    required this.steps,
    required this.onFinish,
  });

  static String _prefKey(String screenId) => 'fulook_coach_seen_$screenId';

  static Future<bool> shouldShowForScreen(String screenId) async {
    if (!SettingsController.instance.isLoaded) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      return !(prefs.getBool(_prefKey(screenId)) ?? false);
    } catch (_) {
      return false;
    }
  }

  static Future<void> markScreenSeen(String screenId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey(screenId), true);
    } catch (_) {}
  }

  @override
  State<FulookCoachMarksOverlay> createState() =>
      _FulookCoachMarksOverlayState();
}

class _FulookCoachMarksOverlayState extends State<FulookCoachMarksOverlay>
    with WidgetsBindingObserver {
  static final Set<_FulookCoachMarksOverlayState> _activeOverlays =
      <_FulookCoachMarksOverlayState>{};
  static bool _globalFrameCallbackRegistered = false;

  static void _dispatchPersistentFrame(Duration timestamp) {
    if (_activeOverlays.isEmpty) return;
    for (final overlay in _activeOverlays.toList(growable: false)) {
      overlay._onPersistentFrame(timestamp);
    }
  }

  int _index = 0;
  List<CoachMarkStep> _activeSteps = const <CoachMarkStep>[];
  Rect? _targetRect;
  bool _measured = false;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _activeOverlays.add(this);
    if (!_globalFrameCallbackRegistered) {
      _globalFrameCallbackRegistered = true;
      WidgetsBinding.instance.addPersistentFrameCallback(
        _dispatchPersistentFrame,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _resolveSteps());
  }

  @override
  void dispose() {
    _activeOverlays.remove(this);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _remeasureCurrent());
  }

  @override
  Future<bool> didPopRoute() async {
    if (mounted && !_finished) {
      _finish();
      return true;
    }
    return false;
  }

  bool _rectChanged(Rect rect) {
    final prev = _targetRect;
    return prev == null ||
        (rect.left - prev.left).abs() > 0.5 ||
        (rect.top - prev.top).abs() > 0.5 ||
        (rect.width - prev.width).abs() > 0.5 ||
        (rect.height - prev.height).abs() > 0.5;
  }

  void _onPersistentFrame(Duration _) {
    if (!mounted || _finished || !_measured || _activeSteps.isEmpty) return;
    final rect = _measureKey(_activeSteps[_index].targetKey);
    if (rect == null || !_rectChanged(rect)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _remeasureCurrent());
  }

  void _remeasureCurrent() {
    if (!mounted || _finished || !_measured || _activeSteps.isEmpty) return;
    final rect = _measureKey(_activeSteps[_index].targetKey);
    if (rect == null || !_rectChanged(rect)) return;
    setState(() => _targetRect = rect);
  }

  @override
  void didUpdateWidget(covariant FulookCoachMarksOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.steps != widget.steps) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _resolveSteps());
    }
  }

  Rect? _measureKey(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return null;
    final renderObj = ctx.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.attached || !renderObj.hasSize) {
      return null;
    }
    final size = renderObj.size;
    if (size.width <= 0 || size.height <= 0) return null;
    final overlayObj = context.findRenderObject();
    final offset = (overlayObj is RenderBox && overlayObj.attached)
        ? renderObj.localToGlobal(Offset.zero, ancestor: overlayObj)
        : renderObj.localToGlobal(Offset.zero);
    return offset & size;
  }

  void _resolveSteps() {
    if (!mounted || _finished) return;
    final valid = <CoachMarkStep>[];
    for (final step in widget.steps) {
      if (_measureKey(step.targetKey) != null) {
        valid.add(step);
      }
    }
    if (valid.isEmpty) {
      _finish();
      return;
    }
    final clampedIdx = _index.clamp(0, valid.length - 1);
    final rect = _measureKey(valid[clampedIdx].targetKey);
    setState(() {
      _activeSteps = valid;
      _index = clampedIdx;
      _targetRect = rect;
      _measured = true;
    });
    unawaited(_focusStep(clampedIdx));
  }

  Future<void> _focusStep(int idx) async {
    if (!mounted || _finished || idx < 0 || idx >= _activeSteps.length) return;
    final key = _activeSteps[idx].targetKey;
    final ctx = key.currentContext;
    if (ctx != null) {
      try {
        await Scrollable.ensureVisible(
          ctx,
          alignment: 0.35,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      } catch (_) {}
    }
    if (!mounted || _finished || _index != idx) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _finished || _index != idx) return;
      _remeasureCurrent();
    });
  }

  void _next() {
    if (_finished) return;
    HapticFeedback.selectionClick();
    if (_index < _activeSteps.length - 1) {
      final nextIdx = _index + 1;
      final rect = _measureKey(_activeSteps[nextIdx].targetKey);
      setState(() {
        _index = nextIdx;
        if (rect != null) _targetRect = rect;
      });
      unawaited(_focusStep(nextIdx));
    } else {
      _finish();
    }
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    widget.onFinish();
  }

  @override
  Widget build(BuildContext context) {
    if (!_measured || _activeSteps.isEmpty || _targetRect == null) {
      return const SizedBox.shrink();
    }

    final c = context.fulook;
    final mq = MediaQuery.of(context);
    final pad = mq.padding;
    final step = _activeSteps[_index];
    final isLast = _index == _activeSteps.length - 1;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(
          constraints.hasBoundedWidth && constraints.maxWidth > 0
              ? constraints.maxWidth
              : mq.size.width,
          constraints.hasBoundedHeight && constraints.maxHeight > 0
              ? constraints.maxHeight
              : mq.size.height,
        );

        final spotlight = _targetRect!.inflate(6.0);
        final safeTop = pad.top + 10.0;
        final safeBottom = size.height - pad.bottom - 10.0;
        final spaceAbove = spotlight.top - safeTop;
        final spaceBelow = safeBottom - spotlight.bottom;
        final placeBelow = spaceBelow >= 156.0 || spaceBelow >= spaceAbove;

        final cardMaxW = math.min(340.0, math.max(180.0, size.width - 24.0));
        final targetCenterX = spotlight.center.dx;
        final double cardLeft = (targetCenterX - cardMaxW / 2)
            .clamp(12.0, math.max(12.0, size.width - cardMaxW - 12.0))
            .toDouble();

        final double? cardTop = placeBelow
            ? (spotlight.bottom + 12.0)
                .clamp(safeTop, math.max(safeTop, safeBottom - 156.0))
            : null;
        final double? cardBottom = placeBelow
            ? null
            : (size.height - spotlight.top + 12.0).clamp(
                pad.bottom + 10.0,
                math.max(pad.bottom + 10.0, size.height - safeTop - 156.0),
              );

        return MediaQuery.withNoTextScaling(
      child: Material(
        key: const ValueKey('fulook_coach_marks_overlay'),
        color: Colors.transparent,
        child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _next,
                  child: CustomPaint(
                    painter: _SpotlightScrimPainter(
                      spotlight: spotlight,
                      borderColor: c.sky,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: cardLeft,
                top: cardTop,
                bottom: cardBottom,
                width: cardMaxW,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.max(
                      148.0,
                      (placeBelow ? spaceBelow : spaceAbove) - 14.0,
                    ),
                  ),
                  child: Container(
                    key: const ValueKey('coach_mark_card'),
                    padding: const EdgeInsets.fromLTRB(16, 12, 14, 14),
                    decoration: BoxDecoration(
                      color: c.bgElevated,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: c.hairline, width: 1.0),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.28),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: c.bgControl,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: c.hairline),
                              ),
                              child: Text(
                                '${_index + 1}/${_activeSteps.length}',
                                style: TextStyle(
                                  color: c.ink2,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const Spacer(),
                            TextButton(
                              key: const ValueKey('coach_skip_btn'),
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                _finish();
                              },
                              style: TextButton.styleFrom(
                                foregroundColor: c.ink2,
                                minimumSize: const Size(44, 32),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                tapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                AppStrings.t('Bỏ qua', 'Skip'),
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Flexible(
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  step.title,
                                  style: TextStyle(
                                    color: c.ink,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    height: 1.25,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  step.description,
                                  style: TextStyle(
                                    color: c.ink2,
                                    fontSize: 13,
                                    height: 1.38,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            if (_index > 0) ...[
                              SizedBox(
                                height: 38,
                                child: OutlinedButton(
                                  key: const ValueKey('coach_prev_btn'),
                                  onPressed: () {
                                    if (_finished || _index <= 0) return;
                                    HapticFeedback.selectionClick();
                                    final prevIdx = _index - 1;
                                    final rect =
                                        _measureKey(_activeSteps[prevIdx].targetKey);
                                    setState(() {
                                      _index = prevIdx;
                                      if (rect != null) _targetRect = rect;
                                    });
                                    unawaited(_focusStep(prevIdx));
                                  },
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: c.ink2,
                                    side: BorderSide(color: c.hairline),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: Text(
                                    AppStrings.t('Trước', 'Back'),
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            Expanded(
                              child: SizedBox(
                                height: 38,
                                child: FilledButton(
                                  key: const ValueKey('coach_next_btn'),
                                  onPressed: _next,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: c.skyDeep,
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: Text(
                                    isLast
                                        ? AppStrings.t('Xong', 'Done')
                                        : AppStrings.t('Tiếp', 'Next'),
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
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
            ],
          ),
        ),
        );
      },
    );
  }
}

class _SpotlightScrimPainter extends CustomPainter {
  final Rect spotlight;
  final Color borderColor;

  const _SpotlightScrimPainter({
    required this.spotlight,
    required this.borderColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final full = Path()..addRect(Offset.zero & size);
    final holeRRect = RRect.fromRectAndRadius(
      spotlight,
      const Radius.circular(16),
    );
    final hole = Path()..addRRect(holeRRect);
    final scrimPath = Path.combine(PathOperation.difference, full, hole);

    canvas.drawPath(
      scrimPath,
      Paint()..color = const Color(0xB8000000),
    );

    canvas.drawRRect(
      holeRRect,
      Paint()
        ..color = borderColor.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _SpotlightScrimPainter oldDelegate) {
    return oldDelegate.spotlight != spotlight ||
        oldDelegate.borderColor != borderColor;
  }
}
