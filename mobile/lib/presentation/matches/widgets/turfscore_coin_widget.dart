import 'dart:math' as math;
import 'package:flutter/material.dart';

/// A world-class, ultra-premium 3D metallic gold coin widget for TurfScore digital toss.
/// Features high-definition dual-sided 3D graphics (HEADS & TAILS), milled reeded edges,
/// emerald green accents, multi-stop gold gradients, 3D drop-shadows, and dynamic light shimmer.
class TurfScoreCoinWidget extends StatelessWidget {
  final String side; // 'HEADS' or 'TAILS'
  final double size;
  final double rotationY; // Radians for Y-axis spin
  final double rotationX; // Radians for subtle tilt/pitch
  final double sheenProgress;

  const TurfScoreCoinWidget({
    super.key,
    required this.side,
    this.size = 200,
    this.rotationY = 0,
    this.rotationX = 0,
    this.sheenProgress = 0.5,
  });

  @override
  Widget build(BuildContext context) {
    // Determine effective face depending on 3D rotation angle
    final cosY = math.cos(rotationY);
    final isFrontVisible = cosY >= 0;
    final displaySide = isFrontVisible
        ? side
        : (side == 'HEADS' ? 'TAILS' : 'HEADS');

    // Matrix4 3D transform with realistic perspective
    final transform = Matrix4.identity()
      ..setEntry(3, 2, 0.002) // Perspective factor
      ..rotateY(rotationY)
      ..rotateX(rotationX);

    return Transform(
      transform: transform,
      alignment: Alignment.center,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            // Deep realistic drop shadow
            BoxShadow(
              color: Colors.black.withAlpha(110),
              blurRadius: 22,
              spreadRadius: 3,
              offset: const Offset(0, 12),
            ),
            // Gold ambient aura glow
            BoxShadow(
              color: const Color(0xFFFFD700).withAlpha(50),
              blurRadius: 28,
              spreadRadius: -2,
            ),
          ],
        ),
        child: CustomPaint(
          size: Size(size, size),
          painter: _PremiumCoinPainter(
            displaySide: displaySide,
            isFlippedBack: !isFrontVisible,
            sheenProgress: sheenProgress,
          ),
        ),
      ),
    );
  }
}

class _PremiumCoinPainter extends CustomPainter {
  final String displaySide;
  final bool isFlippedBack;
  final double sheenProgress;

  _PremiumCoinPainter({
    required this.displaySide,
    required this.isFlippedBack,
    required this.sheenProgress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    // If flipped back, flip X on canvas so graphics and text remain un-mirrored
    if (isFlippedBack) {
      canvas.save();
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }

    // 1. Outer 3D Milled Reeded Gold Rim
    final outerRimPaint = Paint()
      ..shader = const SweepGradient(
        colors: [
          Color(0xFFFFF9DB),
          Color(0xFFFFD700),
          Color(0xFFC8961D),
          Color(0xFF7A5408),
          Color(0xFFFFE885),
          Color(0xFFFFD700),
          Color(0xFF9E7010),
          Color(0xFFFFF9DB),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius));

    canvas.drawCircle(center, radius, outerRimPaint);

    // Milled Edge Reeds (48 outer coin ridges)
    const int reedCount = 48;
    final reedPaint = Paint()
      ..color = const Color(0xFF523703)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    for (int i = 0; i < reedCount; i++) {
      final angle = i * (2 * math.pi / reedCount);
      final p1 = Offset(
        center.dx + (radius - 5) * math.cos(angle),
        center.dy + (radius - 5) * math.sin(angle),
      );
      final p2 = Offset(
        center.dx + radius * math.cos(angle),
        center.dy + radius * math.sin(angle),
      );
      canvas.drawLine(p1, p2, reedPaint);
    }

    // 2. Beaded Gold Inner Ring
    final innerBeadRingRadius = radius - 7;
    final beadPaint = Paint()
      ..color = const Color(0xFF6E4A08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawCircle(center, innerBeadRingRadius, beadPaint);

    const int beadCount = 32;
    final beadDotPaint = Paint()..color = const Color(0xFFFFF7C2);
    for (int i = 0; i < beadCount; i++) {
      final angle = i * (2 * math.pi / beadCount);
      final bx = center.dx + innerBeadRingRadius * math.cos(angle);
      final by = center.dy + innerBeadRingRadius * math.sin(angle);
      canvas.drawCircle(Offset(bx, by), 1.8, beadDotPaint);
    }

    // 3. TurfScore Signature Emerald Green Ring
    final greenRingRadius = radius - 13;
    final greenAccentPaint = Paint()
      ..shader = const SweepGradient(
        colors: [
          Color(0xFF0B3D26),
          Color(0xFF13693F),
          Color(0xFF198754),
          Color(0xFF0F5132),
          Color(0xFF0B3D26),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: greenRingRadius));
    canvas.drawCircle(center, greenRingRadius, greenAccentPaint);

    final pinstripePaint = Paint()
      ..color = const Color(0xFFFFD700)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawCircle(center, greenRingRadius, pinstripePaint);
    canvas.drawCircle(center, radius - 22, pinstripePaint);

    // 4. Inner Satin Gold Coin Face Base Gradient
    final innerRadius = radius - 22;
    final innerFacePaint = Paint()
      ..shader = const RadialGradient(
        colors: [
          Color(0xFFFFFBE6),
          Color(0xFFFFDF5C),
          Color(0xFFD4AF37),
          Color(0xFFA67B13),
          Color(0xFF6B4B05),
        ],
        stops: [0.0, 0.35, 0.65, 0.88, 1.0],
        center: Alignment(-0.25, -0.3),
      ).createShader(Rect.fromCircle(center: center, radius: innerRadius));
    canvas.drawCircle(center, innerRadius, innerFacePaint);

    // Concentric Guilloche Pattern Rings
    final patternPaint = Paint()
      ..color = const Color(0xFF805A06).withAlpha(40)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    for (double r = innerRadius - 6; r > 12; r -= 7) {
      canvas.drawCircle(center, r, patternPaint);
    }

    // 5. Render Side-Specific 3D Artwork & Typography
    if (displaySide == 'HEADS') {
      _drawHeadsFace(canvas, center, innerRadius);
    } else {
      _drawTailsFace(canvas, center, innerRadius);
    }

    // 6. Dynamic Specular Light Reflection Beam
    final sheenPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment(-1.6 + sheenProgress * 2.2, -1.6),
        end: Alignment(-0.4 + sheenProgress * 2.2, 1.6),
        colors: [
          Colors.white.withAlpha(0),
          Colors.white.withAlpha(120),
          Colors.white.withAlpha(0),
        ],
        stops: const [0.0, 0.5, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, innerRadius, sheenPaint);

    if (isFlippedBack) {
      canvas.restore();
    }
  }

  void _drawHeadsFace(Canvas canvas, Offset center, double innerRadius) {
    // Top Arc Text: TURFSCORE
    _drawArcText(
      canvas: canvas,
      text: 'TURFSCORE',
      center: center,
      radius: innerRadius - 12,
      fontSize: 10.5,
      fontWeight: FontWeight.w900,
      color: const Color(0xFF382302),
      isTop: true,
    );

    // 3D Imperial Crown Emblem
    final cy = center.dy - 12;
    final cx = center.dx;

    final crownShadowPaint = Paint()
      ..color = const Color(0xFF4A3105).withAlpha(150)
      ..style = PaintingStyle.fill;

    final crownPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFFFFF7C2),
          Color(0xFFFFD700),
          Color(0xFFB8860B),
          Color(0xFF5C3F05),
        ],
      ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: 24));

    final path = Path();
    path.moveTo(cx - 20, cy - 6);
    path.lineTo(cx - 26, cy - 20);
    path.lineTo(cx - 11, cy - 11);
    path.lineTo(cx, cy - 24);
    path.lineTo(cx + 11, cy - 11);
    path.lineTo(cx + 26, cy - 20);
    path.lineTo(cx + 20, cy - 6);
    path.lineTo(cx + 18, cy + 8);
    path.lineTo(cx - 18, cy + 8);
    path.close();

    // Draw shadow offset then crown
    canvas.drawPath(path.shift(const Offset(0, 1.5)), crownShadowPaint);
    canvas.drawPath(path, crownPaint);

    // Crown Jewels & Emerald Star
    final gemPaint = Paint()..color = const Color(0xFFFFF9DB);
    canvas.drawCircle(Offset(cx - 26, cy - 20), 2.5, gemPaint);
    canvas.drawCircle(Offset(cx, cy - 24), 3.2, gemPaint);
    canvas.drawCircle(Offset(cx + 26, cy - 20), 2.5, gemPaint);

    _drawStar(canvas, Offset(cx, cy - 1), 6.5, const Color(0xFF0F5132));

    // Bold Embossed HEADS Title
    _drawText(
      canvas: canvas,
      text: 'HEADS',
      center: Offset(center.dx, center.dy + 22),
      fontSize: 24,
      fontWeight: FontWeight.w900,
      color: const Color(0xFF261601),
      letterSpacing: 2.2,
      shadowColor: const Color(0xFFFFF3B0),
    );

    // Bottom Arc Text: CRICKET TOSS
    _drawArcText(
      canvas: canvas,
      text: 'CRICKET TOSS',
      center: center,
      radius: innerRadius - 12,
      fontSize: 9,
      fontWeight: FontWeight.w800,
      color: const Color(0xFF4A3105),
      isTop: false,
    );
  }

  void _drawTailsFace(Canvas canvas, Offset center, double innerRadius) {
    // Top Arc Text: TURFSCORE
    _drawArcText(
      canvas: canvas,
      text: 'TURFSCORE',
      center: center,
      radius: innerRadius - 12,
      fontSize: 10.5,
      fontWeight: FontWeight.w900,
      color: const Color(0xFF382302),
      isTop: true,
    );

    // 3D Crossed Cricket Bats & Stumps Graphic
    final cy = center.dy - 12;
    final cx = center.dx;

    // 3 Stumps (Vertical lines behind bats)
    final stumpPaint = Paint()
      ..color = const Color(0xFF6E4A08)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.square
      ..strokeWidth = 2.5;

    canvas.drawLine(Offset(cx - 6, cy - 22), Offset(cx - 6, cy + 10), stumpPaint);
    canvas.drawLine(Offset(cx, cy - 24), Offset(cx, cy + 10), stumpPaint);
    canvas.drawLine(Offset(cx + 6, cy - 22), Offset(cx + 6, cy + 10), stumpPaint);

    // Bail across top of stumps
    final bailPaint = Paint()
      ..color = const Color(0xFFFFD700)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawLine(Offset(cx - 8, cy - 23), Offset(cx + 8, cy - 23), bailPaint);

    // Crossed Cricket Bats (Dark bronze gold with wood handles)
    final batPaint = Paint()
      ..color = const Color(0xFF382302)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 5.0;

    canvas.drawLine(Offset(cx - 20, cy - 18), Offset(cx + 20, cy + 12), batPaint);
    canvas.drawLine(Offset(cx + 20, cy - 18), Offset(cx - 20, cy + 12), batPaint);

    // Crimson Cricket Ball in middle
    final ballPaint = Paint()
      ..shader = const RadialGradient(
        colors: [
          Color(0xFFFF5252),
          Color(0xFFC62828),
          Color(0xFF7F0000),
        ],
      ).createShader(Rect.fromCircle(center: Offset(cx, cy - 2), radius: 8.5));

    final ballShadow = Paint()..color = Colors.black.withAlpha(80);
    canvas.drawCircle(Offset(cx, cy - 0.5), 9.0, ballShadow);
    canvas.drawCircle(Offset(cx, cy - 2), 8.5, ballPaint);

    // White Cricket Ball Seam
    final ballSeamPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawArc(
      Rect.fromCircle(center: Offset(cx, cy - 2), radius: 6.5),
      -math.pi / 3,
      2 * math.pi / 3,
      false,
      ballSeamPaint,
    );

    // Bold Embossed TAILS Title
    _drawText(
      canvas: canvas,
      text: 'TAILS',
      center: Offset(center.dx, center.dy + 22),
      fontSize: 24,
      fontWeight: FontWeight.w900,
      color: const Color(0xFF261601),
      letterSpacing: 2.2,
      shadowColor: const Color(0xFFFFF3B0),
    );

    // Bottom Arc Text: OFFICIAL DECISION
    _drawArcText(
      canvas: canvas,
      text: 'OFFICIAL DECISION',
      center: center,
      radius: innerRadius - 12,
      fontSize: 8.5,
      fontWeight: FontWeight.w800,
      color: const Color(0xFF4A3105),
      isTop: false,
    );
  }

  void _drawStar(Canvas canvas, Offset center, double radius, Color color) {
    final path = Path();
    for (int i = 0; i < 5; i++) {
      final outerAngle = -math.pi / 2 + i * (2 * math.pi / 5);
      final innerAngle = outerAngle + math.pi / 5;
      final ox = center.dx + radius * math.cos(outerAngle);
      final oy = center.dy + radius * math.sin(outerAngle);
      final ix = center.dx + (radius * 0.45) * math.cos(innerAngle);
      final iy = center.dy + (radius * 0.45) * math.sin(innerAngle);
      if (i == 0) {
        path.moveTo(ox, oy);
      } else {
        path.lineTo(ox, oy);
      }
      path.lineTo(ix, iy);
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _drawText({
    required Canvas canvas,
    required String text,
    required Offset center,
    required double fontSize,
    required FontWeight fontWeight,
    required Color color,
    double letterSpacing = 0,
    Color? shadowColor,
  }) {
    if (shadowColor != null) {
      final shadowPainter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: fontWeight,
            color: shadowColor,
            letterSpacing: letterSpacing,
          ),
        ),
        textDirection: TextDirection.ltr,
      );
      shadowPainter.layout();
      shadowPainter.paint(
        canvas,
        Offset(center.dx - shadowPainter.width / 2, center.dy - shadowPainter.height / 2 + 1.2),
      );
    }

    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: fontWeight,
          color: color,
          letterSpacing: letterSpacing,
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    tp.layout();
    tp.paint(
      canvas,
      Offset(center.dx - tp.width / 2, center.dy - tp.height / 2),
    );
  }

  void _drawArcText({
    required Canvas canvas,
    required String text,
    required Offset center,
    required double radius,
    required double fontSize,
    required FontWeight fontWeight,
    required Color color,
    required bool isTop,
  }) {
    final style = TextStyle(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: 1.5,
    );

    final charAngle = fontSize * 0.082;
    final totalAngle = text.length * charAngle;
    final startAngle = isTop
        ? -math.pi / 2 - totalAngle / 2 + charAngle / 2
        : math.pi / 2 - totalAngle / 2 + charAngle / 2;

    for (int i = 0; i < text.length; i++) {
      final char = text[i];
      final angle = startAngle + i * charAngle;
      final cx = center.dx + radius * math.cos(angle);
      final cy = center.dy + radius * math.sin(angle);

      canvas.save();
      canvas.translate(cx, cy);
      canvas.rotate(angle + (isTop ? math.pi / 2 : -math.pi / 2));

      final tp = TextPainter(
        text: TextSpan(text: char, style: style),
        textDirection: TextDirection.ltr,
      );
      tp.layout();
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));

      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _PremiumCoinPainter oldDelegate) {
    return oldDelegate.displaySide != displaySide ||
        oldDelegate.isFlippedBack != isFlippedBack ||
        oldDelegate.sheenProgress != sheenProgress;
  }
}
