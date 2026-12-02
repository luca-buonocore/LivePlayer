import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/db/database.dart';
import '../features/player/player_controller.dart';
import 'dialogs.dart';
import 'like_button.dart';
import 'lp_icons.dart';
import 'playing_bars.dart';
import 'vinyl_disc.dart';

class SongTile extends ConsumerWidget {
  const SongTile({
    super.key,
    required this.song,
    this.onTap,
    this.onMore,
    this.trailing,
    this.leading,
    this.subtitleText,
    this.swipeActions = true,
  });

  /// Swipe right to add to the queue, left to like (or unlike).
  final bool swipeActions;

  final Song song;
  final VoidCallback? onTap;
  final VoidCallback? onMore;
  final Widget? trailing;

  /// Replaces the record (e.g. the track number inside an album).
  final Widget? leading;

  /// Replaces "artist · duration".
  final String? subtitleText;

  static const _disc = 44.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCurrent = ref.watch(
      playerControllerProvider.select((q) => q.current?.item.id == song.id),
    );
    final playing = isCurrent && (ref.watch(playerStateProvider).value?.playing ?? false);
    final tile = ListTile(
      onTap: onTap,
      onLongPress: onMore,
      // Rows close together, like the tracks on the back of a sleeve.
      visualDensity: const VisualDensity(vertical: -4),
      minVerticalPadding: 4,
      // A small record (the album cover is its label), spinning while it
      // plays. In an album the track number becomes a "now playing" mark.
      leading: leading == null
          ? VinylDisc(song: song, size: _disc, spinning: playing)
          : isCurrent
          ? SizedBox(
              width: 32,
              child: Center(child: PlayingBars(playing: playing, size: 18)),
            )
          : leading,
      title: Text(
        song.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: isCurrent ? LpColors.accentBright : LpColors.textPrimary,
        ),
      ),
      subtitle: Text(
        subtitleText ?? '${song.artist} · ${formatDurationMs(song.durationMs)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing:
          trailing ??
          (onMore == null
              ? null
              : IconButton(icon: const Icon(Icons.more_vert_outlined), onPressed: onMore)),
    );
    if (!swipeActions) return tile;
    final liked = song.likedAt != null;
    return Dismissible(
      key: ValueKey('swipe-${song.id}'),
      dismissThresholds: const {DismissDirection.startToEnd: 0.3, DismissDirection.endToStart: 0.3},
      background: const _SwipeBackground(
        alignment: Alignment.centerLeft,
        color: Color(0xFF2E7D32),
        icon: LpIcon(LpGlyph.queue, color: Colors.white),
        label: 'In coda',
      ),
      secondaryBackground: _SwipeBackground(
        alignment: Alignment.centerRight,
        color: LpColors.accent,
        icon: LpIcon(liked ? LpGlyph.like : LpGlyph.liked, color: Colors.white),
        label: liked ? 'Togli mi piace' : 'Mi piace',
      ),
      // The row springs back: the swipe is an action, not a removal.
      confirmDismiss: (direction) async {
        unawaited(HapticFeedback.lightImpact());
        if (direction == DismissDirection.startToEnd) {
          await ref.read(playerControllerProvider.notifier).addToQueue(song);
          if (context.mounted) showSnack(context, 'Aggiunto alla coda');
        } else {
          await toggleLike(ref, song.id, liked: liked);
        }
        return false;
      },
      child: tile,
    );
  }
}

class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({
    required this.alignment,
    required this.color,
    required this.icon,
    required this.label,
  });

  final Alignment alignment;
  final Color color;
  final Widget icon;
  final String label;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: color,
    child: Align(
      alignment: alignment,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    ),
  );
}
