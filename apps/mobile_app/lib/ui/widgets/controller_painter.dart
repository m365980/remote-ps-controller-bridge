import 'package:flutter/material.dart';

import '../../input_capture/models.dart';
import '../../serialization/constants.dart';
import '../theme/ps_theme.dart';

/// Interactive DualSense / DualShock 4 schematic CustomPainter showing all 19
/// standard buttons (plus DualSense Edge extras), L/R stick crosshairs, L2/R2
/// analog bars, and touchpad click surface.
class ControllerSchematicPainter extends CustomPainter {
  ControllerSchematicPainter({required this.snapshot});

  final RawControllerSnapshot snapshot;

  bool _on(int mask) => (snapshot.buttons & mask) != 0;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 440.0;
    final sy = size.height / 260.0;
    final s = sx < sy ? sx : sy;
    final ox = (size.width - 440.0 * s) / 2.0;
    final oy = (size.height - 260.0 * s) / 2.0;

    canvas.save();
    canvas.translate(ox, oy);
    canvas.scale(s, s);

    // Controller body silhouette
    final bodyPaint = Paint()
      ..color = PsColors.surfaceElevated
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = PsColors.surfaceBorder
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    final bodyRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(28, 48, 384, 178),
      const Radius.circular(64),
    );
    canvas.drawRRect(bodyRect, bodyPaint);
    canvas.drawRRect(bodyRect, borderPaint);

    // L2 / R2 analog bars
    _drawTriggerBar(canvas, const Rect.fromLTWH(56, 16, 84, 16), snapshot.l2Trigger, 'L2');
    _drawTriggerBar(canvas, const Rect.fromLTWH(300, 16, 84, 16), snapshot.r2Trigger, 'R2');

    // L1 / R1 bumpers
    _drawPillButton(canvas, const Rect.fromLTWH(56, 37, 84, 16), 'L1', _on(PsButtons.l1));
    _drawPillButton(canvas, const Rect.fromLTWH(300, 37, 84, 16), 'R1', _on(PsButtons.r1));

    // Touchpad (1920x1080 mapped to 144x62)
    final padRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(148, 58, 144, 62),
      const Radius.circular(10),
    );
    canvas.drawRRect(
      padRect,
      Paint()
        ..color = _on(PsButtons.touchpadClick)
            ? PsColors.cyan.withValues(alpha: 0.25)
            : PsColors.bgDeep,
    );
    canvas.drawRRect(
      padRect,
      Paint()
        ..color = _on(PsButtons.touchpadClick) ? PsColors.cyan : PsColors.surfaceBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = _on(PsButtons.touchpadClick) ? 2.5 : 1.5,
    );
    _drawTouchDot(canvas, const Rect.fromLTWH(148, 58, 144, 62), snapshot.touch0, PsColors.cyan);
    _drawTouchDot(canvas, const Rect.fromLTWH(148, 58, 144, 62), snapshot.touch1, PsColors.emerald);

    // Share / Create, Options, PS Home, Mic Mute
    _drawSmallButton(canvas, const Offset(128, 72), 9, 'S', _on(PsButtons.shareCreate));
    _drawSmallButton(canvas, const Offset(312, 72), 9, 'O', _on(PsButtons.options));
    _drawSmallButton(canvas, const Offset(220, 148), 13, 'PS', _on(PsButtons.psHome));
    _drawSmallButton(canvas, const Offset(220, 178), 8, 'M', _on(PsButtons.micMute));

    // D-Pad
    _drawDirButton(canvas, const Offset(92, 92), 'U', _on(PsButtons.dpadUp));
    _drawDirButton(canvas, const Offset(92, 134), 'D', _on(PsButtons.dpadDown));
    _drawDirButton(canvas, const Offset(71, 113), 'L', _on(PsButtons.dpadLeft));
    _drawDirButton(canvas, const Offset(113, 113), 'R', _on(PsButtons.dpadRight));

    // Face buttons
    _drawFaceButton(canvas, const Offset(348, 90), '△', const Color(0xFF10E598), _on(PsButtons.triangle));
    _drawFaceButton(canvas, const Offset(372, 114), '○', const Color(0xFFFF4D6D), _on(PsButtons.circle));
    _drawFaceButton(canvas, const Offset(348, 138), '×', const Color(0xFF4DA6FF), _on(PsButtons.cross));
    _drawFaceButton(canvas, const Offset(324, 114), '□', const Color(0xFFE07BFF), _on(PsButtons.square));

    // Left / Right analog stick crosshairs
    _drawStick(
      canvas,
      const Offset(154, 178),
      snapshot.leftStickX,
      snapshot.leftStickY,
      _on(PsButtons.l3),
      'L3',
    );
    _drawStick(
      canvas,
      const Offset(286, 178),
      snapshot.rightStickX,
      snapshot.rightStickY,
      _on(PsButtons.r3),
      'R3',
    );

    // DualSense Edge extras along bottom edge
    _drawPillButton(canvas, const Rect.fromLTWH(96, 232, 48, 16), 'FN-L', _on(PsButtons.edgeFnL));
    _drawPillButton(canvas, const Rect.fromLTWH(152, 232, 48, 16), 'PD-L', _on(PsButtons.edgePaddleL));
    _drawPillButton(canvas, const Rect.fromLTWH(240, 232, 48, 16), 'PD-R', _on(PsButtons.edgePaddleR));
    _drawPillButton(canvas, const Rect.fromLTWH(296, 232, 48, 16), 'FN-R', _on(PsButtons.edgeFnR));

    canvas.restore();
  }

  void _drawTriggerBar(Canvas canvas, Rect rect, int value, String label) {
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    canvas.drawRRect(rrect, Paint()..color = PsColors.bgDeep);
    final fillFrac = (value / 255.0).clamp(0.0, 1.0);
    if (fillFrac > 0) {
      final fillRect = Rect.fromLTWH(rect.left, rect.top, rect.width * fillFrac, rect.height);
      canvas.drawRRect(
        RRect.fromRectAndRadius(fillRect, const Radius.circular(6)),
        Paint()..color = PsColors.cyan,
      );
    }
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = PsColors.surfaceBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    _drawText(canvas, '$label $value', rect.center, 9.5,
        fillFrac > 0.55 ? PsColors.bgDeep : PsColors.textPrimary);
  }

  void _drawPillButton(Canvas canvas, Rect rect, String label, bool active) {
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    canvas.drawRRect(
      rrect,
      Paint()..color = active ? PsColors.cyan : PsColors.bgDeep,
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = active ? PsColors.cyan : PsColors.surfaceBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    _drawText(canvas, label, rect.center, 9.5,
        active ? PsColors.bgDeep : PsColors.textSecondary);
  }

  void _drawSmallButton(Canvas canvas, Offset center, double radius, String label, bool active) {
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = active ? PsColors.cyan : PsColors.bgDeep,
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = active ? PsColors.cyan : PsColors.surfaceBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    _drawText(canvas, label, center, radius * 0.72,
        active ? PsColors.bgDeep : PsColors.textSecondary);
  }

  void _drawDirButton(Canvas canvas, Offset center, String label, bool active) {
    final rect = Rect.fromCenter(center: center, width: 21, height: 21);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(5));
    canvas.drawRRect(
      rrect,
      Paint()..color = active ? PsColors.cyan : PsColors.bgDeep,
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = active ? PsColors.cyan : PsColors.surfaceBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    _drawText(canvas, label, center, 9.5,
        active ? PsColors.bgDeep : PsColors.textSecondary);
  }

  void _drawFaceButton(Canvas canvas, Offset center, String glyph, Color accent, bool active) {
    canvas.drawCircle(
      center,
      12.5,
      Paint()..color = active ? accent : PsColors.bgDeep,
    );
    canvas.drawCircle(
      center,
      12.5,
      Paint()
        ..color = accent.withValues(alpha: active ? 1.0 : 0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
    _drawText(canvas, glyph, center, 13, active ? PsColors.bgDeep : accent);
  }

  void _drawStick(Canvas canvas, Offset center, int rawX, int rawY, bool clicked, String label) {
    const r = 27.0;
    canvas.drawCircle(center, r, Paint()..color = PsColors.bgDeep);
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = clicked ? PsColors.cyan : PsColors.surfaceBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = clicked ? 2.5 : 1.6,
    );
    // Crosshair lines
    final crossPaint = Paint()
      ..color = PsColors.surfaceBorder
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(center.dx - r, center.dy), Offset(center.dx + r, center.dy), crossPaint);
    canvas.drawLine(Offset(center.dx, center.dy - r), Offset(center.dx, center.dy + r), crossPaint);

    final nx = (rawX / kStickMax).clamp(-1.0, 1.0);
    final ny = (rawY / kStickMax).clamp(-1.0, 1.0);
    final knob = Offset(center.dx + nx * (r - 9), center.dy + ny * (r - 9));
    canvas.drawCircle(
      knob,
      9.0,
      Paint()..color = clicked ? PsColors.emerald : PsColors.cyan,
    );
    _drawText(canvas, label, knob, 8.0, PsColors.bgDeep);
  }

  void _drawTouchDot(Canvas canvas, Rect pad, dynamic point, Color color) {
    if (!point.active) return;
    final px = pad.left + (point.x / kTouchpadMaxX) * pad.width;
    final py = pad.top + (point.y / kTouchpadMaxYDualSense) * pad.height;
    canvas.drawCircle(Offset(px, py), 6.0, Paint()..color = color);
    canvas.drawCircle(
      Offset(px, py),
      10.0,
      Paint()
        ..color = color.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  void _drawText(Canvas canvas, String text, Offset center, double size, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: size, fontWeight: FontWeight.w800, color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant ControllerSchematicPainter oldDelegate) => true;
}

/// Live rolling sparkline CustomPainter for RTT, EWMA Avg, Jitter, and Packet Loss.
class SparklinePainter extends CustomPainter {
  SparklinePainter({
    required this.values,
    required this.color,
    this.minValue = 0.0,
    this.maxValue,
  });

  final List<double> values;
  final Color color;
  final double minValue;
  final double? maxValue;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = PsColors.surfaceBorder.withValues(alpha: 0.5)
      ..strokeWidth = 1.0;
    for (var i = 1; i <= 3; i++) {
      final y = size.height * i / 4.0;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    if (values.isEmpty) return;

    var hi = maxValue ?? values.reduce((a, b) => a > b ? a : b);
    if (hi <= minValue) hi = minValue + 10.0;
    final range = hi - minValue;

    final path = Path();
    final fillPath = Path();
    final step = values.length <= 1 ? size.width : size.width / (values.length - 1);

    for (var i = 0; i < values.length; i++) {
      final x = i * step;
      final norm = ((values[i] - minValue) / range).clamp(0.0, 1.0);
      final y = size.height - norm * (size.height - 6) - 3;
      if (i == 0) {
        path.moveTo(x, y);
        fillPath.moveTo(x, size.height);
        fillPath.lineTo(x, y);
      } else {
        path.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }
    fillPath.lineTo((values.length - 1) * step, size.height);
    fillPath.close();

    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0.0)],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
    );

    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant SparklinePainter oldDelegate) =>
      oldDelegate.values != values || oldDelegate.color != color;
}
