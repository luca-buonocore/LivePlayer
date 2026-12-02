import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers.dart';
import 'lp_icons.dart';

/// Whether a song of the library has a like (follows the database, so the
/// player, the lists and the menu agree).
bool isLiked(WidgetRef ref, int songId) =>
    (ref.watch(songsProvider).value ?? const []).any((s) => s.id == songId && s.likedAt != null);

Future<void> toggleLike(WidgetRef ref, int songId, {required bool liked}) {
  HapticFeedback.lightImpact();
  return ref.read(songsRepositoryProvider).setLiked(songId, !liked);
}

/// The heart: outline when not liked, full with the red label when liked.
class LikeButton extends ConsumerWidget {
  const LikeButton({super.key, required this.songId, this.size = 28});

  final int songId;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liked = isLiked(ref, songId);
    return IconButton(
      tooltip: liked ? 'Togli mi piace' : 'Mi piace',
      iconSize: size,
      onPressed: () => toggleLike(ref, songId, liked: liked),
      icon: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
        child: LpIcon(liked ? LpGlyph.liked : LpGlyph.like, key: ValueKey(liked), size: size),
      ),
    );
  }
}
