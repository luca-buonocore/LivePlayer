import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/db/database.dart';
import 'vinyl_disc.dart';

/// Where the needle sits, as an angle of the tonearm (degrees, clockwise
/// from straight down). Parked off the record when paused; on the outer
/// groove at the start of a song, moving towards the label as it plays.
double tonearmAngle({required bool playing, required double progress}) =>
    playing ? 15 + 10 * progress.clamp(0.0, 1.0) : -4;

/// The player's record seen from above: a plinth, the platter with the
/// spinning [VinylDisc] and a tonearm whose needle drops on play and lifts
/// on pause.
class Turntable extends StatefulWidget {
  const Turntable({
    super.key,
    required this.song,
    required this.size,
    required this.playing,
    this.progress = 0,
    this.heroTag,
  });

  final Song? song;
  final double size;
  final bool playing;

  /// 0..1 through the current song (moves the needle inwards).
  final double progress;
  final Object? heroTag;

  @override
  State<Turntable> createState() => _TurntableState();
}

class _TurntableState extends State<Turntable> with SingleTickerProviderStateMixin {
  late final AnimationController _arm = AnimationController.unbounded(
    vsync: this,
    value: tonearmAngle(playing: widget.playing, progress: widget.progress),
  );

  @override
  void didUpdateWidget(Turntable old) {
    super.didUpdateWidget(old);
    final target = tonearmAngle(playing: widget.playing, progress: widget.progress);
    if (target == _arm.value) return;
    final swing = widget.playing != old.playing || (target - _arm.value).abs() > 3;
    _arm.animateTo(
      target,
      // A slow, damped swing when the arm is lifted or dropped; small
      // steps while tracking the song.
      duration: Duration(milliseconds: swing ? 900 : 300),
      curve: swing ? Curves.easeInOutCubic : Curves.linear,
    );
  }

  @override
  void dispose() {
    _arm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final disc = VinylDisc(song: widget.song, size: s * 0.80, spinning: widget.playing);
    return SizedBox.square(
      dimension: s,
      child: Stack(
        children: [
          // Plinth.
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: LpColors.surface,
                borderRadius: BorderRadius.circular(s * 0.05),
                border: Border.all(color: LpColors.divider),
              ),
            ),
          ),
          // Platter rim, a little larger than the record.
          Positioned(
            left: s * (0.46 - 0.43),
            top: s * (0.5 - 0.43),
            child: Container(
              width: s * 0.86,
              height: s * 0.86,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: LpColors.surfaceHigh,
                border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
              ),
            ),
          ),
          Positioned(
            left: s * (0.46 - 0.40),
            top: s * (0.5 - 0.40),
            child: widget.heroTag == null ? disc : Hero(tag: widget.heroTag!, child: disc),
          ),
          // Tonearm on top of everything.
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _arm,
                builder: (_, _) => CustomPaint(
                  painter: TonearmPainter(angleDegrees: _arm.value, lifted: !widget.playing),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pivot base, counterweight, arm, headshell and cartridge.
class TonearmPainter extends CustomPainter {
  TonearmPainter({required this.angleDegrees, required this.lifted});

  final double angleDegrees;
  final bool lifted;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final pivot = Offset(s * 0.90, s * 0.12);
    final length = s * 0.66;
    final arm = Paint()
      ..color = const Color(0xFFCFCFCF)
      ..strokeWidth = math.max(2, s * 0.014)
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    // Shadow on the plinth/record: further away when the arm is lifted.
    final shadowShift = Offset(s * (lifted ? 0.03 : 0.012), s * (lifted ? 0.03 : 0.012));
    canvas.save();
    canvas.translate(shadowShift.dx, shadowShift.dy);
    _drawArm(
      canvas,
      pivot,
      length,
      s,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..strokeWidth = arm.strokeWidth
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
      shadow: true,
    );
    canvas.restore();

    // Pivot base.
    canvas.drawCircle(pivot, s * 0.055, Paint()..color = LpColors.surfaceHigh);
    canvas.drawCircle(
      pivot,
      s * 0.055,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.15),
    );
    _drawArm(canvas, pivot, length, s, arm, shadow: false);
    canvas.drawCircle(pivot, s * 0.02, Paint()..color = const Color(0xFF8A8A8A));
  }

  void _drawArm(
    Canvas canvas,
    Offset pivot,
    double length,
    double s,
    Paint paint, {
    required bool shadow,
  }) {
    canvas.save();
    canvas.translate(pivot.dx, pivot.dy);
    canvas.rotate(angleDegrees * math.pi / 180);
    // Counterweight behind the pivot.
    final weight = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(0, -s * 0.07), width: s * 0.05, height: s * 0.06),
      Radius.circular(s * 0.008),
    );
    canvas.drawRRect(weight, Paint()..color = shadow ? paint.color : const Color(0xFF3A3A3A));
    // Straight arm, then the headshell bent towards the record.
    final elbow = Offset(0, length * 0.86);
    final head = elbow + Offset(-length * 0.08, length * 0.12);
    canvas.drawLine(Offset.zero, elbow, paint);
    canvas.drawLine(elbow, head, paint);
    // Cartridge, in the brand red.
    canvas.save();
    canvas.translate(head.dx, head.dy);
    canvas.rotate(math.atan2(head.dy - elbow.dy, head.dx - elbow.dx) - math.pi / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: s * 0.05, height: s * 0.07),
        Radius.circular(s * 0.01),
      ),
      Paint()..color = shadow ? paint.color : LpColors.accentBright,
    );
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(TonearmPainter old) =>
      old.angleDegrees != angleDegrees || old.lifted != lifted;
}
