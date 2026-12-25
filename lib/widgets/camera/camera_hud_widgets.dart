import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/models/settings_model.dart';
import 'package:fulook/theme/fulook_theme.dart';
// =============================================================================
// CustomClipper & CustomPainters
// =============================================================================

class ScanGuidePainter extends CustomPainter {
  const ScanGuidePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w < 40 || h < 40) return;

    const r = 10.0;
    final leg = math.min(26.0, math.min(w, h) * 0.14);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, w, h),
        const Radius.circular(r),
      ),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );

    final path = Path()
      ..moveTo(0, r + leg)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..lineTo(r + leg, 0)
      ..moveTo(w - r - leg, 0)
      ..lineTo(w - r, 0)
      ..quadraticBezierTo(w, 0, w, r)
      ..lineTo(w, r + leg)
      ..moveTo(w, h - r - leg)
      ..lineTo(w, h - r)
      ..quadraticBezierTo(w, h, w - r, h)
      ..lineTo(w - r - leg, h)
      ..moveTo(r + leg, h)
      ..lineTo(r, h)
      ..quadraticBezierTo(0, h, 0, h - r)
      ..lineTo(0, h - r - leg);

    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.36)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.6
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.0),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant ScanGuidePainter old) => false;
}

class SplitLeftClipper extends CustomClipper<Rect> {
  final double fraction;
  const SplitLeftClipper(this.fraction);

  @override
  Rect getClip(Size size) => Rect.fromLTWH(
        0,
        0,
        (size.width * fraction).clamp(0.0, size.width),
        size.height,
      );

  @override
  bool shouldReclip(covariant SplitLeftClipper old) =>
      old.fraction != fraction;
}

class ShadowedSliderTrackShape extends RoundedRectSliderTrackShape {
  const ShadowedSliderTrackShape();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final trackRect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    if (!trackRect.isEmpty) {
      final shadowRRect = RRect.fromRectAndRadius(
        trackRect.shift(const Offset(0, 1)),
        Radius.circular(trackRect.height / 2),
      );
      context.canvas.drawRRect(
        shadowRRect,
        Paint()
          ..color = const Color(0x88000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
      );
    }
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
  }
}

class FlashIconPainter extends CustomPainter {
  final FlashMode mode;
  final Color color;
  final Color badgeColor;
  const FlashIconPainter({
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
  bool shouldRepaint(covariant FlashIconPainter old) =>
      old.mode != mode || old.color != color || old.badgeColor != badgeColor;
}

class RuleOfThirdsGridPainter extends CustomPainter {
  const RuleOfThirdsGridPainter();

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
  bool shouldRepaint(covariant RuleOfThirdsGridPainter old) => false;
}

class CrosshairGridPainter extends CustomPainter {
  const CrosshairGridPainter();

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
  bool shouldRepaint(covariant CrosshairGridPainter old) => false;
}

class HorizonSpiritLevelPainter extends CustomPainter {
  final double rollRadians;
  final bool isLevel;
  final Color barColor;
  final Color referenceColor;
  const HorizonSpiritLevelPainter({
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
    canvas.rotate(rollRadians.isFinite ? rollRadians : 0.0);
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
  bool shouldRepaint(covariant HorizonSpiritLevelPainter old) =>
      old.rollRadians != rollRadians ||
      old.isLevel != isLevel ||
      old.barColor != barColor ||
      old.referenceColor != referenceColor;
}

class FocusReticlePainter extends CustomPainter {
  final Color color;
  const FocusReticlePainter(this.color);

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
        ..strokeWidth = 1.65
        ..strokeCap = StrokeCap.round,
    );

    canvas.drawCircle(
      Offset(cx, cy),
      1.6,
      Paint()..color = color.withValues(alpha: 0.95),
    );
  }

  @override
  bool shouldRepaint(covariant FocusReticlePainter old) =>
      old.color != color;
}

class ArcZoomWheelPainter extends CustomPainter {
  final ValueListenable<double> zoomListenable;
  final double minZoom;
  final double maxZoom;
  final double bandThickness;
  final List<double> anchorStops;
  final Color domeColor;
  final Color rimColor;
  final Color majorTickColor;
  final Color minorTickColor;
  final Color needleColor;

  final Paint _tickPaint = Paint()..strokeCap = StrokeCap.round;
  final Paint _needlePaint = Paint()
    ..color = const Color(0xFFF59E0B)
    ..strokeWidth = 2.0
    ..strokeCap = StrokeCap.round;

  ArcZoomWheelPainter({
    required this.zoomListenable,
    required this.minZoom,
    required this.maxZoom,
    required this.bandThickness,
    required this.anchorStops,
    required this.domeColor,
    required this.rimColor,
    required this.majorTickColor,
    required this.minorTickColor,
    required this.needleColor,
  }) : super(repaint: zoomListenable);

  @override
  void paint(Canvas canvas, Size size) {
    if (!minZoom.isFinite ||
        !maxZoom.isFinite ||
        minZoom <= 0.01 ||
        maxZoom <= minZoom + 0.01 ||
        size.width <= 20 ||
        size.height <= 20) {
      return;
    }

    final double rawZoom = zoomListenable.value;
    final double currentZoom = rawZoom.isFinite ? rawZoom : minZoom;
    final double cx = size.width / 2.0;
    final double halfW = size.width * 0.46;
    final double tickMidY = 9.0;
    final bool useShadow = majorTickColor.computeLuminance() > 0.5;

    final double denom = math.log(maxZoom / minZoom);
    if (!denom.isFinite || denom <= 0.001) return;
    final double octaves = math.max(1.0, denom / math.ln2);
    final double pxPerOctave = 112.0;
    final double totalTrackPx = octaves * pxPerOctave;
    final int totalTicks = math.max(16, (octaves * 12).round());
    final double currentU =
        (math.log(currentZoom.clamp(minZoom, maxZoom) / minZoom) / denom)
            .clamp(0.0, 1.0);

    // Clean, airy vertically-centered ticks with smooth edge alpha fade (zero saveLayer)
    for (int i = 0; i <= totalTicks; i++) {
      final double u = i / totalTicks;
      final double dx = (u - currentU) * totalTrackPx;
      if (dx.abs() > halfW) continue;
      if (dx.abs() < 3.5) continue;

      final double edgeFade = (1.0 - (dx.abs() / halfW).clamp(0.0, 1.0));
      final double alphaScale = math.pow(edgeFade, 0.72).toDouble();
      final bool isMajor = i % 4 == 0;
      final double halfLen = isMajor ? 5.0 : 2.6;
      final double x = cx + dx;

      _tickPaint
        ..color = (isMajor ? majorTickColor : minorTickColor)
            .withValues(alpha: (isMajor ? 0.80 : 0.36) * alphaScale)
        ..strokeWidth = isMajor ? 1.4 : 1.0;

      canvas.drawLine(
        Offset(x, tickMidY - halfLen),
        Offset(x, tickMidY + halfLen),
        _tickPaint,
      );
    }

    // Crisp anchor stop labels (0.5x, 1x, 2x, 5x)
    for (final stop in anchorStops) {
      if (stop < minZoom - 0.01 || stop > maxZoom + 0.01) continue;
      final double u =
          (math.log(stop.clamp(minZoom, maxZoom) / minZoom) / denom)
              .clamp(0.0, 1.0);
      final double dx = (u - currentU) * totalTrackPx;
      if (dx.abs() > halfW * 0.92) continue;

      final double edgeFade = (1.0 - (dx.abs() / halfW).clamp(0.0, 1.0));
      final double alphaScale = math.pow(edgeFade, 0.72).toDouble();
      final double x = cx + dx;

      final bool isWhole = (stop - stop.roundToDouble()).abs() < 0.05;
      final String text =
          isWhole ? '${stop.round()}×' : '${stop.toStringAsFixed(1)}×';
      final bool isAligned = (stop - currentZoom).abs() < 0.08;
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: (isAligned ? const Color(0xFFF59E0B) : majorTickColor)
                .withValues(alpha: (isAligned ? 1.0 : 0.72) * alphaScale),
            fontSize: 9.5,
            fontWeight: isAligned ? FontWeight.w800 : FontWeight.w600,
            shadows: useShadow
                ? [
                    Shadow(
                      color: const Color(0x99000000)
                          .withValues(alpha: 0.55 * alphaScale),
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      tp.paint(canvas, Offset(x - tp.width / 2.0, tickMidY + 8.0));
      tp.dispose();
    }

    // Sleek amber center needle (iPhone Pro style)
    canvas.drawLine(
      Offset(cx, tickMidY - 7.5),
      Offset(cx, tickMidY + 7.5),
      _needlePaint,
    );
  }

  @override
  bool shouldRepaint(covariant ArcZoomWheelPainter old) =>
      old.zoomListenable != zoomListenable ||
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

class QuickSurveyNoteSheet extends StatefulWidget {
  final VoidCallback onSaved;

  const QuickSurveyNoteSheet({super.key, required this.onSaved});

  @override
  State<QuickSurveyNoteSheet> createState() => QuickSurveyNoteSheetState();
}

class QuickSurveyNoteSheetState extends State<QuickSurveyNoteSheet> {
  static const String _notePresetsPrefKey = 'fulook_quick_note_presets_v1';
  static List<String> get _defaultNotePresets => [
    AppStrings.t('Hiện trạng ban đầu', 'Initial site condition'),
    AppStrings.t('Nghiệm thu hạng mục', 'Item acceptance'),
    AppStrings.t('Kiểm tra thiết bị', 'Equipment inspection'),
    AppStrings.t('Hoàn công', 'As-built completion'),
    AppStrings.t('Khảo sát tuyến', 'Route survey'),
  ];

  late final TextEditingController _projectCtrl;
  late final TextEditingController _noteCtrl;
  final FocusNode _noteFocusNode = FocusNode();
  late bool _showProject;
  late bool _showCustomNote;
  late List<String> _presets;

  @override
  void initState() {
    super.initState();
    _presets = List<String>.from(_defaultNotePresets);
    final s = SettingsController.instance.settings;
    _projectCtrl = TextEditingController(text: s.projectName);
    _noteCtrl = TextEditingController(text: s.customNote);
    _showProject = s.showProject;
    _showCustomNote = s.showCustomNote;
    unawaited(_loadPresets());
  }

  Future<void> _loadPresets() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_notePresetsPrefKey);
      if (saved != null && saved.isNotEmpty && mounted) {
        setState(() => _presets = saved);
      }
    } catch (_) {}
  }

  Future<void> _saveCurrentNoteAsPreset() async {
    final text = _noteCtrl.text.trim();
    if (text.isEmpty || _presets.contains(text)) return;
    HapticFeedback.selectionClick();
    final next = [text, ..._presets].take(8).toList();
    setState(() => _presets = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_notePresetsPrefKey, next);
    } catch (_) {}
  }

  Future<void> _applyPresetNote(String preset) async {
    _noteCtrl.text = preset;
    _showCustomNote = true;
    await _saveAndClose();
  }

  @override
  void dispose() {
    _projectCtrl.dispose();
    _noteCtrl.dispose();
    _noteFocusNode.dispose();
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
    final size = MediaQuery.sizeOf(context);
    final topPadding = MediaQuery.paddingOf(context).top;
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    final maxH = viewInsets > 0
        ? math.max(220.0, size.height - topPadding - 16.0)
        : size.height * 0.85;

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

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusScope.of(context).unfocus(),
      child: Container(
        constraints: BoxConstraints(maxHeight: maxH),
        decoration: BoxDecoration(
          color: c.bgChrome,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border(top: BorderSide(color: c.hairline, width: 1)),
        ),
        child: SafeArea(
          top: false,
          bottom: viewInsets == 0,
          child: Padding(
            padding: EdgeInsets.only(bottom: viewInsets),
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        AppStrings.t('Ghi chú & Dự án', 'Notes & Project'),
                        style: TextStyle(
                          color: c.ink,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      tooltip: AppStrings.t('Đóng', 'Close'),
                      icon: Icon(Icons.close_rounded, color: c.ink2),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        AppStrings.t('Dự án', 'Project'),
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
                  textInputAction: TextInputAction.next,
                  onSubmitted: (_) => _noteFocusNode.requestFocus(),
                  onTapOutside: (_) => FocusScope.of(context).unfocus(),
                  style: TextStyle(color: c.ink, fontSize: 13.5),
                  decoration: fieldDecoration(AppStrings.t('VD: DA-01 Khảo sát tuyến', 'e.g. PRJ-01 Route Survey')),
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
                        AppStrings.t('Ghi chú thực địa', 'Field note'),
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
                  focusNode: _noteFocusNode,
                  maxLines: 2,
                  minLines: 1,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => FocusScope.of(context).unfocus(),
                  onTapOutside: (_) => FocusScope.of(context).unfocus(),
                  style: TextStyle(color: c.ink, fontSize: 13.5),
                  decoration: fieldDecoration(AppStrings.t('VD: Móng trụ T4 - Kiểm tra thép', 'e.g. Pier T4 - Rebar check')),
                  onChanged: (v) {
                    if (v.trim().isNotEmpty && !_showCustomNote) {
                      setState(() => _showCustomNote = true);
                    }
                    setState(() {});
                  },
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in _presets)
                      ActionChip(
                        label: Text(
                          preset,
                          style: TextStyle(color: c.ink, fontSize: 12),
                        ),
                        backgroundColor: c.bgControl,
                        side: BorderSide(color: c.hairline, width: 0.8),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => unawaited(_applyPresetNote(preset)),
                      ),
                    if (_noteCtrl.text.trim().isNotEmpty &&
                        !_presets.contains(_noteCtrl.text.trim()))
                      ActionChip(
                        avatar: Icon(
                          Icons.add_rounded,
                          size: 16,
                          color: c.skyText,
                        ),
                        label: Text(
                          AppStrings.t('Lưu mẫu', 'Save preset'),
                          style: TextStyle(
                            color: c.skyText,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        backgroundColor: c.skyTint,
                        side: BorderSide(
                          color: c.skyText.withValues(alpha: 0.3),
                        ),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => unawaited(_saveCurrentNoteAsPreset()),
                      ),
                  ],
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
                      child: Text(AppStrings.t('Xóa nhanh', 'Clear')),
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
                      child: Text(
                        AppStrings.t('Lưu', 'Save'),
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
      ),
    );
  }
}

class LiveCompassHud extends StatefulWidget {
  final ValueListenable<double?> headingListenable;
  final double? fallbackHeading;
  final bool alignLeft;
  final double maxExpandedHeight;
  final bool showBackground;
  final VoidCallback? onToggleBackground;

  const LiveCompassHud({super.key,
    required this.headingListenable,
    this.fallbackHeading,
    this.alignLeft = false,
    this.maxExpandedHeight = 154.0,
    this.showBackground = false,
    this.onToggleBackground,
  });

  @override
  State<LiveCompassHud> createState() => LiveCompassHudState();
}

class LiveCompassHudState extends State<LiveCompassHud>
    with SingleTickerProviderStateMixin {
  static const SpringDescription _compassSpring = SpringDescription(
    mass: 1.0,
    stiffness: 185.0,
    damping: 24.0,
  );
  static const List<String> _dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  static Map<String, String> get _dirVi => {
    'N': AppStrings.t('Bắc', 'North'),
    'NE': AppStrings.t('Đông Bắc', 'Northeast'),
    'E': AppStrings.t('Đông', 'East'),
    'SE': AppStrings.t('Đông Nam', 'Southeast'),
    'S': AppStrings.t('Nam', 'South'),
    'SW': AppStrings.t('Tây Nam', 'Southwest'),
    'W': AppStrings.t('Tây', 'West'),
    'NW': AppStrings.t('Tây Bắc', 'Northwest'),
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
  void didUpdateWidget(covariant LiveCompassHud oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.headingListenable != widget.headingListenable) {
      oldWidget.headingListenable.removeListener(_onHeadingChanged);
      widget.headingListenable.addListener(_onHeadingChanged);
    }
    _onHeadingChanged(fromDidUpdateWidget: true);
  }

  void _onHeadingChanged({bool fromDidUpdateWidget = false}) {
    final nextHeading = _validWidgetHeading;
    if (nextHeading != null) {
      _manualPreviewDeg = null;
      _animateToHeading(nextHeading);
      if (!_hadSensor) {
        _hadSensor = true;
        if (!fromDidUpdateWidget && mounted) setState(() {});
      }
    } else if (_hadSensor) {
      _hadSensor = false;
      if (!fromDidUpdateWidget && mounted) setState(() {});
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
              label: hasValue ? AppStrings.t('La bàn $displayDeg độ $dir', 'Compass $displayDeg degrees $dir') : AppStrings.t('La bàn chờ cảm biến', 'Compass awaiting sensor'),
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
                ? AppStrings.t('La bàn mở rộng $displayDeg độ ${_dirVi[dir] ?? dir}', 'Expanded compass $displayDeg degrees ${_dirVi[dir] ?? dir}')
                : AppStrings.t('La bàn mở rộng chờ cảm biến', 'Expanded compass awaiting sensor'),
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
                                ? AppStrings.t('Tắt nền la bàn', 'Hide compass background')
                                : AppStrings.t('Bật nền la bàn', 'Show compass background'),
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

class CompassDialPainter extends CustomPainter {
  final double unwrappedHeadingDeg;
  final bool hasHeading;
  final bool compact;
  final bool showWellBg;

  const CompassDialPainter({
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
  bool shouldRepaint(covariant CompassDialPainter old) =>
      old.unwrappedHeadingDeg != unwrappedHeadingDeg ||
      old.hasHeading != hasHeading ||
      old.compact != compact ||
      old.showWellBg != showWellBg;
}

class FilterTriadIconPainter extends CustomPainter {
  final Color color;
  final bool active;

  const FilterTriadIconPainter({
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
  bool shouldRepaint(covariant FilterTriadIconPainter old) =>
      old.color != color || old.active != active;
}

class FilterSampleThumbPainter extends CustomPainter {
  const FilterSampleThumbPainter();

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
  bool shouldRepaint(covariant FilterSampleThumbPainter old) => false;
}

class DrawerSegItem {
  final String label;
  final bool active;
  final bool enabled;
  final VoidCallback onTap;

  const DrawerSegItem({
    required this.label,
    required this.active,
    this.enabled = true,
    required this.onTap,
  });
}

/// Snappy tactile press-scale feedback (0.92 -> 1.0, 85ms down / 160ms up)
/// that observes pointer events transparently without interfering with child gestures.
class TactilePressScale extends StatefulWidget {
  final Widget child;
  final bool enabled;

  const TactilePressScale({super.key,
    required this.child,
    this.enabled = true,
  });

  @override
  State<TactilePressScale> createState() => TactilePressScaleState();
}

class TactilePressScaleState extends State<TactilePressScale> {
  bool _pressed = false;

  void _setPressed(bool next) {
    if (_pressed == next) return;
    setState(() => _pressed = next);
  }

  @override
  void didUpdateWidget(covariant TactilePressScale oldWidget) {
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
