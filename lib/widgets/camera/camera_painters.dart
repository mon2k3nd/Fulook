import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fulook/services/scan_service.dart';

/// Paints static document-framing corner brackets and the smoothly interpolated
/// live detected document polygon for `CameraMode.scan`.
class ScanGuidePainter extends CustomPainter {
  final EdgeInsets bracketInset;
  final ScanQuad? detectedQuad;
  final double detectAlpha;

  const ScanGuidePainter({
    this.bracketInset = EdgeInsets.zero,
    this.detectedQuad,
    this.detectAlpha = 0.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 40 || size.height < 40) return;

    final bracketOpacity = (1.0 - 0.72 * detectAlpha).clamp(0.25, 1.0);
    final rect = Rect.fromLTWH(
      bracketInset.left,
      bracketInset.top,
      math.max(1.0, size.width - bracketInset.horizontal),
      math.max(1.0, size.height - bracketInset.vertical),
    );
    if (rect.width >= 40 && rect.height >= 40) {
      final w = rect.width;
      final h = rect.height;
      const r = 10.0;
      final leg = math.min(26.0, math.min(w, h) * 0.14);

      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(r)),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.14 * bracketOpacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );

      final l = rect.left;
      final t = rect.top;
      final ri = rect.right;
      final b = rect.bottom;
      final path = Path()
        ..moveTo(l, t + r + leg)
        ..lineTo(l, t + r)
        ..quadraticBezierTo(l, t, l + r, t)
        ..lineTo(l + r + leg, t)
        ..moveTo(ri - r - leg, t)
        ..lineTo(ri - r, t)
        ..quadraticBezierTo(ri, t, ri, t + r)
        ..lineTo(ri, t + r + leg)
        ..moveTo(ri, b - r - leg)
        ..lineTo(ri, b - r)
        ..quadraticBezierTo(ri, b, ri - r, b)
        ..lineTo(ri - r - leg, b)
        ..moveTo(l + r + leg, b)
        ..lineTo(l + r, b)
        ..quadraticBezierTo(l, b, l, b - r)
        ..lineTo(l, b - r - leg);

      canvas.drawPath(
        path,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.34 * bracketOpacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.6
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.0),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.90 * bracketOpacity)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round,
      );
    }

    final quad = detectedQuad;
    if (quad != null && quad.autoDetected && detectAlpha > 0.01) {
      final pts = <Offset>[
        Offset(quad.topLeft.dx * size.width, quad.topLeft.dy * size.height),
        Offset(quad.topRight.dx * size.width, quad.topRight.dy * size.height),
        Offset(
            quad.bottomRight.dx * size.width, quad.bottomRight.dy * size.height),
        Offset(
            quad.bottomLeft.dx * size.width, quad.bottomLeft.dy * size.height),
      ];
      final poly = Path()..addPolygon(pts, true);

      canvas.drawPath(
        poly,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.12 * detectAlpha)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        poly,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.38 * detectAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.2
          ..strokeJoin = StrokeJoin.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2),
      );
      canvas.drawPath(
        poly,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.96 * detectAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeJoin = StrokeJoin.round,
      );

      final dotGlow = Paint()
        ..color = Colors.black.withValues(alpha: 0.35 * detectAlpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.0);
      final dotFill = Paint()
        ..color = Colors.white.withValues(alpha: 0.98 * detectAlpha);
      for (final pt in pts) {
        canvas.drawCircle(pt, 5.2, dotGlow);
        canvas.drawCircle(pt, 4.0, dotFill);
      }
    }
  }

  @override
  bool shouldRepaint(covariant ScanGuidePainter old) =>
      old.bracketInset != bracketInset ||
      old.detectedQuad != detectedQuad ||
      old.detectAlpha != detectAlpha;
}

/// Clips the left [fraction] of the viewfinder for split before/after compare mode.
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
  bool shouldReclip(covariant SplitLeftClipper old) => old.fraction != fraction;
}

/// Slider track shape with a subtle soft drop shadow so frameless sliders remain
/// legible over bright camera viewfinders.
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

/// Crisp vector flash bolt icon reflecting `off`, `auto`, `always`, and `torch`.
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

/// Paints a minimal 3x3 rule-of-thirds composition grid over the viewfinder.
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

/// Paints diagonal framing lines and a center survey reticle crosshair.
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

/// Paints the tilted horizon bar and level glow indicator in the viewfinder.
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
  bool shouldRepaint(covariant HorizonSpiritLevelPainter old) =>
      old.rollRadians != rollRadians ||
      old.isLevel != isLevel ||
      old.barColor != barColor ||
      old.referenceColor != referenceColor;
}

/// Paints the rangefinder corner-bracket tap-to-focus & AE/AF lock reticle.
class FocusReticlePainter extends CustomPainter {
  final Color color;
  final bool isLocked;

  const FocusReticlePainter(this.color, {this.isLocked = false});

  @override
  void paint(Canvas canvas, Size size) {
    const leg = 12.0;
    const r = 6.0;
    const pad = 2.5;
    final w = size.width;
    final h = size.height;

    final path = Path()
      ..moveTo(pad, pad + r + leg)
      ..lineTo(pad, pad + r)
      ..quadraticBezierTo(pad, pad, pad + r, pad)
      ..lineTo(pad + r + leg, pad)
      ..moveTo(w - pad - r - leg, pad)
      ..lineTo(w - pad - r, pad)
      ..quadraticBezierTo(w - pad, pad, w - pad, pad + r)
      ..lineTo(w - pad, pad + r + leg)
      ..moveTo(w - pad, h - pad - r - leg)
      ..lineTo(w - pad, h - pad - r)
      ..quadraticBezierTo(w - pad, h - pad, w - pad - r, h - pad)
      ..lineTo(w - pad - r - leg, h - pad)
      ..moveTo(pad + r + leg, h - pad)
      ..lineTo(pad + r, h - pad)
      ..quadraticBezierTo(pad, h - pad, pad, h - pad - r)
      ..lineTo(pad, h - pad - r - leg);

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
  bool shouldRepaint(covariant FocusReticlePainter old) =>
      old.color != color || old.isLocked != isLocked;
}

/// Paints the iPhone-style curved logarithmic zoom dial arc, ticks, stops, and needle.
class ArcZoomWheelPainter extends CustomPainter {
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

  const ArcZoomWheelPainter({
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

    final double topPad = math.min(8.0, size.height * 0.22);
    final double halfChord = size.width * 0.47;
    final double rise = math.min(bandThickness * 0.42, size.height * 0.30);
    final double radius =
        (halfChord * halfChord + rise * rise) / math.max(1.0, 2.0 * rise);
    final double innerRadius = math.max(30.0, radius - bandThickness);
    final Offset pivot = Offset(size.width / 2.0, topPad + radius);
    final double halfSpanAngle =
        math.asin((halfChord / radius).clamp(0.05, 0.96));
    final bool useShadow = majorTickColor.computeLuminance() > 0.5;

    final Rect outerRect = Rect.fromCircle(center: pivot, radius: radius);
    final Rect innerRect = Rect.fromCircle(center: pivot, radius: innerRadius);
    const double northAngle = -math.pi / 2.0;

    if (domeColor.a > 0.005) {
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

    final double rTickOuter = radius - 3.0;
    for (int i = 0; i <= totalTicks; i++) {
      final double u = i / totalTicks;
      final double theta = (u - currentU) * totalArcSpan;
      if (theta.abs() > halfSpanAngle * 0.94) continue;

      final double edgeFade =
          (1.0 - (theta.abs() / halfSpanAngle).clamp(0.0, 1.0));
      final double alphaScale = math.pow(edgeFade, 0.55).toDouble();
      final bool isMajor = i % 6 == 0;
      final double tickLen = isMajor ? 10.0 : 5.0;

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
      if (useShadow) {
        canvas.drawLine(
          pOuter.translate(0, 1),
          pInner.translate(0, 1),
          Paint()
            ..color = const Color(0x66000000).withValues(alpha: 0.45 * alphaScale)
            ..strokeWidth = (isMajor ? 2.6 : 1.8)
            ..strokeCap = StrokeCap.round,
        );
      }
      canvas.drawLine(
        pOuter,
        pInner,
        Paint()
          ..color = (isMajor ? majorTickColor : minorTickColor)
              .withValues(alpha: (isMajor ? 0.92 : 0.48) * alphaScale)
          ..strokeWidth = isMajor ? 1.5 : 1.0
          ..strokeCap = StrokeCap.round,
      );
    }

    final double labelRadius = radius - 22.0;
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

      final Offset stopOuter = Offset(
        pivot.dx + rTickOuter * sinT,
        pivot.dy - rTickOuter * cosT,
      );
      final Offset stopInner = Offset(
        pivot.dx + (rTickOuter - 12.0) * sinT,
        pivot.dy - (rTickOuter - 12.0) * cosT,
      );
      if (useShadow) {
        canvas.drawLine(
          stopOuter.translate(0, 1),
          stopInner.translate(0, 1),
          Paint()
            ..color = const Color(0x66000000).withValues(alpha: 0.45 * alphaScale)
            ..strokeWidth = 3.0
            ..strokeCap = StrokeCap.round,
        );
      }
      canvas.drawLine(
        stopOuter,
        stopInner,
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
            shadows: useShadow
                ? [
                    Shadow(
                      color: const Color(0xAA000000)
                          .withValues(alpha: 0.65 * alphaScale),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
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

    final double cx = size.width / 2.0;
    final Path caret = Path()
      ..moveTo(cx, topPad - 2.0)
      ..lineTo(cx - 4.0, topPad - 7.5)
      ..lineTo(cx + 4.0, topPad - 7.5)
      ..close();
    if (useShadow) {
      canvas.drawPath(
        caret.shift(const Offset(0, 1)),
        Paint()
          ..color = const Color(0x88000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.0),
      );
      canvas.drawLine(
        Offset(cx, topPad + 1.0),
        Offset(cx, topPad + 16.0),
        Paint()
          ..color = const Color(0x88000000)
          ..strokeWidth = 3.8
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.drawPath(caret, Paint()..color = needleColor);
    canvas.drawLine(
      Offset(cx, topPad + 1.0),
      Offset(cx, topPad + 15.0),
      Paint()
        ..color = needleColor
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant ArcZoomWheelPainter old) =>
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

/// Paints both compact and expanded rotating liquid-card compass dials.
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
      canvas.drawLine(
        Offset(center.dx, center.dy - r + 1.0),
        Offset(center.dx, center.dy - r + 3.6),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 1.5
          ..strokeCap = StrokeCap.round,
      );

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

    canvas.drawCircle(
      center,
      r - 12.5,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.1)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );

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

/// Paints the overlapping 3-circle filter button icon in the camera top bar.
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

/// Paints a synthetic outdoor landscape swatch so filter presets differentiate clearly.
class FilterSampleThumbPainter extends CustomPainter {
  const FilterSampleThumbPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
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

    canvas.drawCircle(
      Offset(size.width * 0.72, size.height * 0.28),
      size.width * 0.16,
      Paint()..color = const Color(0xFFFDE047),
    );

    final ridge = Path()
      ..moveTo(0, size.height * 0.72)
      ..lineTo(size.width * 0.34, size.height * 0.44)
      ..lineTo(size.width * 0.68, size.height * 0.62)
      ..lineTo(size.width, size.height * 0.42)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(ridge, Paint()..color = const Color(0xFF15803D));

    canvas.drawRect(
      Rect.fromLTWH(0, size.height * 0.76, size.width, size.height * 0.24),
      Paint()..color = const Color(0xFFB45309),
    );
  }

  @override
  bool shouldRepaint(covariant FilterSampleThumbPainter old) => false;
}
