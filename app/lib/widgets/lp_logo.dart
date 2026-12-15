import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// The glyph of the Live brand book, on its 120 × 120 square: a turntable with
/// its arm. Keep the numbers as they are there. [small], for under 60 points,
/// has thicker lines and neither counterweight nor headshell.
void paintTurntable(Canvas canvas, Color color, {required bool small}) {
  const record = Offset(50, 66);
  final pivot = small ? const Offset(91, 29) : const Offset(92, 30);
  final fill = Paint()..color = color;
  final line = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = small ? 9 : 6
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  canvas
    ..drawCircle(record, 28, line)
    ..drawCircle(record, small ? 7 : 5, fill)
    ..drawCircle(pivot, small ? 10 : 7, fill)
    ..drawPath(
      Path()
        ..moveTo(pivot.dx, pivot.dy)
        ..lineTo(pivot.dx, 58)
        ..lineTo(pivot.dx - 15, 73),
      line,
    );
  if (small) return;
  canvas
    ..drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(86, 13, 12, 9), const Radius.circular(3)),
      fill,
    )
    ..save()
    ..translate(76.5, 74.5)
    ..rotate(-math.pi / 4)
    ..translate(-76.5, -74.5)
    ..drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(70, 70, 13, 9), const Radius.circular(2.5)),
      fill,
    )
    ..restore();
}

/// The LivePlayer mark: the turntable of the app icon, without its ground.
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
  LpLogoPainter({required this.color});

  final Color color;

  /// The part of the 120 × 120 square the glyph takes, large and small.
  static const _large = Rect.fromLTRB(19, 13, 99, 97);
  static const _small = Rect.fromLTRB(17.5, 19, 101, 98.5);

  @override
  void paint(Canvas canvas, Size size) {
    final small = size.shortestSide < 60;
    final box = small ? _small : _large;
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(size.shortestSide / box.longestSide)
      ..translate(-box.center.dx, -box.center.dy);
    paintTurntable(canvas, color, small: small);
    canvas.restore();
  }

  @override
  bool shouldRepaint(LpLogoPainter old) => old.color != color;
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
