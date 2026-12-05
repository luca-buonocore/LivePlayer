import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import 'vinyl_disc.dart';

/// The player's record (computer): the whole disc, with the cover on its
/// label, big. No sleeve beside it.
///
/// [width] is the room across; [disc] the diameter of the record.
class RecordStage extends StatelessWidget {
  const RecordStage({
    super.key,
    required this.song,
    required this.width,
    required this.disc,
    required this.playing,
    this.heroTag,
    this.discKey,
    this.wrapDisc,
  });

  final Song? song;
  final double width;
  final double disc;
  final bool playing;
  final Object? heroTag;

  /// On the record itself (to find where it is on screen).
  final Key? discKey;

  /// Around the record (the player: to turn it by hand), given its size.
  final Widget Function(Widget disc, double size)? wrapDisc;

  /// The cover on the label: a little more than on the small records, so on
  /// this big one the black ring does not swallow it.
  static const labelFraction = 0.8;

  /// The stage is as tall as the record.
  static const heightFactor = 1.0;

  /// The record diameter for a stage of [width] with [maxHeight] of room.
  static double discFor(double width, double maxHeight) =>
      math.min(math.min(width * 0.9, maxHeight / heightFactor), 560.0);

  @override
  Widget build(BuildContext context) {
    final record = VinylDisc(
      key: discKey,
      song: song,
      size: disc,
      spinning: playing,
      labelFraction: labelFraction,
    );
    return SizedBox(
      width: width,
      height: disc * heightFactor,
      child: Center(
        child: _wrapped(
          wrapDisc,
          disc,
          DecoratedBox(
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
      ),
    );
  }
}

Widget _wrapped(Widget Function(Widget, double)? wrap, double size, Widget disc) =>
    wrap == null ? disc : wrap(disc, size);
