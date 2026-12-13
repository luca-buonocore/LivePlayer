import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/remote/remote_models.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/song_actions.dart';
import '../player/player_controller.dart';
import '../search/artist_screen.dart';
import '../search/remote_album_screen.dart';
import 'album_check_screen.dart';
import 'library_logic.dart';
import '../../widgets/lp_icons.dart';
import '../../widgets/lp_sheet.dart';

/// Everything you can do with a library album (also used for the "loose
/// songs" group): a sheet on a phone, a box in the middle on a computer.
///
/// [onDeleted] runs after the album has been deleted (e.g. to leave its page).
Future<void> showAlbumActions(
  BuildContext context,
  WidgetRef ref,
  AlbumGroup album, {
  VoidCallback? onDeleted,
}) {
  final player = ref.read(playerControllerProvider.notifier);
  final songs = album.songs;
  final count = songs.length == 1 ? '1 brano' : '${songs.length} brani';
  final catalogId = catalogAlbumId(album.key);
  return showLpActions(
    context,
    cover: (size) => album.isLoose
        ? Icon(Icons.music_note_outlined, size: size * 0.6)
        : CoverArt(song: album.coverSong, size: size, radius: 0),
    title: album.name,
    subtitle: [
      if (!album.isLoose) album.artist,
      if (album.year != null) '${album.year}',
      count,
    ].join(' · '),
    primary: [
      LpAction(
        icon: const LpIcon(LpGlyph.play),
        label: 'Riproduci',
        onTap: () => player.playSongs(songs, shuffle: false),
      ),
      LpAction(
        icon: const LpIcon(LpGlyph.shuffle),
        label: 'Casuale',
        onTap: () => player.playSongs(songs, shuffle: true),
      ),
      LpAction(
        icon: const Icon(Icons.add_to_queue_outlined),
        label: 'Aggiungi in coda',
        onTap: () {
          player.addAllToQueue(songs);
          showSnack(context, '$count in coda');
        },
      ),
      LpAction(
        icon: const Icon(Icons.playlist_add_outlined),
        label: 'Aggiungi a playlist',
        onTap: () => showAddSongsToPlaylistSheet(context, ref, songs),
      ),
    ],
    actions: [
      LpAction(
        icon: const Icon(Icons.queue_play_next_outlined),
        label: 'Riproduci dopo',
        onTap: () {
          player.playNextAll(songs);
          showSnack(context, songs.length == 1 ? 'Verrà riprodotto dopo' : '$count dopo');
        },
      ),
      if (!album.isLoose)
        LpAction(
          icon: const Icon(Icons.person_outline),
          label: "Vai all'artista",
          subtitle: album.artist,
          onTap: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => ArtistScreen(name: album.artist))),
        ),
      if (catalogId != null)
        LpAction(
          icon: const Icon(Icons.cloud_download_outlined),
          label: "Scarica il resto dell'album",
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => RemoteAlbumScreen(
                summary: AlbumSummary(
                  albumId: catalogId,
                  name: album.name,
                  artist: album.artist,
                  trackCount: 0, // known once loaded
                  year: album.year,
                ),
              ),
            ),
          ),
        ),
      if (!album.isLoose)
        LpAction(
          icon: const Icon(Icons.fact_check_outlined),
          label: "Controlla l'album",
          subtitle: 'Brani mancanti, doppioni, versioni sbagliate',
          onTap: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => AlbumCheckScreen(only: album.key))),
        ),
      LpAction(
        icon: const Icon(Icons.delete_outline_outlined),
        label: album.isLoose ? 'Elimina tutti i brani singoli' : 'Elimina album',
        danger: true,
        onTap: () async {
          if (await deleteAlbumWithConfirm(context, ref, album)) onDeleted?.call();
        },
      ),
    ],
  );
}
