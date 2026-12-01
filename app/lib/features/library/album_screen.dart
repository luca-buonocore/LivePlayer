import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../providers.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/cover_color.dart';
import '../../widgets/cover_viewer.dart';
import '../../widgets/song_actions.dart';
import '../../widgets/song_tile.dart';
import '../../data/remote/remote_models.dart';
import '../player/player_controller.dart';
import '../search/remote_album_screen.dart';
import 'library_logic.dart';

/// One album of the library, songs in track order.
class AlbumScreen extends ConsumerWidget {
  const AlbumScreen({super.key, required this.albumKey});
  final String albumKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs = ref.watch(songsProvider).value ?? const [];
    final album = findAlbum(songs, albumKey);
    if (album == null) {
      // Last song deleted or album renamed: nothing left to show.
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Album vuoto.')),
      );
    }
    final player = ref.read(playerControllerProvider.notifier);
    final list = album.songs;
    final minutes = (album.totalDurationMs / 60000).round();
    final coverPath = album.coverSong.coverPath;
    final tint = coverPath == null ? null : ref.watch(coverColorProvider(coverPath)).value;

    return TintedBackground(
      color: tint,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          actions: [
            PopupMenuButton<String>(
              tooltip: 'Altro',
              icon: const Icon(Icons.more_vert_outlined),
              onSelected: (_) async {
                if (await deleteAlbumWithConfirm(context, ref, album) && context.mounted) {
                  Navigator.of(context).maybePop();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'delete',
                  child: Text(album.isLoose ? 'Elimina tutti i brani singoli' : 'Elimina album'),
                ),
              ],
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            Center(
              child: LayoutBuilder(
                builder: (context, c) => GestureDetector(
                  onTap: album.isLoose
                      ? null
                      : () => openCoverViewer(
                          context,
                          heroTag: 'cover-$albumKey',
                          builder: (side) => CoverArt(song: album.coverSong, size: side, radius: 0),
                        ),
                  child: MouseRegion(
                    cursor: album.isLoose ? MouseCursor.defer : SystemMouseCursors.zoomIn,
                    child: Hero(
                      tag: 'cover-$albumKey',
                      child: CoverArt(
                        song: album.coverSong,
                        size: (c.maxWidth * 0.62).clamp(140.0, 280.0),
                        radius: LpRadius.card,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Column(
                children: [
                  Text(
                    album.name,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  if (!album.isLoose)
                    Text(
                      album.artist,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: LpColors.accentBright,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (album.year != null) '${album.year}',
                      list.length == 1 ? '1 brano' : '${list.length} brani',
                      if (minutes > 0) '$minutes min',
                    ].join(' · '),
                    style: const TextStyle(color: LpColors.textSecondary),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () => player.playSongs(list, shuffle: false),
                    icon: const Icon(Icons.play_arrow_outlined),
                    label: const Text('Riproduci'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: () => player.playSongs(
                      list,
                      startIndex: DateTime.now().microsecond % list.length,
                      shuffle: true,
                    ),
                    icon: const Icon(Icons.shuffle_outlined),
                    label: const Text('Casuale'),
                  ),
                ],
              ),
            ),
            if (catalogAlbumId(albumKey) case final albumId?)
              Center(
                child: TextButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => RemoteAlbumScreen(
                        summary: AlbumSummary(
                          albumId: albumId,
                          name: album.name,
                          artist: album.artist,
                          trackCount: 0, // known once loaded
                          year: album.year,
                        ),
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.cloud_download_outlined),
                  label: const Text('Album completo: scarica gli altri brani'),
                ),
              ),
            for (var i = 0; i < list.length; i++)
              SongTile(
                song: list[i],
                leading: SizedBox(
                  width: 32,
                  child: Text(
                    album.isLoose ? '${i + 1}' : '${list[i].trackNumber ?? i + 1}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: LpColors.textSecondary, fontSize: 15),
                  ),
                ),
                subtitleText: album.isLoose ? null : formatDurationMs(list[i].durationMs),
                onTap: () => player.playSongs(list, startIndex: i),
                onMore: () => showSongActions(context, ref, list[i]),
              ),
          ],
        ),
      ),
    );
  }
}
