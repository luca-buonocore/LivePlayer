import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/lp_logo.dart';
import '../../widgets/song_actions.dart';
import '../downloads/downloads_screen.dart';
import '../player/player_controller.dart';
import '../settings/settings_screen.dart';
import 'album_screen.dart';
import 'library_logic.dart';

/// The library as a grid of albums (a long flat song list does not scale;
/// single songs are found with Search). Songs without an album are grouped
/// in a "Brani singoli" card at the end.
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs = ref.watch(songsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const LpTitle('Libreria'),
        actions: [
          IconButton(
            tooltip: 'Importa file audio',
            icon: const Icon(Icons.file_upload_outlined),
            onPressed: () => importAudioFiles(context, ref),
          ),
          const DownloadsButton(),
          IconButton(
            tooltip: 'Impostazioni',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: songs.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Errore: $e')),
        data: (list) => list.isEmpty ? _empty(context, ref) : _grid(context, ref, list),
      ),
    );
  }

  Widget _empty(BuildContext context, WidgetRef ref) => EmptyState(
    iconWidget: const LpLogo(size: 72),
    title: LpStrings.emptyLibraryTitle,
    body: 'Cerca un brano o un album per scaricarlo.',
    action: OutlinedButton.icon(
      onPressed: () => importAudioFiles(context, ref),
      icon: const Icon(Icons.file_upload_outlined),
      label: const Text('Importa un file audio'),
    ),
  );

  Widget _grid(BuildContext context, WidgetRef ref, List<Song> songs) {
    final albums = groupAlbums(songs);
    final loose = looseSongs(songs);
    final groups = [...albums, ?loose];
    final player = ref.read(playerControllerProvider.notifier);
    final ordered = sortSongs(songs, SongSort.recent);

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: _PlayAllBar(
            albums: albums.length,
            songs: songs.length,
            onPlay: () => player.playSongs(ordered, shuffle: false),
            onShuffle: () => player.playSongs(
              ordered,
              startIndex: DateTime.now().microsecond % ordered.length,
              shuffle: true,
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 220,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              childAspectRatio: 0.78,
            ),
            itemCount: groups.length,
            itemBuilder: (context, i) => _AlbumCard(album: groups[i]),
          ),
        ),
      ],
    );
  }
}

class _AlbumCard extends ConsumerWidget {
  const _AlbumCard({required this.album});
  final AlbumGroup album;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return InkWell(
      borderRadius: BorderRadius.circular(LpRadius.card),
      // Long press (or right click on PC): album actions.
      onLongPress: () => _showActions(context, ref),
      onSecondaryTap: () => _showActions(context, ref),
      onTap: () =>
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => AlbumScreen(albumKey: album.key))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, c) => album.isLoose
                ? _LooseCover(size: c.maxWidth)
                : CoverArt(song: album.coverSong, size: c.maxWidth, radius: LpRadius.card),
          ),
          const SizedBox(height: 8),
          Text(
            album.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(
            album.isLoose
                ? '${album.songs.length} brani'
                : [album.artist, if (album.year != null) '${album.year}'].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: LpColors.textSecondary, fontSize: 13),
          ),
        ],
      ),
    );
  }

  void _showActions(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerControllerProvider.notifier);
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.play_arrow_outlined),
              title: const Text('Riproduci'),
              onTap: () {
                Navigator.of(sheet).pop();
                player.playSongs(album.songs, shuffle: false);
              },
            ),
            ListTile(
              leading: const Icon(Icons.shuffle_outlined),
              title: const Text('Riproduci in ordine casuale'),
              onTap: () {
                Navigator.of(sheet).pop();
                player.playSongs(album.songs, shuffle: true);
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_outlined, color: Colors.redAccent),
              title: Text(album.isLoose ? 'Elimina tutti i brani singoli' : 'Elimina album'),
              onTap: () {
                Navigator.of(sheet).pop();
                deleteAlbumWithConfirm(context, ref, album);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _LooseCover extends StatelessWidget {
  const _LooseCover({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: LpColors.surfaceHigh,
      borderRadius: BorderRadius.circular(LpRadius.card),
      border: Border.all(color: LpColors.divider),
    ),
    child: Icon(Icons.music_note_outlined, size: size * 0.35, color: LpColors.textSecondary),
  );
}

class _PlayAllBar extends StatelessWidget {
  const _PlayAllBar({
    required this.albums,
    required this.songs,
    required this.onPlay,
    required this.onShuffle,
  });
  final int albums;
  final int songs;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Row(
        children: [
          Text(
            [
              albums == 1 ? '1 album' : '$albums album',
              songs == 1 ? '1 brano' : '$songs brani',
            ].join(' · '),
            style: const TextStyle(color: LpColors.textSecondary),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Tutto in ordine casuale',
            icon: const Icon(Icons.shuffle_outlined),
            onPressed: onShuffle,
          ),
          IconButton.filled(
            tooltip: 'Riproduci tutto',
            icon: const Icon(Icons.play_arrow_outlined),
            onPressed: onPlay,
          ),
        ],
      ),
    );
  }
}

/// Lets the user pick audio files from the device and copies them into the
/// library. Useful to test the player without the server.
Future<void> importAudioFiles(BuildContext context, WidgetRef ref) async {
  final List<PlatformFile> files;
  try {
    files = await FilePicker.pickFiles(dialogTitle: 'Importa file audio', type: FileType.audio);
  } catch (e) {
    if (context.mounted) showSnack(context, 'Impossibile aprire i file: $e');
    return;
  }
  if (files.isEmpty) return;

  final service = ref.read(libraryServiceProvider);
  var imported = 0;
  for (final file in files) {
    final path = file.path;
    if (path == null) continue;
    try {
      await service.importFile(path, displayName: file.name);
      imported++;
    } catch (e) {
      debugPrint('Import failed for ${file.name}: $e');
    }
  }
  if (context.mounted) {
    showSnack(
      context,
      imported == files.length
          ? (imported == 1 ? '1 brano importato' : '$imported brani importati')
          : '$imported di ${files.length} file importati',
    );
  }
}
