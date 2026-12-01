import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/db/database.dart';
import 'cover_art.dart';
import 'lp_logo.dart';

/// A record that spins while the music plays: black vinyl with grooves and
/// the cover as the centre label. It stops where it is on pause (like a
/// real turntable) and resumes from there. The light reflection does not
/// rotate, which is what makes the spin readable.
class VinylDisc extends StatefulWidget {
  const VinylDisc({super.key, required this.song, required this.size, required this.spinning});

  final Song? song;
  final double size;
  final bool spinning;

  @override
  State<VinylDisc> createState() => _VinylDiscState();
}

class _VinylDiscState extends State<VinylDisc> with SingleTickerProviderStateMixin {
  /// One turn every 3.6 s: half of a real 33⅓ rpm, calmer to look at.
  static const _revolution = Duration(milliseconds: 3600);

  late final AnimationController _rotation = AnimationController(
    vsync: this,
    duration: _revolution,
  );

  @override
  void initState() {
    super.initState();
    if (widget.spinning) _rotation.repeat();
  }

  @override
  void didUpdateWidget(VinylDisc old) {
    super.didUpdateWidget(old);
    if (widget.spinning && !_rotation.isAnimating) {
      // Continue from the current angle.
      _rotation.repeat();
    } else if (!widget.spinning && _rotation.isAnimating) {
      _rotation.stop();
    }
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    // The cover is printed on ~90% of the disc; only a thin black rim stays.
    final labelSize = size * 0.9;
    final song = widget.song;
    final hasCover = song?.coverPath != null;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          RotationTransition(
            turns: _rotation,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(size: Size.square(size), painter: _GroovesPainter()),
                ClipOval(
                  child: SizedBox.square(
                    dimension: labelSize,
                    child: hasCover
                        ? FittedBox(
                            fit: BoxFit.cover,
                            child: CoverArt(song: song, size: labelSize, radius: 0),
                          )
                        : ColoredBox(
                            color: LpColors.accent,
                            child: Center(
                              child: LpLogo(size: labelSize * 0.45, color: LpColors.textPrimary),
                            ),
                          ),
                  ),
                ),
                // Grooves pressed into the picture, so it still reads as vinyl.
                IgnorePointer(
                  child: CustomPaint(
                    size: Size.square(labelSize),
                    painter: _PictureGroovesPainter(),
                  ),
                ),
                // Centre ring and spindle hole.
                Container(
                  width: size * 0.12,
                  height: size * 0.12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF111111).withValues(alpha: 0.85),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                  ),
                ),
                Container(
                  width: math.max(4, size * 0.03),
                  height: math.max(4, size * 0.03),
                  decoration: const BoxDecoration(
                    color: LpColors.background,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
          IgnorePointer(
            child: CustomPaint(size: Size.square(size), painter: _SheenPainter()),
          ),
        ],
      ),
    );
  }
}

class _GroovesPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(colors: [Color(0xFF1A1A1A), Color(0xFF0A0A0A)])
            .createShader(Rect.fromCircle(center: c, radius: r)),
    );
    // Grooves between the label and the edge.
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.5, r * 0.004);
    final count = (r / 3).clamp(6, 60).round();
    for (var i = 0; i < count; i++) {
      final gr = r * (0.24 + 0.72 * i / count);
      groove.color = Colors.white.withValues(alpha: i.isEven ? 0.05 : 0.025);
      canvas.drawCircle(c, gr, groove);
    }
    // Lead-in ring and a hint of the brand red at the edge.
    canvas.drawCircle(
      c,
      r * 0.985,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.02
        ..color = LpColors.accent.withValues(alpha: 0.35),
    );
    // A small mark so the rotation is visible even with a plain label.
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r * 0.62),
      -math.pi / 2,
      0.35,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.012
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: 0.10),
    );
  }

  @override
  bool shouldRepaint(_GroovesPainter old) => false;
}

class _PictureGroovesPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.5, r * 0.004);
    final count = (r / 5).clamp(4, 40).round();
    for (var i = 0; i < count; i++) {
      groove.color = Colors.black.withValues(alpha: i.isEven ? 0.12 : 0.06);
      canvas.drawCircle(c, r * (0.16 + 0.84 * i / count), groove);
    }
    // Soft edge where the picture meets the black rim.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.35)],
          stops: const [0.88, 1],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
  }

  @override
  bool shouldRepaint(_PictureGroovesPainter old) => false;
}

class _SheenPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = SweepGradient(
          colors: [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0.09),
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0.06),
            Colors.white.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.08, 0.18, 0.5, 0.58, 0.68],
          transform: const GradientRotation(-math.pi / 3),
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_SheenPainter old) => false;
}
