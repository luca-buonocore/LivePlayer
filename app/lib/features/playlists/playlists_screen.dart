import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/strings.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/lp_logo.dart';
import 'playlist_cover.dart';
import 'playlist_detail_screen.dart';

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
          return ListView.builder(
            itemCount: list.length,
            itemBuilder: (context, i) {
              final summary = list[i];
              return ListTile(
                leading: PlaylistCover(playlist: summary.playlist, size: 48),
                title: Text(
                  summary.playlist.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(summary.songCount == 1 ? '1 brano' : '${summary.songCount} brani'),
                trailing: PopupMenuButton<String>(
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
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PlaylistDetailScreen(playlistId: summary.playlist.id),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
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
