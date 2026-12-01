import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// The LivePlayer mark: an open spiral groove, like the track of a record,
/// left open at the outer end.
class LpLogo extends StatelessWidget {
  const LpLogo({super.key, this.size = 32, this.color = LpColors.accentBright});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: LpLogoPainter(color: color)),
  );
}

class LpLogoPainter extends CustomPainter {
  LpLogoPainter({required this.color, this.dotColor = LpColors.textPrimary});

  final Color color;
  final Color dotColor;

  static const _turns = 2.6;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = size.center(Offset.zero);
    final stroke = s * 0.085;
    final inner = s * 0.11;
    final outer = s * 0.5 - stroke / 2;

    // Archimedean spiral r = inner + k·θ, sampled finely.
    final path = Path();
    const steps = 360;
    const maxTheta = _turns * 2 * math.pi;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final theta = t * maxTheta;
      final r = inner + (outer - inner) * t;
      // Start at the top and turn clockwise.
      final p = center + Offset(math.sin(theta) * r, -math.cos(theta) * r);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    // The spindle.
    canvas.drawCircle(center, stroke * 0.55, Paint()..color = dotColor);
  }

  @override
  bool shouldRepaint(LpLogoPainter old) => old.color != color || old.dotColor != dotColor;
}

/// Logo + title, for the main app bars.
class LpTitle extends StatelessWidget {
  const LpTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const LpLogo(size: 26),
      const SizedBox(width: 10),
      Flexible(child: Text(text, overflow: TextOverflow.ellipsis)),
    ],
  );
}
