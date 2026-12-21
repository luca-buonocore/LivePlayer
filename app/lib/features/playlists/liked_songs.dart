import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../widgets/lp_icons.dart';

const likedSongsTitle = 'Brani che ti piacciono';

/// The cover of the liked songs: the full heart with the red label.
class LikedSongsCover extends StatelessWidget {
  const LikedSongsCover({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: Container(
      width: size,
      height: size,
      color: LpColors.surfaceHigh,
      alignment: Alignment.center,
      child: LpIcon(LpGlyph.liked, size: size * 0.55, color: LpColors.textPrimary),
    ),
  );
}
