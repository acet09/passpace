// Design system: PASS PACE logo (Brand, MarkPainter) and the gradient PaceBanner.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'colors.dart';

class Brand extends StatelessWidget {
  final bool light;
  final bool useLauncherIcon;
  Brand({super.key, this.light = false, this.useLauncherIcon = false});
  @override
  Widget build(BuildContext context) => Semantics(
    label: '패스페이스',
    child: ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (useLauncherIcon)
            Image.asset('assets/passpace_launcher.png', width: 28, height: 28)
          else
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: light ? Colors.white : blue,
                borderRadius: BorderRadius.circular(9),
              ),
              child: CustomPaint(
                painter: MarkPainter(light ? blue : Colors.white),
              ),
            ),
          SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'PASS PACE',
                style: TextStyle(
                  color: light ? Colors.white : ink,
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -.9,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class MarkPainter extends CustomPainter {
  final Color color;
  MarkPainter(this.color);
  @override
  void paint(Canvas c, Size s) {
    c.scale(s.width / 30, s.height / 30);
    final p = Paint()..color = color;
    c.drawPath(
      Path()
        ..moveTo(6, 21)
        ..lineTo(13.2, 8)
        ..lineTo(17.5, 8)
        ..lineTo(10.3, 21)
        ..close(),
      p,
    );
    c.drawPath(
      Path()
        ..moveTo(12.5, 21)
        ..lineTo(19.7, 8)
        ..lineTo(24, 8)
        ..lineTo(16.8, 21)
        ..close(),
      p,
    );
  }

  @override
  bool shouldRepaint(MarkPainter old) => old.color != color;
}

class _Tracks extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final center = Offset(s.width + 8, s.height * .38);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = Colors.white.withValues(alpha: .13);
    for (int i = 0; i < 5; i++) {
      final r = 50 + i * 15.0;
      c.drawCircle(center, r, p);
      if (i == 2) {
        c.drawArc(
          Rect.fromCircle(center: center, radius: r),
          math.pi * .85,
          math.pi * .25,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round
            ..color = acid,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Tracks old) => false;
}

class PaceBanner extends StatelessWidget {
  final String label, headline, detail;
  PaceBanner({
    super.key,
    required this.label,
    required this.headline,
    required this.detail,
  });
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(24),
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xff354fbb), Color(0xff5274f2)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: _Tracks())),
          ),
          Padding(
            padding: EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: Color(0xffe7edff),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 10),
                Text(
                  headline,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 29,
                    height: 1.3,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                  ),
                ),
                if (detail.isNotEmpty) ...[
                  SizedBox(height: 10),
                  Text(
                    detail,
                    style: TextStyle(
                      color: Color(0xffe7edff),
                      height: 1.5,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
