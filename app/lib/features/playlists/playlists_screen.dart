import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/layout.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../data/repositories/playlists_repository.dart';
import '../../providers.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/lp_logo.dart';
import 'liked_songs_screen.dart';
import 'playlist_cover.dart';
import 'playlist_detail_screen.dart';
import '../../widgets/lp_sheet.dart';

class PlaylistsScreen extends ConsumerWidget {
  const PlaylistsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const LpTitle('Playlist'),
        actions: [
          IconButton(
            tooltip: 'Nuova playlist',
            icon: const Icon(Icons.add_outlined),
            onPressed: () => createPlaylist(context, ref),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: playlists.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Errore: $e')),
        data: (list) {
          final liked = ref.watch(likedSongsProvider).length;
          // Always there once something has a like, above the playlists.
          final likedTile = ListTile(
            leading: const LikedSongsCover(size: 48),
            title: const Text(
              likedSongsTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(liked == 1 ? '1 brano' : '$liked brani'),
            onTap: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const LikedSongsScreen())),
          );
          if (list.isEmpty && liked > 0) {
            return ListView(children: [likedTile]);
          }
          if (list.isEmpty) {
            return EmptyState(
              icon: Icons.queue_music_outlined,
              title: LpStrings.emptyPlaylists,
              action: FilledButton.icon(
                onPressed: () => createPlaylist(context, ref),
                icon: const Icon(Icons.add_outlined),
                label: const Text('Crea playlist'),
              ),
            );
          }
          final first = liked > 0 ? 1 : 0;
          void open(PlaylistSummary s) => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PlaylistDetailScreen(playlistId: s.playlist.id),
            ),
          );
          PopupMenuButton<String> menu(PlaylistSummary summary) => PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_outlined),
            onSelected: (value) => switch (value) {
              'rename' => renamePlaylist(context, ref, summary.playlist),
              'cover' => pickPlaylistCover(context, ref, summary.playlist),
              'nocover' => removePlaylistCover(ref, summary.playlist),
              _ => deletePlaylist(context, ref, summary.playlist),
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'rename', child: Text('Rinomina')),
              const PopupMenuItem(value: 'cover', child: Text('Cambia foto')),
              if (summary.playlist.coverPath != null)
                const PopupMenuItem(value: 'nocover', child: Text('Rimuovi foto')),
              const PopupMenuItem(value: 'delete', child: Text('Elimina')),
            ],
          );
          String count(int n) => n == 1 ? '1 brano' : '$n brani';
          // A computer window: a grid of covers, like a record shelf.
          if (isWideLayout(context)) {
            return GridView.extent(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              maxCrossAxisExtent: 220,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              childAspectRatio: 0.78,
              children: [
                if (liked > 0)
                  _PlaylistCard(
                    cover: (size) => LikedSongsCover(size: size),
                    title: likedSongsTitle,
                    subtitle: count(liked),
                    onTap: () => Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => const LikedSongsScreen())),
                  ),
                for (final summary in list)
                  _PlaylistCard(
                    cover: (size) => PlaylistCover(
                      playlist: summary.playlist,
                      size: size,
                      radius: LpRadius.card,
                    ),
                    title: summary.playlist.name,
                    subtitle: count(summary.songCount),
                    menu: menu(summary),
                    onTap: () => open(summary),
                    onLongPress: () => showPlaylistActions(context, ref, summary),
                  ),
              ],
            );
          }
          return ListView.builder(
            itemCount: list.length + first,
            itemBuilder: (context, index) {
              if (index < first) return likedTile;
              final summary = list[index - first];
              return ListTile(
                leading: PlaylistCover(playlist: summary.playlist, size: 48),
                title: Text(
                  summary.playlist.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(count(summary.songCount)),
                trailing: menu(summary),
                onTap: () => open(summary),
                onLongPress: () => showPlaylistActions(context, ref, summary),
              );
            },
          );
        },
      ),
    );
  }
}

/// A playlist in the grid of a computer window: its cover, the name and the
/// number of songs, with its menu next to the name.
class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({
    required this.cover,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.menu,
    this.onLongPress,
  });

  final Widget Function(double size) cover;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Widget? menu;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(LpRadius.card),
    onTap: onTap,
    onLongPress: onLongPress,
    onSecondaryTap: onLongPress,
    child: Padding(
      padding: const EdgeInsets.all(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(builder: (context, c) => cover(c.maxWidth)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      style: const TextStyle(fontSize: 13, color: LpColors.textSecondary),
                    ),
                  ],
                ),
              ),
              ?menu,
            ],
          ),
        ],
      ),
    ),
  );
}

/// The playlist menu, for a long press (or a right click) on the playlist.
Future<void> showPlaylistActions(BuildContext context, WidgetRef ref, PlaylistSummary summary) {
  final playlist = summary.playlist;
  return showLpActions(
    context,
    cover: (size) => PlaylistCover(playlist: playlist, size: size),
    title: playlist.name,
    subtitle: summary.songCount == 1 ? '1 brano' : '${summary.songCount} brani',
    primary: [
      LpAction(
        icon: const Icon(Icons.edit_outlined),
        label: 'Rinomina',
        onTap: () => renamePlaylist(context, ref, playlist),
      ),
      LpAction(
        icon: const Icon(Icons.image_outlined),
        label: 'Cambia foto',
        onTap: () => pickPlaylistCover(context, ref, playlist),
      ),
    ],
    actions: [
      if (playlist.coverPath != null)
        LpAction(
          icon: const Icon(Icons.hide_image_outlined),
          label: 'Rimuovi foto',
          onTap: () => removePlaylistCover(ref, playlist),
        ),
      LpAction(
        icon: const Icon(Icons.delete_outline),
        label: 'Elimina',
        danger: true,
        onTap: () => deletePlaylist(context, ref, playlist),
      ),
    ],
  );
}

Future<void> createPlaylist(BuildContext context, WidgetRef ref) async {
  final name = await showTextInputDialog(
    context,
    title: 'Nuova playlist',
    hint: 'Nome',
    confirmLabel: 'Crea',
  );
  if (name == null) return;
  await ref.read(playlistsRepositoryProvider).create(name);
  if (context.mounted) showSnack(context, LpStrings.playlistCreated);
}

Future<void> renamePlaylist(BuildContext context, WidgetRef ref, Playlist playlist) async {
  final name = await showTextInputDialog(
    context,
    title: 'Rinomina playlist',
    initialValue: playlist.name,
  );
  if (name == null || name == playlist.name) return;
  await ref.read(playlistsRepositoryProvider).rename(playlist.id, name);
}

/// Returns true if the playlist was deleted.
Future<bool> deletePlaylist(BuildContext context, WidgetRef ref, Playlist playlist) async {
  final ok = await showConfirmDialog(
    context,
    title: 'Eliminare la playlist?',
    message: '"${playlist.name}" verrà eliminata. I brani restano nella libreria.',
  );
  if (!ok) return false;
  await ref.read(playlistsRepositoryProvider).delete(playlist.id);
  deleteCoverFile(ref, playlist.coverPath);
  return true;
}
