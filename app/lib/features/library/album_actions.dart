import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/remote/remote_models.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/song_actions.dart';
import '../player/player_controller.dart';
import '../search/artist_screen.dart';
import '../search/remote_album_screen.dart';
import 'library_logic.dart';
import '../../widgets/lp_icons.dart';

/// Bottom sheet with everything you can do with a library album (also used
/// for the "loose songs" group). Same look as the song actions.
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
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) {
      void close() => Navigator.pop(sheetContext);
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.85),
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                leading: album.isLoose
                    ? const Icon(Icons.music_note_outlined)
                    : CoverArt(song: album.coverSong),
                title: Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  album.isLoose ? count : '${album.artist} · $count',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const LpIcon(LpGlyph.play),
                title: const Text('Riproduci'),
                onTap: () {
                  close();
                  player.playSongs(songs, shuffle: false);
                },
              ),
              ListTile(
                leading: const LpIcon(LpGlyph.shuffle),
                title: const Text('Riproduci in ordine casuale'),
                onTap: () {
                  close();
                  player.playSongs(songs, shuffle: true);
                },
              ),
              ListTile(
                leading: const Icon(Icons.queue_play_next_outlined),
                title: const Text('Riproduci dopo'),
                onTap: () {
                  close();
                  player.playNextAll(songs);
                  showSnack(context, songs.length == 1 ? 'Verrà riprodotto dopo' : '$count dopo');
                },
              ),
              ListTile(
                leading: const Icon(Icons.add_to_queue_outlined),
                title: const Text('Aggiungi in coda'),
                onTap: () {
                  close();
                  player.addAllToQueue(songs);
                  showSnack(context, '$count in coda');
                },
              ),
              ListTile(
                leading: const Icon(Icons.playlist_add_outlined),
                title: const Text('Aggiungi a playlist'),
                onTap: () {
                  close();
                  showAddSongsToPlaylistSheet(context, ref, songs);
                },
              ),
              if (!album.isLoose)
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: const Text("Vai all'artista"),
                  subtitle: Text(album.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () {
                    close();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => ArtistScreen(name: album.artist)),
                    );
                  },
                ),
              if (catalogId != null)
                ListTile(
                  leading: const Icon(Icons.cloud_download_outlined),
                  title: const Text("Scarica il resto dell'album"),
                  onTap: () {
                    close();
                    Navigator.of(context).push(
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
                    );
                  },
                ),
              ListTile(
                leading: const Icon(Icons.delete_outline_outlined, color: Colors.redAccent),
                title: Text(album.isLoose ? 'Elimina tutti i brani singoli' : 'Elimina album'),
                onTap: () async {
                  close();
                  if (await deleteAlbumWithConfirm(context, ref, album)) onDeleted?.call();
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}
