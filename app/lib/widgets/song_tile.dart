import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/db/database.dart';
import '../features/player/player_controller.dart';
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
  });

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
    return ListTile(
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
          ? const SizedBox(
              width: 32,
              child: Icon(
                Icons.graphic_eq_outlined,
                color: LpColors.accentBright,
                size: 20,
                semanticLabel: 'In riproduzione',
              ),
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
  }
}
