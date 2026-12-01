import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import 'vinyl_disc.dart';

/// An album sleeve with its record half pulled out to the right. The record
/// slides out when the page opens and spins while the album is playing.
class SleeveWithRecord extends StatelessWidget {
  const SleeveWithRecord({
    super.key,
    required this.song,
    required this.coverSize,
    required this.sleeve,
    this.spinning = false,
  });

  /// Any song of the album (its cover is the record label).
  final Song song;
  final double coverSize;

  /// The sleeve itself (the cover), with its own tap and Hero.
  final Widget sleeve;
  final bool spinning;

  /// How far the record comes out, as a fraction of the cover.
  static const pulledOut = 0.40;

  static double widthFor(double coverSize) => coverSize * (1 + pulledOut);

  @override
  Widget build(BuildContext context) {
    final disc = coverSize * 0.94;
    return SizedBox(
      width: widthFor(coverSize),
      height: coverSize,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 750),
        curve: Curves.easeOutCubic,
        builder: (context, t, child) => Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: (coverSize - disc) / 2 + coverSize * pulledOut * t,
              top: (coverSize - disc) / 2,
              child: VinylDisc(song: song, size: disc, spinning: spinning),
            ),
            Positioned(left: 0, top: 0, child: child!),
          ],
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 18,
                offset: const Offset(6, 6),
              ),
            ],
          ),
          child: sleeve,
        ),
      ),
    );
  }
}
