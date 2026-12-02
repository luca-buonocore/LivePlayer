import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db/database.dart';
import '../features/player/player_controller.dart';
import '../providers.dart';
import 'vinyl_disc.dart';
import 'dialogs.dart';
import 'like_button.dart';
import 'edit_song_dialog.dart';
import '../features/library/library_logic.dart';
import 'lp_icons.dart';
import 'lp_sheet.dart';

/// The actions on a song: a sheet on a phone, a box in the middle on a
/// computer (see [showLpActions]).
///
/// [onRemoveFromPlaylist] adds a "remove from this playlist" entry.
Future<void> showSongActions(
  BuildContext context,
  WidgetRef ref,
  Song song, {
  VoidCallback? onRemoveFromPlaylist,
}) {
  final player = ref.read(playerControllerProvider.notifier);
  final liked = (ref.read(songsProvider).value ?? const <Song>[]).any(
    (s) => s.id == song.id && s.likedAt != null,
  );
  return showLpActions(
    context,
    cover: (size) => VinylDisc(song: song, size: size, spinning: false),
    title: song.title,
    subtitle: [song.artist, if (song.album != null) song.album!].join(' · '),
    primary: [
      LpAction(
        icon: LpIcon(liked ? LpGlyph.liked : LpGlyph.like),
        label: liked ? 'Togli mi piace' : 'Mi piace',
        onTap: () => toggleLike(ref, song.id, liked: liked),
      ),
      LpAction(
        icon: const Icon(Icons.queue_play_next_outlined),
        label: 'Riproduci dopo',
        onTap: () {
          player.playNext(song);
          showSnack(context, 'Verrà riprodotto dopo');
        },
      ),
      LpAction(
        icon: const Icon(Icons.add_to_queue_outlined),
        label: 'Aggiungi in coda',
        onTap: () {
          player.addToQueue(song);
          showSnack(context, 'Aggiunto in coda');
        },
      ),
      LpAction(
        icon: const Icon(Icons.playlist_add_outlined),
        label: 'Aggiungi a playlist',
        onTap: () => showAddToPlaylistSheet(context, ref, song),
      ),
    ],
    actions: [
      LpAction(
        icon: const Icon(Icons.edit_outlined),
        label: 'Modifica info',
        onTap: () => showEditSongDialog(context, ref, song),
      ),
      if (onRemoveFromPlaylist != null)
        LpAction(
          icon: const Icon(Icons.playlist_remove_outlined),
          label: 'Rimuovi da questa playlist',
          onTap: onRemoveFromPlaylist,
        ),
      LpAction(
        icon: const Icon(Icons.delete_outline_outlined),
        label: 'Elimina dalla libreria',
        danger: true,
        onTap: () => deleteSongWithConfirm(context, ref, song),
      ),
    ],
  );
}

Future<void> showAddToPlaylistSheet(BuildContext context, WidgetRef ref, Song song) =>
    showAddSongsToPlaylistSheet(context, ref, [song]);

/// Adds [songs] (one song or a whole album) to a playlist, new or existing.
Future<void> showAddSongsToPlaylistSheet(BuildContext context, WidgetRef ref, List<Song> songs) {
  final repo = ref.read(playlistsRepositoryProvider);
  final ids = [for (final s in songs) s.id];
  final what = songs.length == 1 ? 'Aggiunto' : '${songs.length} brani aggiunti';
  return showLpSheet<void>(
    context: context,
    title: 'Aggiungi a playlist',
    isScrollControlled: true,
    builder: (sheetContext) => Consumer(
      builder: (sheetContext, ref, _) {
        final playlists = ref.watch(playlistsProvider).value ?? const [];
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.6),
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  leading: const Icon(Icons.add_outlined),
                  title: const Text('Nuova playlist'),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    final name = await showTextInputDialog(
                      context,
                      title: 'Nuova playlist',
                      confirmLabel: 'Crea',
                    );
                    if (name == null) return;
                    final id = await repo.create(name);
                    await repo.addSongs(id, ids);
                    if (context.mounted) showSnack(context, '$what a "$name"');
                  },
                ),
                for (final summary in playlists)
                  ListTile(
                    leading: const LpIcon(LpGlyph.playlists),
                    title: Text(summary.playlist.name),
                    subtitle: Text('${summary.songCount} brani'),
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      await repo.addSongs(summary.playlist.id, ids);
                      if (context.mounted) {
                        showSnack(context, '$what a "${summary.playlist.name}"');
                      }
                    },
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// Deletes a whole library album (or all loose songs) after confirmation.
/// Returns true if deleted.
Future<bool> deleteAlbumWithConfirm(BuildContext context, WidgetRef ref, AlbumGroup album) async {
  final count = album.songs.length;
  final songs = count == 1 ? '1 brano' : '$count brani';
  final ok = await showConfirmDialog(
    context,
    title: album.isLoose ? 'Eliminare tutti i brani singoli?' : "Eliminare l'album?",
    message: album.isLoose
        ? '$songs verranno rimossi dalla libreria, da tutte le playlist e dal dispositivo.'
        : '"${album.name}" ($songs) verrà rimosso dalla libreria, da tutte le playlist '
              'e dal dispositivo.',
  );
  if (!ok) return false;
  final player = ref.read(playerControllerProvider.notifier);
  for (final song in album.songs) {
    await player.removeSong(song.id);
  }
  await ref.read(libraryServiceProvider).deleteSongs(album.songs);
  if (context.mounted) {
    showSnack(context, album.isLoose ? 'Brani eliminati' : 'Album eliminato ($songs)');
  }
  return true;
}

Future<void> deleteSongWithConfirm(BuildContext context, WidgetRef ref, Song song) async {
  final ok = await showConfirmDialog(
    context,
    title: 'Eliminare il brano?',
    message:
        '"${song.title}" verrà rimosso dalla libreria, da tutte le playlist '
        'e dal dispositivo.',
  );
  if (!ok) return;
  await ref.read(playerControllerProvider.notifier).removeSong(song.id);
  await ref.read(libraryServiceProvider).deleteSong(song);
  if (context.mounted) showSnack(context, 'Brano eliminato');
}
