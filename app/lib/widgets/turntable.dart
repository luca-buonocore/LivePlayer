import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import 'cover_art.dart';
import 'vinyl_disc.dart';

/// The player's record: the whole disc, almost as wide as the screen, with
/// its sleeve (the cover) small and a little crooked behind it, bottom right,
/// as if just put down next to it. No turntable around it.
///
/// [width] is the room across; [disc] the diameter of the record (the stage
/// is [heightFactor] times as tall).
class RecordStage extends StatelessWidget {
  const RecordStage({
    super.key,
    required this.song,
    required this.width,
    required this.disc,
    required this.playing,
    this.heroTag,
  });

  final Song? song;
  final double width;
  final double disc;
  final bool playing;
  final Object? heroTag;

  /// The sleeve, as a fraction of the record.
  static const sleeveFraction = 0.46;

  /// The center cover label is slightly larger on the desktop player.
  static const labelFraction = 0.39;

  /// Where the sleeve's centre is, from the record's, in diameters.
  static const sleeveAt = Offset(0.35, 0.36);

  /// How crooked the sleeve lies (radians, anticlockwise).
  static const sleeveTilt = -8 * math.pi / 180;

  /// The stage is a little taller than the record, for the sleeve below.
  static const heightFactor = 1.1;

  /// The record diameter for a stage of [width] with [maxHeight] of room.
  static double discFor(double width, double maxHeight) =>
      math.min(math.min(width * 0.9, maxHeight / heightFactor), 560.0);

  @override
  Widget build(BuildContext context) {
    final height = disc * heightFactor;
    final sleeve = disc * sleeveFraction;
    // The record a little left of the middle, so the sleeve shows on the
    // right; the sleeve never past the screen edge.
    final discCenter = Offset(width / 2 - disc * 0.04, disc / 2);
    final sleeveCenter = Offset(
      math.min(discCenter.dx + disc * sleeveAt.dx, width - 4 - sleeve * 0.55),
      discCenter.dy + disc * sleeveAt.dy,
    );
    // The desktop disc gets a slightly larger circular cover label.
    final record = VinylDisc(
      song: song,
      size: disc,
      spinning: playing,
      labelFraction: labelFraction,
    );
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // The record sits beneath the sleeve, with its shadow.
          Positioned(
            left: discCenter.dx - disc / 2,
            top: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.55),
                    blurRadius: 30,
                    offset: const Offset(8, 6),
                  ),
                ],
              ),
              child: heroTag == null
                  ? record
                  : Hero(
                      tag: heroTag!,
                      // The mini player shows the cover on the whole record:
                      // it shrinks to the label along the flight.
                      flightShuttleBuilder: (_, animation, _, _, _) => AnimatedBuilder(
                        animation: animation,
                        builder: (context, _) => VinylDisc(
                          song: song,
                          size: disc,
                          spinning: playing,
                          labelFraction: lerpDouble(
                            VinylDisc.fullPicture,
                            labelFraction,
                            animation.value,
                          )!,
                        ),
                      ),
                      child: record,
                    ),
            ),
          ),
          // The sleeve sits on top of the record, put down crooked.
          Positioned(
            left: sleeveCenter.dx - sleeve / 2,
            top: sleeveCenter.dy - sleeve / 2,
            child: Transform.rotate(
              angle: sleeveTilt,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: CoverArt(song: song, size: sleeve, radius: 0),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The phone player's record: a big disc, cut by the left edge of the screen,
/// with a small label, and its sleeve put down crooked over it, bottom right,
/// half out of the screen. [caption] (the song title) goes at the bottom,
/// over the record faded into the background so it reads.
class HalfDiscStage extends StatelessWidget {
  const HalfDiscStage({
    super.key,
    required this.song,
    required this.playing,
    required this.caption,
    this.heroTag,
  });

  final Song? song;
  final bool playing;
  final Widget caption;
  final Object? heroTag;

  /// The cover on the record, as a fraction of it.
  static const labelFraction = 0.34;

  /// The record diameter, as a fraction of the screen width (at most).
  static const discWidthFactor = 1.3;

  /// The sleeve, as a fraction of the screen width.
  static const sleeveWidthFactor = 0.56;

  /// How crooked the sleeve lies (radians).
  static const sleeveTilt = -32 * math.pi / 180;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final w = c.maxWidth;
      final h = c.maxHeight;
      final disc = math.min(w * discWidthFactor, h - 8);
      // Far enough right that the whole label shows.
      final center = Offset(disc * labelFraction / 2 + 12, 4 + disc / 2);
      final sleeve = w * sleeveWidthFactor;
      final sleeveCenter = Offset(w * 0.92, center.dy + disc * 0.22);
      final record = VinylDisc(
        song: song,
        size: disc,
        spinning: playing,
        labelFraction: labelFraction,
      );
      // The bottom of the record and sleeve fades out, so the title on it
      // reads; the background shows through, no seam.
      final fade = math.min(h * 0.4, 240.0);
      final fadeFrom = 1 - fade / h;
      return Stack(
        children: [
          Positioned.fill(
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white,
                  Colors.white,
                  Colors.white.withValues(alpha: 0.3),
                  Colors.white.withValues(alpha: 0),
                ],
                stops: [0, fadeFrom, fadeFrom + (1 - fadeFrom) * 0.6, 1],
              ).createShader(rect),
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    left: center.dx - disc / 2,
                    top: center.dy - disc / 2,
                    width: disc,
                    height: disc,
                    child: heroTag == null
                        ? record
                        : Hero(
                            tag: heroTag!,
                            // The mini player shows the cover on the whole record:
                            // it shrinks to the label along the flight.
                            flightShuttleBuilder: (_, animation, _, _, _) => AnimatedBuilder(
                              animation: animation,
                              builder: (context, _) => VinylDisc(
                                song: song,
                                size: disc,
                                spinning: playing,
                                labelFraction: lerpDouble(
                                  VinylDisc.fullPicture,
                                  labelFraction,
                                  animation.value,
                                )!,
                              ),
                            ),
                            child: record,
                          ),
                  ),
                  // The sleeve, over the record's edge.
                  Positioned(
                    left: sleeveCenter.dx - sleeve / 2,
                    top: sleeveCenter.dy - sleeve / 2,
                    child: Transform.rotate(
                      angle: sleeveTilt,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(2),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.55),
                              blurRadius: 18,
                              offset: const Offset(-4, 6),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: CoverArt(song: song, size: sleeve, radius: 0),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(left: 24, right: 24, bottom: 4, child: caption),
        ],
      );
    },
  );
}
