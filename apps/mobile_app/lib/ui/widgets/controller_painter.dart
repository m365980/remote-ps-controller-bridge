import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../input_capture/models.dart';
import '../../serialization/constants.dart';
import '../../serialization/models.dart';
import '../theme/ps_theme.dart';

/// Flagship sculpted Sony DualSense / DualSense Edge interactive schematic
/// CustomPainter visualizing all 19 standard inputs + 4 Edge paddles/FN keys,
/// 2-finger capacitive touchpad coordinates, L2/R2 analog pressure gauges,
/// 3D concentric thumbsticks, lightbar accents, and mic mute LED.
class ControllerSchematicPainter extends CustomPainter {
  ControllerSchematicPainter({
    required this.snapshot,
    this.compact = false,
  });

  final RawControllerSnapshot snapshot;
  final bool compact;

  bool _on(int mask) => (snapshot.buttons & mask) != 0;

  @override
  void paint(Canvas canvas, Size size) {
    const vw = 480.0;
    final vh = compact ? 276.0 : 300.0;
    final sx = size.width / vw;
    final sy = size.height / vh;
    final s = math.min(sx, sy);
    final ox = (size.width - vw * s) / 2.0;
    final oy = (size.height - vh * s) / 2.0;

    canvas.save();
    canvas.translate(ox, oy);
    canvas.scale(s, s);

    _drawTriggerGaugesAndBumpers(canvas);
    _drawSculptedDualSenseBody(canvas);
    _drawCapacitiveTouchpad(canvas);
    _drawSystemAndCenterDeck(canvas);
    _drawBeveledDPad(canvas, const Offset(112, 118));
    _drawSacredFaceButtons(canvas, const Offset(368, 118));
    _drawConcentricStick(
      canvas,
      const Offset(174, 184),
      snapshot.leftStickX,
      snapshot.leftStickY,
      _on(PsButtons.l3),
      'L3',
    );
    _drawConcentricStick(
      canvas,
      const Offset(306, 184),
      snapshot.rightStickX,
      snapshot.rightStickY,
      _on(PsButtons.r3),
      'R3',
    );
    _drawEdgeLowerPaddles(canvas, compact ? 250.0 : 266.0);

    canvas.restore();
  }

  void _drawSculptedDualSenseBody(Canvas canvas) {
    // Authentic DualSense contoured ergonomic outer silhouette
    final outer = Path()
      // Top-left shoulder arch
      ..moveTo(82, 58)
      ..cubicTo(106, 48, 140, 50, 162, 54)
      // Central touchpad top bridge
      ..lineTo(318, 54)
      // Top-right shoulder arch
      ..cubicTo(340, 50, 374, 48, 398, 58)
      ..cubicTo(426, 70, 442, 102, 448, 146)
      // Right outer grip contour sweeping down to rounded grip tip
      ..cubicTo(454, 188, 452, 232, 434, 258)
      ..cubicTo(420, 276, 394, 274, 378, 252)
      // Right inner grip arch curving up to thumbstick bridge
      ..cubicTo(362, 230, 352, 214, 330, 212)
      ..lineTo(150, 212)
      // Left inner grip arch curving down to left grip tip
      ..cubicTo(128, 214, 118, 230, 102, 252)
      ..cubicTo(86, 274, 60, 276, 46, 258)
      // Left outer grip contour sweeping up to shoulder
      ..cubicTo(28, 232, 26, 188, 32, 146)
      ..cubicTo(38, 102, 54, 70, 82, 58)
      ..close();

    // Subtle cosmic ambient glow under controller silhouette
    final anyActive = snapshot.buttons != 0 ||
        snapshot.l2Trigger > 0 ||
        snapshot.r2Trigger > 0 ||
        snapshot.touch0.active ||
        snapshot.touch1.active;
    canvas.drawPath(
      outer,
      Paint()
        ..color = (anyActive ? PsColors.cyan : PsColors.psBlue)
            .withValues(alpha: anyActive ? 0.16 : 0.09)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
    );

    // Two-tone cosmic outer shell gradient (signature DualSense faceplate)
    const bodyBounds = Rect.fromLTWH(28, 48, 424, 230);
    canvas.drawPath(
      outer,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF1B2947),
            Color(0xFF131E36),
            Color(0xFF0E172A),
          ],
          stops: [0.0, 0.55, 1.0],
        ).createShader(bodyBounds),
    );

    // Darker recessed DualSense inner thumbstick & lower grip deck
    final innerDeck = Path()
      ..moveTo(46, 256)
      ..cubicTo(58, 212, 86, 172, 128, 156)
      ..cubicTo(148, 148, 168, 144, 240, 144)
      ..cubicTo(312, 144, 332, 148, 352, 156)
      ..cubicTo(394, 172, 422, 212, 434, 256)
      ..cubicTo(420, 274, 394, 273, 378, 252)
      ..cubicTo(362, 230, 352, 214, 330, 212)
      ..lineTo(150, 212)
      ..cubicTo(128, 214, 118, 230, 102, 252)
      ..cubicTo(86, 273, 60, 274, 46, 256)
      ..close();

    canvas.drawPath(
      innerDeck,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF0A101E),
            Color(0xFF060A13),
          ],
        ).createShader(const Rect.fromLTWH(46, 144, 388, 130)),
    );

    // Inner deck seam highlight line
    final seamPath = Path()
      ..moveTo(52, 246)
      ..cubicTo(66, 204, 92, 170, 130, 155)
      ..cubicTo(152, 147, 176, 144, 240, 144)
      ..cubicTo(304, 144, 328, 147, 350, 155)
      ..cubicTo(388, 170, 414, 204, 428, 246);
    canvas.drawPath(
      seamPath,
      Paint()
        ..color = PsColors.borderHighlight.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3,
    );

    // Outer shell specular rim
    canvas.drawPath(
      outer,
      Paint()
        ..color = PsColors.borderHighlight
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
  }

  void _drawTriggerGaugesAndBumpers(Canvas canvas) {
    // Analog L2 / R2 pressure gauges
    _drawAnalogTriggerGauge(
      canvas,
      const Rect.fromLTWH(58, 10, 104, 16),
      snapshot.l2Trigger,
      'L2',
    );
    _drawAnalogTriggerGauge(
      canvas,
      const Rect.fromLTWH(318, 10, 104, 16),
      snapshot.r2Trigger,
      'R2',
    );

    // Sculpted L1 / R1 shoulder bumper caps
    _drawShoulderBumper(
      canvas,
      const Rect.fromLTWH(68, 31, 92, 17),
      'L1',
      _on(PsButtons.l1),
    );
    _drawShoulderBumper(
      canvas,
      const Rect.fromLTWH(320, 31, 92, 17),
      'R1',
      _on(PsButtons.r1),
    );
  }

  void _drawAnalogTriggerGauge(
    Canvas canvas,
    Rect rect,
    int value,
    String label,
  ) {
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    canvas.drawRRect(rrect, Paint()..color = PsColors.bgDeep);

    final frac = (value / 255.0).clamp(0.0, 1.0);
    if (frac > 0) {
      final w = rect.width * frac;
      final fillRect = Rect.fromLTWH(rect.left, rect.top, w, rect.height);

      canvas.save();
      canvas.clipRRect(rrect);
      canvas.drawRect(
        fillRect,
        Paint()
          ..shader = const LinearGradient(
            colors: [Color(0xFF004C99), PsColors.psBlue, Color(0xFF00A3E0)],
          ).createShader(rect),
      );
      canvas.restore();
    }

    canvas.drawRRect(
      rrect,
      Paint()
        ..color = frac > 0 ? PsColors.cyan : PsColors.surfaceBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = frac > 0 ? 1.5 : 1.2,
    );

    final pct = ((value / 255.0) * 100).round();
    final text = compact ? '$label $value' : '$label $value ($pct%)';
    _drawText(
      canvas,
      text,
      rect.center,
      8.4,
      PsColors.textPrimary,
      mono: true,
      highContrastOutline: true,
    );
  }

  void _drawShoulderBumper(
    Canvas canvas,
    Rect rect,
    String label,
    bool active,
  ) {
    final rrect = RRect.fromRectAndCorners(
      rect,
      topLeft: const Radius.circular(9),
      topRight: const Radius.circular(9),
      bottomLeft: const Radius.circular(4),
      bottomRight: const Radius.circular(4),
    );
    if (active) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = PsColors.cyan.withValues(alpha: 0.45)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = active ? PsColors.cyan : const Color(0xFF10192D),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = active ? PsColors.psGlow : PsColors.borderHighlight
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    _drawText(
      canvas,
      label,
      rect.center,
      9.5,
      active ? PsColors.bgDeep : PsColors.textSecondary,
      mono: true,
    );
  }

  void _drawCapacitiveTouchpad(Canvas canvas) {
    final clicked = _on(PsButtons.touchpadClick);
    final hasTouch = snapshot.touch0.active || snapshot.touch1.active;

    // Trapezoidal DualSense touchpad path (wider at top, tapered toward sticks)
    const topY = 56.0;
    const botY = 122.0;
    const topLeftX = 160.0;
    const topRightX = 320.0;
    const botLeftX = 171.0;
    const botRightX = 309.0;

    final padPath = Path()
      ..moveTo(topLeftX + 8, topY)
      ..lineTo(topRightX - 8, topY)
      ..quadraticBezierTo(topRightX, topY, topRightX - 1.5, topY + 8)
      ..lineTo(botRightX + 1.5, botY - 8)
      ..quadraticBezierTo(botRightX, botY, botRightX - 8, botY)
      ..lineTo(botLeftX + 8, botY)
      ..quadraticBezierTo(botLeftX, botY, botLeftX - 1.5, botY - 8)
      ..lineTo(topLeftX + 1.5, topY + 8)
      ..quadraticBezierTo(topLeftX, topY, topLeftX + 8, topY)
      ..close();

    // Glowing DualSense lightbar accents flanking left & right touchpad borders
    final lightColor = clicked
        ? PsColors.psGlow
        : (hasTouch ? PsColors.emerald : PsColors.cyan);
    final leftBar = Path()
      ..moveTo(topLeftX - 4, topY + 5)
      ..lineTo(botLeftX - 4, botY - 4);
    final rightBar = Path()
      ..moveTo(topRightX + 4, topY + 5)
      ..lineTo(botRightX + 4, botY - 4);

    for (final bar in [leftBar, rightBar]) {
      canvas.drawPath(
        bar,
        Paint()
          ..color = lightColor.withValues(alpha: 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4.5
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5),
      );
      canvas.drawPath(
        bar,
        Paint()
          ..color = PsColors.psGlow
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round,
      );
    }

    // Touchpad surface fill
    canvas.drawPath(
      padPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: clicked
              ? [
                  PsColors.cyan.withValues(alpha: 0.30),
                  PsColors.psBlue.withValues(alpha: 0.22),
                ]
              : [
                  const Color(0xFF0B1222),
                  const Color(0xFF080D19),
                ],
        ).createShader(const Rect.fromLTWH(160, 56, 160, 66)),
    );

    // Subtle capacitive dot-matrix grid inside touchpad
    final dotPaint = Paint()
      ..color = PsColors.borderHighlight.withValues(alpha: 0.42);
    for (var row = 0; row < 4; row++) {
      final t = (row + 1) / 5.0;
      final y = topY + (botY - topY) * t;
      final lx = topLeftX + (botLeftX - topLeftX) * t + 14;
      final rx = topRightX + (botRightX - topRightX) * t - 14;
      const cols = 9;
      for (var col = 0; col < cols; col++) {
        final x = lx + (rx - lx) * (col / (cols - 1));
        canvas.drawCircle(Offset(x, y), 0.9, dotPaint);
      }
    }

    // Touchpad border
    canvas.drawPath(
      padPath,
      Paint()
        ..color = clicked ? PsColors.psGlow : PsColors.borderHighlight
        ..style = PaintingStyle.stroke
        ..strokeWidth = clicked ? 2.2 : 1.3,
    );

    // Active multi-touch fingers (0..1919 x 0..1079)
    const padBounds = Rect.fromLTWH(170, 61, 140, 56);
    _drawTouchCrosshair(canvas, padBounds, snapshot.touch0, PsColors.cyan, 'T0');
    _drawTouchCrosshair(
      canvas,
      padBounds,
      snapshot.touch1,
      PsColors.emerald,
      'T1',
    );
  }

  void _drawTouchCrosshair(
    Canvas canvas,
    Rect pad,
    TouchPoint point,
    Color color,
    String tag,
  ) {
    if (!point.active) return;
    final nx = (point.x / kTouchpadMaxX).clamp(0.0, 1.0);
    final ny = (point.y / kTouchpadMaxYDualSense).clamp(0.0, 1.0);
    final pos = Offset(pad.left + nx * pad.width, pad.top + ny * pad.height);

    // Guide crosshairs
    final guidePaint = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..strokeWidth = 1.0;
    canvas.drawLine(
      Offset(pad.left, pos.dy),
      Offset(pad.right, pos.dy),
      guidePaint,
    );
    canvas.drawLine(
      Offset(pos.dx, pad.top),
      Offset(pos.dx, pad.bottom),
      guidePaint,
    );

    // Outer ripple halo + glowing core
    canvas.drawCircle(
      pos,
      11.5,
      Paint()
        ..color = color.withValues(alpha: 0.22)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawCircle(
      pos,
      9.5,
      Paint()
        ..color = color.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    canvas.drawCircle(pos, 4.8, Paint()..color = color);

    if (!compact) {
      final labelOffset = Offset(
        (pos.dx + 16 > pad.right - 8) ? pos.dx - 16 : pos.dx + 15,
        (pos.dy - 9 < pad.top + 6) ? pos.dy + 9 : pos.dy - 9,
      );
      _drawText(canvas, tag, labelOffset, 7.5, color, mono: true);
    }
  }

  void _drawSystemAndCenterDeck(Canvas canvas) {
    // Create / Share pill button (angled top-left of touchpad)
    _drawCapsuleSystemButton(
      canvas,
      const Offset(143, 69),
      angle: -0.25,
      active: _on(PsButtons.shareCreate),
    );
    // Create 3-ray micro icon above button
    final createRayPaint = Paint()
      ..color = PsColors.textMuted
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      const Offset(140, 58),
      const Offset(138.5, 55.5),
      createRayPaint,
    );
    canvas.drawLine(
      const Offset(143, 57.5),
      const Offset(143, 54.5),
      createRayPaint,
    );
    canvas.drawLine(
      const Offset(146, 58),
      const Offset(147.5, 55.5),
      createRayPaint,
    );

    // Options pill button (angled top-right of touchpad)
    _drawCapsuleSystemButton(
      canvas,
      const Offset(337, 69),
      angle: 0.25,
      active: _on(PsButtons.options),
    );
    for (var i = 0; i < 3; i++) {
      final y = 55.0 + i * 2.0;
      canvas.drawLine(
        Offset(334, y),
        Offset(340, y),
        createRayPaint,
      );
    }

    // Speaker micro-dot acoustic grille (between touchpad and PS Home)
    final speakerPaint = Paint()..color = const Color(0xFF050811);
    for (var row = 0; row < 2; row++) {
      final count = row == 0 ? 7 : 5;
      final startX = 240.0 - (count - 1) * 3.0;
      final y = 132.0 + row * 4.2;
      for (var i = 0; i < count; i++) {
        canvas.drawCircle(Offset(startX + i * 6.0, y), 1.15, speakerPaint);
      }
    }

    // Sculpted PlayStation Home emblem button
    final psActive = _on(PsButtons.psHome);
    const psCenter = Offset(240, 160);
    if (psActive) {
      canvas.drawCircle(
        psCenter,
        15,
        Paint()
          ..color = PsColors.psGlow.withValues(alpha: 0.45)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
      );
    }
    canvas.drawCircle(
      psCenter,
      12.5,
      Paint()..color = psActive ? PsColors.psBlue : const Color(0xFF0E172A),
    );
    canvas.drawCircle(
      psCenter,
      12.5,
      Paint()
        ..color = psActive ? PsColors.psGlow : PsColors.borderHighlight
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    _drawText(
      canvas,
      'PS',
      psCenter,
      9.5,
      psActive ? Colors.white : PsColors.cyan,
    );

    // DualSense Mic Mute horizontal pill + glowing amber LED indicator
    final muteActive = _on(PsButtons.micMute);
    final muteRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: const Offset(240, 185), width: 22, height: 8),
      const Radius.circular(4),
    );
    if (muteActive) {
      canvas.drawRRect(
        muteRect,
        Paint()
          ..color = PsColors.amber.withValues(alpha: 0.55)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
    }
    canvas.drawRRect(
      muteRect,
      Paint()..color = muteActive ? PsColors.amber : const Color(0xFF141E33),
    );
    canvas.drawRRect(
      muteRect,
      Paint()
        ..color = muteActive ? PsColors.amber : PsColors.surfaceBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );
    // Tiny amber LED slit beneath mute button
    final ledRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: const Offset(240, 194), width: 10, height: 2.4),
      const Radius.circular(1.2),
    );
    canvas.drawRRect(
      ledRect,
      Paint()
        ..color = muteActive
            ? PsColors.amber
            : PsColors.textMuted.withValues(alpha: 0.35),
    );
  }

  void _drawCapsuleSystemButton(
    Canvas canvas,
    Offset center, {
    required double angle,
    required bool active,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    final rrect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: 9, height: 17),
      const Radius.circular(4.5),
    );
    if (active) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = PsColors.cyan.withValues(alpha: 0.5)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
    }
    canvas.drawRRect(
      rrect,
      Paint()..color = active ? PsColors.cyan : const Color(0xFF0E1628),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = active ? PsColors.psGlow : PsColors.borderHighlight
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    canvas.restore();
  }

  void _drawBeveledDPad(Canvas canvas, Offset center) {
    // Subtle recessed circular D-pad dish
    canvas.drawCircle(
      center,
      36,
      Paint()..color = const Color(0xFF0B1324).withValues(alpha: 0.65),
    );

    _drawDPadPetal(canvas, center, 0, _on(PsButtons.dpadUp));
    _drawDPadPetal(canvas, center, math.pi / 2, _on(PsButtons.dpadRight));
    _drawDPadPetal(canvas, center, math.pi, _on(PsButtons.dpadDown));
    _drawDPadPetal(canvas, center, -math.pi / 2, _on(PsButtons.dpadLeft));
  }

  void _drawDPadPetal(
    Canvas canvas,
    Offset center,
    double rotation,
    bool active,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(rotation);

    // Pentagonal DualSense D-pad petal pointing inward to center (0, -5) from (0, -31)
    final petal = Path()
      ..moveTo(-9.5, -30)
      ..quadraticBezierTo(0, -32.5, 9.5, -30)
      ..lineTo(9.5, -14)
      ..lineTo(0, -5.5)
      ..lineTo(-9.5, -14)
      ..close();

    if (active) {
      canvas.drawPath(
        petal,
        Paint()
          ..color = PsColors.cyan.withValues(alpha: 0.50)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }

    canvas.drawPath(
      petal,
      Paint()
        ..color = active ? PsColors.cyan : const Color(0xFF10192E),
    );
    canvas.drawPath(
      petal,
      Paint()
        ..color = active ? PsColors.psGlow : PsColors.borderHighlight
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    // Directional micro-triangle arrow etched into petal
    final arrow = Path()
      ..moveTo(0, -25.5)
      ..lineTo(4.2, -19.5)
      ..lineTo(-4.2, -19.5)
      ..close();
    canvas.drawPath(
      arrow,
      Paint()
        ..color = active ? PsColors.bgDeep : PsColors.textSecondary,
    );

    canvas.restore();
  }

  void _drawSacredFaceButtons(Canvas canvas, Offset center) {
    // Subtle recessed circular face-button dish
    canvas.drawCircle(
      center,
      38,
      Paint()..color = const Color(0xFF0B1324).withValues(alpha: 0.65),
    );

    const offset = 23.5;
    _drawSacredButtonCap(
      canvas,
      Offset(center.dx, center.dy - offset),
      _SacredSymbol.triangle,
      const Color(0xFF10E598),
      _on(PsButtons.triangle),
    );
    _drawSacredButtonCap(
      canvas,
      Offset(center.dx + offset, center.dy),
      _SacredSymbol.circle,
      const Color(0xFFFF4D6D),
      _on(PsButtons.circle),
    );
    _drawSacredButtonCap(
      canvas,
      Offset(center.dx, center.dy + offset),
      _SacredSymbol.cross,
      const Color(0xFF4DA6FF),
      _on(PsButtons.cross),
    );
    _drawSacredButtonCap(
      canvas,
      Offset(center.dx - offset, center.dy),
      _SacredSymbol.square,
      const Color(0xFFE879F9),
      _on(PsButtons.square),
    );
  }

  void _drawSacredButtonCap(
    Canvas canvas,
    Offset center,
    _SacredSymbol symbol,
    Color accent,
    bool active,
  ) {
    const r = 13.0;
    if (active) {
      canvas.drawCircle(
        center,
        r + 4,
        Paint()
          ..color = accent.withValues(alpha: 0.50)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
      );
    }

    // Translucent crystal DualSense cap
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = active ? accent : const Color(0xFF0F182C),
    );
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = active ? Colors.white : accent.withValues(alpha: 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = active ? 2.0 : 1.5,
    );

    // Pure geometric vector PlayStation sacred glyph
    final glyphPaint = Paint()
      ..color = active ? PsColors.bgDeep : accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (symbol) {
      case _SacredSymbol.triangle:
        const gr = 6.2;
        final tri = Path()
          ..moveTo(center.dx, center.dy - gr)
          ..lineTo(center.dx + gr * 0.92, center.dy + gr * 0.72)
          ..lineTo(center.dx - gr * 0.92, center.dy + gr * 0.72)
          ..close();
        canvas.drawPath(tri, glyphPaint);
      case _SacredSymbol.circle:
        canvas.drawCircle(center, 5.6, glyphPaint);
      case _SacredSymbol.cross:
        const d = 4.9;
        canvas.drawLine(
          Offset(center.dx - d, center.dy - d),
          Offset(center.dx + d, center.dy + d),
          glyphPaint,
        );
        canvas.drawLine(
          Offset(center.dx + d, center.dy - d),
          Offset(center.dx - d, center.dy + d),
          glyphPaint,
        );
      case _SacredSymbol.square:
        final rect = Rect.fromCenter(center: center, width: 10.2, height: 10.2);
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(1.4)),
          glyphPaint,
        );
    }
  }

  void _drawConcentricStick(
    Canvas canvas,
    Offset center,
    int rawX,
    int rawY,
    bool clicked,
    String label,
  ) {
    const wellRadius = 28.0;
    final nx = (rawX / kStickMax).clamp(-1.0, 1.0);
    final ny = (rawY / kStickMax).clamp(-1.0, 1.0);
    final deflected = nx.abs() > 0.04 || ny.abs() > 0.04;

    if (clicked) {
      canvas.drawCircle(
        center,
        wellRadius + 3,
        Paint()
          ..color = PsColors.emerald.withValues(alpha: 0.40)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
      );
    }

    // Recessed circular stick socket well
    canvas.drawCircle(
      center,
      wellRadius,
      Paint()..color = const Color(0xFF050811),
    );
    canvas.drawCircle(
      center,
      wellRadius,
      Paint()
        ..color = clicked
            ? PsColors.emerald
            : (deflected ? PsColors.cyan.withValues(alpha: 0.7) : PsColors.surfaceBorder)
        ..style = PaintingStyle.stroke
        ..strokeWidth = clicked ? 2.2 : 1.5,
    );

    // Axis crosshairs inside socket
    final crossPaint = Paint()
      ..color = PsColors.surfaceBorder.withValues(alpha: 0.55)
      ..strokeWidth = 1.0;
    canvas.drawLine(
      Offset(center.dx - wellRadius + 3, center.dy),
      Offset(center.dx + wellRadius - 3, center.dy),
      crossPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - wellRadius + 3),
      Offset(center.dx, center.dy + wellRadius - 3),
      crossPaint,
    );

    // Inner deadzone reference circle
    canvas.drawCircle(
      center,
      wellRadius * 0.22,
      Paint()
        ..color = PsColors.borderHighlight.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    // Live deflection vector line + 3D concentric thumbstick cap
    const maxTravel = wellRadius - 12.0;
    final knob = Offset(center.dx + nx * maxTravel, center.dy + ny * maxTravel);
    if (deflected) {
      canvas.drawLine(
        center,
        knob,
        Paint()
          ..color = PsColors.psGlow.withValues(alpha: 0.75)
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round,
      );
    }

    final capAccent = clicked ? PsColors.emerald : PsColors.cyan;
    // Outer textured thumb grip ring
    canvas.drawCircle(
      knob,
      12.5,
      Paint()..color = const Color(0xFF141F36),
    );
    canvas.drawCircle(
      knob,
      12.5,
      Paint()
        ..color = capAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
    // Inner concave dome ring
    canvas.drawCircle(
      knob,
      8.5,
      Paint()
        ..color = clicked
            ? PsColors.emerald.withValues(alpha: 0.28)
            : const Color(0xFF0A101E),
    );
    canvas.drawCircle(
      knob,
      8.5,
      Paint()
        ..color = capAccent.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    _drawText(
      canvas,
      label,
      knob,
      7.6,
      clicked ? PsColors.emerald : PsColors.textPrimary,
      mono: true,
    );
  }

  void _drawEdgeLowerPaddles(Canvas canvas, double y) {
    final h = compact ? 15.0 : 17.0;
    _drawEdgePaddlePill(
      canvas,
      Rect.fromLTWH(116, y, 52, h),
      'FN-L',
      _on(PsButtons.edgeFnL),
    );
    _drawEdgePaddlePill(
      canvas,
      Rect.fromLTWH(176, y, 56, h),
      'PD-L',
      _on(PsButtons.edgePaddleL),
    );
    _drawEdgePaddlePill(
      canvas,
      Rect.fromLTWH(248, y, 56, h),
      'PD-R',
      _on(PsButtons.edgePaddleR),
    );
    _drawEdgePaddlePill(
      canvas,
      Rect.fromLTWH(312, y, 52, h),
      'FN-R',
      _on(PsButtons.edgeFnR),
    );
  }

  void _drawEdgePaddlePill(
    Canvas canvas,
    Rect rect,
    String label,
    bool active,
  ) {
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    if (active) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = PsColors.violet.withValues(alpha: 0.45)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
    }
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = active ? PsColors.violet : const Color(0xFF0B1120),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = active ? PsColors.psGlow : PsColors.surfaceBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    _drawText(
      canvas,
      label,
      rect.center,
      8.5,
      active ? PsColors.bgDeep : PsColors.textMuted,
      mono: true,
    );
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset center,
    double size,
    Color color, {
    bool mono = false,
    bool highContrastOutline = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: mono ? 'monospace' : 'Roboto',
          fontFamilyFallback: mono
              ? const ['SF Mono', 'Menlo', 'monospace']
              : const ['.AppleSystemUIFont', '.SF Pro Text', 'sans-serif'],
          fontSize: size,
          fontWeight: FontWeight.w800,
          color: color,
          shadows: highContrastOutline
              ? const [
                  Shadow(color: Color(0xF004070E), blurRadius: 3.5),
                  Shadow(
                    color: Color(0xFF04070E),
                    offset: Offset(0, 0.7),
                    blurRadius: 1.8,
                  ),
                ]
              : null,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(center.dx - tp.width / 2, center.dy - tp.height / 2),
    );
  }

  @override
  bool shouldRepaint(covariant ControllerSchematicPainter oldDelegate) =>
      oldDelegate.snapshot != snapshot || oldDelegate.compact != compact;
}

enum _SacredSymbol { triangle, circle, cross, square }

/// High-precision telemetry rolling sparkline CustomPainter with horizontal &
/// vertical grid lines, optional dashed threshold ceiling, rich vertical
/// gradient fill, soft neon bloom stroke, and glowing latest-sample dot.
class SparklinePainter extends CustomPainter {
  SparklinePainter({
    required this.values,
    required this.color,
    this.minValue = 0.0,
    this.maxValue,
    this.thresholdValue,
  });

  final List<double> values;
  final Color color;
  final double minValue;
  final double? maxValue;
  final double? thresholdValue;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final gridPaint = Paint()
      ..color = PsColors.surfaceBorder.withValues(alpha: 0.45)
      ..strokeWidth = 1.0;

    for (var i = 1; i <= 3; i++) {
      final y = size.height * i / 4.0;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    if (size.width >= 120) {
      for (var i = 1; i <= 3; i++) {
        final x = size.width * i / 4.0;
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
      }
    }

    var hi = maxValue ??
        (values.isEmpty ? minValue + 10.0 : values.reduce(math.max));
    if (maxValue == null && thresholdValue != null) {
      hi = math.max(hi, thresholdValue! * 1.15);
    }
    if (hi <= minValue) hi = minValue + 10.0;
    final range = hi - minValue;

    double mapY(double v) {
      final norm = ((v - minValue) / range).clamp(0.0, 1.0);
      return size.height - norm * (size.height - 8.0) - 4.0;
    }

    // Optional dashed threshold line
    if (thresholdValue != null &&
        thresholdValue! >= minValue &&
        thresholdValue! <= hi) {
      final ty = mapY(thresholdValue!);
      final dashPaint = Paint()
        ..color = PsColors.amber.withValues(alpha: 0.65)
        ..strokeWidth = 1.2;
      const dashW = 5.0;
      const gapW = 4.0;
      var x = 0.0;
      while (x < size.width) {
        canvas.drawLine(
          Offset(x, ty),
          Offset(math.min(x + dashW, size.width), ty),
          dashPaint,
        );
        x += dashW + gapW;
      }
    }

    if (values.isEmpty) return;

    final path = Path();
    final fillPath = Path();
    final count = values.length;
    final step = count <= 1 ? size.width : size.width / (count - 1);

    Offset lastPoint = Offset.zero;
    if (count == 1) {
      final y = mapY(values.first);
      path.moveTo(0, y);
      path.lineTo(size.width, y);
      fillPath
        ..moveTo(0, size.height)
        ..lineTo(0, y)
        ..lineTo(size.width, y)
        ..lineTo(size.width, size.height)
        ..close();
      lastPoint = Offset(size.width, y);
    } else {
      for (var i = 0; i < count; i++) {
        final x = i * step;
        final y = mapY(values[i]);
        lastPoint = Offset(x, y);
        if (i == 0) {
          path.moveTo(x, y);
          fillPath.moveTo(x, size.height);
          fillPath.lineTo(x, y);
        } else {
          path.lineTo(x, y);
          fillPath.lineTo(x, y);
        }
      }
      fillPath.lineTo((count - 1) * step, size.height);
      fillPath.close();
    }

    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0.34),
            color.withValues(alpha: 0.06),
            color.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.72, 1.0],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
    );

    // Soft glow under-stroke
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: 0.38)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );

    // Crisp primary telemetry trace
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // Highlighted latest-sample dot
    final dotCenter = Offset(
      lastPoint.dx.clamp(3.5, math.max(3.5, size.width - 3.5)),
      lastPoint.dy,
    );
    canvas.drawCircle(
      dotCenter,
      5.5,
      Paint()..color = color.withValues(alpha: 0.28),
    );
    canvas.drawCircle(dotCenter, 3.0, Paint()..color = color);
    canvas.drawCircle(dotCenter, 1.4, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant SparklinePainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.color != color ||
      oldDelegate.minValue != minValue ||
      oldDelegate.maxValue != maxValue ||
      oldDelegate.thresholdValue != thresholdValue;
}

/// Aerospace / Esports 3D Attitude Artificial Horizon & 6-Axis IMU Visualizer
/// displaying live pitch/roll tilt from accelerometer + X/Y/Z angular velocity
/// gyro arcs around the perimeter bezel.
class ImuHorizonPainter extends CustomPainter {
  ImuHorizonPainter({
    required this.gyroX,
    required this.gyroY,
    required this.gyroZ,
    required this.accelX,
    required this.accelY,
    required this.accelZ,
  });

  final num gyroX;
  final num gyroY;
  final num gyroZ;
  final num accelX;
  final num accelY;
  final num accelZ;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerR = math.min(size.width, size.height) / 2 - 4.0;
    if (outerR <= 12) return;
    final horizonR = outerR * 0.74;

    final ax = accelX.toDouble();
    final ay = accelY.toDouble();
    final az = accelZ.toDouble();
    final gx = gyroX.toDouble();
    final gy = gyroY.toDouble();
    final gz = gyroZ.toDouble();

    // Scale-invariant pitch & roll (works identically for G units or raw LSB!)
    final gravityMag = math.sqrt(ax * ax + ay * ay + az * az);
    final safeAy = gravityMag < 1e-4 ? 1.0 : ay;
    final rollRad = math.atan2(-ax, safeAy.abs() < 1e-3 ? 1e-3 : safeAy)
        .clamp(-math.pi / 2.2, math.pi / 2.2);
    final pitchNorm = (math.atan2(az, math.sqrt(ax * ax + safeAy * safeAy)) /
            (math.pi / 3))
        .clamp(-0.85, 0.85);

    // Normalize gyro angular rate (handles both deg/s and raw int16 seamlessly)
    final gyroFullScale = gravityMag > 25.0 ? 16384.0 : 300.0;
    final nx = (gx / gyroFullScale).clamp(-1.0, 1.0);
    final ny = (gy / gyroFullScale).clamp(-1.0, 1.0);
    final nz = (gz / gyroFullScale).clamp(-1.0, 1.0);

    // Outer instrument bezel
    canvas.drawCircle(
      center,
      outerR,
      Paint()..color = const Color(0xFF070C17),
    );
    canvas.drawCircle(
      center,
      outerR,
      Paint()
        ..color = PsColors.borderHighlight
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    // Clipped artificial horizon sphere
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: center, radius: horizonR)),
    );
    canvas.translate(center.dx, center.dy);
    canvas.rotate(rollRad);

    final pitchOffset = pitchNorm * horizonR * 0.72;
    // Upper sky hemisphere
    canvas.drawRect(
      Rect.fromLTRB(-horizonR * 1.6, -horizonR * 1.6, horizonR * 1.6, pitchOffset),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            PsColors.psBlue.withValues(alpha: 0.50),
            PsColors.cyan.withValues(alpha: 0.22),
          ],
        ).createShader(Rect.fromLTRB(0, -horizonR, 10, pitchOffset)),
    );
    // Lower ground hemisphere
    canvas.drawRect(
      Rect.fromLTRB(-horizonR * 1.6, pitchOffset, horizonR * 1.6, horizonR * 1.6),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF10192E),
            Color(0xFF060A13),
          ],
        ).createShader(Rect.fromLTRB(0, pitchOffset, 10, horizonR)),
    );

    // Artificial horizon equator line
    canvas.drawLine(
      Offset(-horizonR * 1.4, pitchOffset),
      Offset(horizonR * 1.4, pitchOffset),
      Paint()
        ..color = PsColors.psGlow
        ..strokeWidth = 1.8,
    );

    // Pitch ladder ticks (-2, -1, +1, +2)
    final ladderPaint = Paint()
      ..color = PsColors.textPrimary.withValues(alpha: 0.45)
      ..strokeWidth = 1.1;
    for (final step in [-2, -1, 1, 2]) {
      final ly = pitchOffset + step * (horizonR * 0.24);
      final halfW = step.abs() == 1 ? horizonR * 0.26 : horizonR * 0.42;
      canvas.drawLine(Offset(-halfW, ly), Offset(halfW, ly), ladderPaint);
    }
    canvas.restore();

    // Horizon inner ring border & bank degree ticks
    canvas.drawCircle(
      center,
      horizonR,
      Paint()
        ..color = PsColors.cyan.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Fixed aircraft / controller wing reference reticle at center
    final reticlePaint = Paint()
      ..color = PsColors.amber
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(center.dx - horizonR * 0.36, center.dy),
      Offset(center.dx - horizonR * 0.12, center.dy),
      reticlePaint,
    );
    canvas.drawLine(
      Offset(center.dx + horizonR * 0.12, center.dy),
      Offset(center.dx + horizonR * 0.36, center.dy),
      reticlePaint,
    );
    canvas.drawCircle(center, 2.6, Paint()..color = PsColors.amber);

    // 3 Outer Gyro Angular Velocity Ring Arcs (Pitch X, Yaw Y, Roll Z)
    final arcR1 = horizonR + (outerR - horizonR) * 0.38;
    final arcR2 = horizonR + (outerR - horizonR) * 0.68;
    _drawGyroArc(canvas, center, arcR1, -math.pi / 2, ny * 1.35, PsColors.cyan);
    _drawGyroArc(canvas, center, arcR1, 0.0, nx * 1.35, PsColors.emerald);
    _drawGyroArc(canvas, center, arcR2, math.pi, nz * 1.35, PsColors.violet);
  }

  void _drawGyroArc(
    Canvas canvas,
    Offset center,
    double radius,
    double baseAngle,
    double sweepRadians,
    Color color,
  ) {
    // Track background
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      baseAngle - 0.75,
      1.5,
      false,
      Paint()
        ..color = PsColors.surfaceBorder.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );

    final activeSweep = sweepRadians.clamp(-0.75, 0.75);
    if (activeSweep.abs() < 0.03) {
      // Zero neutral marker tick
      final tickPos = Offset(
        center.dx + math.cos(baseAngle) * radius,
        center.dy + math.sin(baseAngle) * radius,
      );
      canvas.drawCircle(tickPos, 2.0, Paint()..color = color);
      return;
    }

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      baseAngle,
      activeSweep,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant ImuHorizonPainter oldDelegate) =>
      oldDelegate.gyroX != gyroX ||
      oldDelegate.gyroY != gyroY ||
      oldDelegate.gyroZ != gyroZ ||
      oldDelegate.accelX != accelX ||
      oldDelegate.accelY != accelY ||
      oldDelegate.accelZ != accelZ;
}
