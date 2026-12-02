import '../../widgets/sleeve.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/lp_logo.dart';
import '../downloads/downloads_screen.dart';
import '../player/player_controller.dart';
import '../settings/settings_screen.dart';
import 'album_actions.dart';
import 'album_crate.dart';
import 'album_screen.dart';
import 'library_logic.dart';
import '../../widgets/lp_icons.dart';

/// The library as a stack of records to flip through (a long flat song list
/// does not scale; single songs are found with Search). Songs without an
/// album are grouped in a "Brani singoli" record at the end.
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
            icon: const LpIcon(LpGlyph.upload),
            onPressed: () => importAudioFiles(context, ref),
          ),
          const DownloadsButton(),
          IconButton(
            tooltip: 'Impostazioni',
            icon: const LpIcon(LpGlyph.settings),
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
        data: (list) => list.isEmpty ? _empty(context, ref) : _records(context, ref, list),
      ),
    );
  }

  Widget _empty(BuildContext context, WidgetRef ref) => EmptyState(
    iconWidget: const LpLogo(size: 72),
    title: LpStrings.emptyLibraryTitle,
    body: 'Cerca un brano o un album per scaricarlo.',
    action: OutlinedButton.icon(
      onPressed: () => importAudioFiles(context, ref),
      icon: const LpIcon(LpGlyph.upload),
      label: const Text('Importa un file audio'),
    ),
  );

  Widget _records(BuildContext context, WidgetRef ref, List<Song> songs) {
    final albums = groupAlbums(songs);
    final loose = looseSongs(songs);
    final groups = [...albums, ?loose];
    final player = ref.read(playerControllerProvider.notifier);
    final ordered = sortSongs(songs, SongSort.recent);

    return Column(
      children: [
        _PlayAllBar(
          albums: albums.length,
          songs: songs.length,
          onPlay: () => player.playSongs(ordered, shuffle: false),
          onShuffle: () => player.playSongs(
            ordered,
            startIndex: DateTime.now().microsecond % ordered.length,
            shuffle: true,
          ),
        ),
        Expanded(
          child: AlbumCrate(
            albums: groups,
            onOpen: (album) =>
                Navigator.of(context).push(albumRoute(AlbumScreen(albumKey: album.key))),
            onActions: (album) => showAlbumActions(context, ref, album),
          ),
        ),
      ],
    );
  }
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
            icon: const LpIcon(LpGlyph.shuffle),
            onPressed: onShuffle,
          ),
          IconButton(
            tooltip: 'Riproduci tutto',
            iconSize: 48,
            icon: const LpIcon(LpGlyph.play),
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
