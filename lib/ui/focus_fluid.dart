import 'dart:math' as math;

import 'package:flutter/material.dart';

typedef FocusFluidColors = ({
  Color faceTop,
  Color faceBottom,
  Color backTop,
  Color backBottom,
  Color frontTop,
  Color frontBottom,
});

/// Every stop stays readable against the same caption ink, even at full level.
FocusFluidColors focusFluidColors({
  required Color accent,
  required Color surface,
  required Color caption,
  required bool dark,
  required double energy,
}) {
  double contrast(Color first, Color second) {
    final a = first.computeLuminance(), b = second.computeLuminance();
    return (math.max(a, b) + .05) / (math.min(a, b) + .05);
  }

  Color stop(double strength) {
    final target = Color.lerp(surface, accent, strength)!;
    if (contrast(target, caption) >= 4.5) return target;
    var low = 0.0;
    var high = strength;
    for (var step = 0; step < 12; step++) {
      final mix = (low + high) / 2;
      final color = Color.lerp(surface, accent, mix)!;
      if (contrast(color, caption) >= 4.5) {
        low = mix;
      } else {
        high = mix;
      }
    }
    return Color.lerp(surface, accent, low)!;
  }

  return (
    faceTop: stop(dark ? .10 : .037),
    faceBottom: stop((dark ? .24 : .245) + energy * .075),
    backTop: stop(.26 + energy * .07),
    backBottom: stop((dark ? .30 : .34) + energy * .075),
    frontTop: stop((dark ? .34 : .39) + energy * .10),
    frontBottom: stop((dark ? .38 : .51) + energy * .10),
  );
}

class FocusFluidTween extends Tween<FocusFluidColors> {
  FocusFluidTween({required FocusFluidColors end}) : super(end: end);

  @override
  FocusFluidColors lerp(double t) {
    final a = begin!, b = end!;
    return (
      faceTop: Color.lerp(a.faceTop, b.faceTop, t)!,
      faceBottom: Color.lerp(a.faceBottom, b.faceBottom, t)!,
      backTop: Color.lerp(a.backTop, b.backTop, t)!,
      backBottom: Color.lerp(a.backBottom, b.backBottom, t)!,
      frontTop: Color.lerp(a.frontTop, b.frontTop, t)!,
      frontBottom: Color.lerp(a.frontBottom, b.frontBottom, t)!,
    );
  }
}

/// Sits inside the dial's oval clip. Phase drives painting only.
class FocusFluidPainter extends CustomPainter {
  FocusFluidPainter({
    required this.palette,
    required this.level,
    required this.phase,
  }) : super(repaint: Listenable.merge([level, phase]));

  final FocusFluidColors palette;
  final Animation<double> level, phase;
  final _back = Paint();
  final _front = Paint();
  Rect? _bounds;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = level.value.clamp(0.0, 1.0);
    if (fill == 0) return;

    final bounds = Offset.zero & size;
    if (bounds != _bounds) {
      _bounds = bounds;
      _back.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          palette.backTop.withValues(alpha: .84),
          palette.backBottom.withValues(alpha: .84),
        ],
      ).createShader(bounds);
      _front.shader = LinearGradient(
        begin: const Alignment(-.5, -1),
        end: const Alignment(.5, 1),
        colors: [palette.frontTop, palette.frontBottom],
      ).createShader(bounds);
    }
    if (fill == 1) {
      canvas.drawRect(bounds, _front);
      return;
    }
    final height = size.height * (1 - fill);
    // Taper at both endpoints so the shapes disappear into the clip cleanly.
    final taper = (math.min(fill, 1 - fill) * 10).clamp(0.0, 1.0);
    final amplitude = size.height * .03 * taper;
    final turn = phase.value * math.pi * 2;
    // Five and six turns share a seamless one-minute loop.
    canvas.drawPath(
      _wave(size, height, amplitude * .79, 5 * turn + 2.05),
      _back,
    );
    canvas.drawPath(_wave(size, height, amplitude, 6 * turn - .45), _front);
  }

  Path _wave(Size size, double height, double amplitude, double angle) {
    final span = size.width / 4;
    final slope = amplitude * math.pi / 6;
    var x = 0.0;
    var a = angle;
    var y = height + amplitude * math.sin(a);
    final result = Path()..moveTo(x, y);
    // Cubic Hermite segments preserve both height and tangent at each join.
    for (var segment = 0; segment < 4; segment++) {
      final endAngle = a + math.pi / 2;
      final endY = height + amplitude * math.sin(endAngle);
      result.cubicTo(
        x + span / 3,
        y + slope * math.cos(a),
        x + 2 * span / 3,
        endY - slope * math.cos(endAngle),
        x + span,
        endY,
      );
      x += span;
      a = endAngle;
      y = endY;
    }
    return result
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  bool shouldRepaint(covariant FocusFluidPainter oldDelegate) =>
      palette != oldDelegate.palette ||
      level != oldDelegate.level ||
      phase != oldDelegate.phase;
}
