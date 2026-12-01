import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/db/database.dart';
import '../features/player/player_controller.dart';
import 'cover_art.dart';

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

  /// Replaces the cover (e.g. the track number inside an album).
  final Widget? leading;

  /// Replaces "artist · duration".
  final String? subtitleText;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCurrent = ref.watch(
      playerControllerProvider.select((q) => q.current?.item.id == song.id),
    );
    return ListTile(
      onTap: onTap,
      onLongPress: onMore,
      // In an album the track number becomes a "now playing" mark.
      leading: leading == null
          ? CoverArt(song: song, radius: LpRadius.image)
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
