import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/strings.dart';
import '../../data/db/database.dart';
import '../../data/repositories/playlists_repository.dart';
import '../../providers.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/lp_logo.dart';
import '../../widgets/lp_sheet.dart';
import 'playlist_cover.dart';
import 'playlist_songs.dart';
import 'playlist_shelf.dart';

/// The playlists: one in front, in the colours of its covers, the sleeves
/// of the others at its sides.
class PlaylistsScreen extends ConsumerStatefulWidget {
  const PlaylistsScreen({super.key});

  @override
  ConsumerState<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends ConsumerState<PlaylistsScreen> {
  /// The playlist in front (see [PlaylistRecord.id]); null = the first.
  int? _selected;

  Future<void> _create() async {
    final id = await createPlaylist(context, ref);
    if (id != null && mounted) setState(() => _selected = id);
  }

  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(playlistsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const LpTitle('Playlist'),
        actions: [
          IconButton(
            tooltip: 'Nuova playlist',
            icon: const Icon(Icons.add_outlined),
            onPressed: _create,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: playlists.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Errore: $e')),
        data: (list) {
          final liked = ref.watch(likedSongsProvider.select((s) => s.isNotEmpty));
          // The liked songs come first, once something has a like.
          final records = [
            if (liked) const PlaylistRecord.liked(),
            for (final s in list) PlaylistRecord(s.playlist),
          ];
          if (records.isEmpty) {
            return EmptyState(
              icon: Icons.queue_music_outlined,
              title: LpStrings.emptyPlaylists,
              action: FilledButton.icon(
                onPressed: _create,
                icon: const Icon(Icons.add_outlined),
                label: const Text('Crea playlist'),
              ),
            );
          }
          final found = records.where((r) => r.id == _selected).firstOrNull;
          final record = found ?? records.first;
          // It stays in front when the order of the playlists changes
          // (the last one edited comes first). One just created is not in the
          // list yet: keep waiting for it. Nor are the likes, until the songs
          // are loaded.
          if (ref.read(songsProvider).hasValue) _selected ??= record.id;
          final playlist = record.playlist;
          return PlaylistShelf(
            record: record,
            records: records,
            onSelect: (r) => setState(() => _selected = r.id),
            onActions: (r) =>
                showPlaylistActions(context, ref, list.firstWhere((s) => s.playlist.id == r.id)),
            menu: playlist == null ? null : PlaylistMenu(playlist: playlist),
          );
        },
      ),
    );
  }
}

/// The ⋮ of a playlist.
class PlaylistMenu extends ConsumerWidget {
  const PlaylistMenu({super.key, required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context, WidgetRef ref) => PopupMenuButton<String>(
    icon: const Icon(Icons.more_vert_outlined),
    onSelected: (value) => switch (value) {
      'rename' => renamePlaylist(context, ref, playlist),
      'cover' => pickPlaylistCover(context, ref, playlist),
      'nocover' => removePlaylistCover(ref, playlist),
      _ => deletePlaylist(context, ref, playlist),
    },
    itemBuilder: (_) => [
      const PopupMenuItem(value: 'rename', child: Text('Rinomina')),
      const PopupMenuItem(value: 'cover', child: Text('Cambia foto')),
      if (playlist.coverPath != null)
        const PopupMenuItem(value: 'nocover', child: Text('Rimuovi foto')),
      const PopupMenuItem(value: 'delete', child: Text('Elimina')),
    ],
  );
}

/// The playlist menu, for a long press (or a right click) on the playlist.
Future<void> showPlaylistActions(BuildContext context, WidgetRef ref, PlaylistSummary summary) {
  final playlist = summary.playlist;
  return showLpActions(
    context,
    cover: (size) => PlaylistCover(playlist: playlist, size: size),
    title: playlist.name,
    subtitle: songCountLabel(summary.songCount),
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

/// Asks for a name and creates the playlist; its id, or null if cancelled.
Future<int?> createPlaylist(BuildContext context, WidgetRef ref) async {
  final name = await showTextInputDialog(
    context,
    title: 'Nuova playlist',
    hint: 'Nome',
    confirmLabel: 'Crea',
  );
  if (name == null) return null;
  final id = await ref.read(playlistsRepositoryProvider).create(name);
  if (context.mounted) showSnack(context, LpStrings.playlistCreated);
  return id;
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
