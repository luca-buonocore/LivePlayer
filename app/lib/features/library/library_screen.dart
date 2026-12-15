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
import 'album_titles.dart';
import 'library_logic.dart';
import 'library_view.dart';
import '../../core/layout.dart';
import '../../widgets/song_actions.dart';
import '../../widgets/song_tile.dart';
import '../../widgets/lp_icons.dart';
import '../../widgets/lp_sheet.dart';
import '../usage/usage.dart';

/// The library in two tabs: the albums, as a stack of records to flip
/// through (in a wide window, their names by the cover), and the singles (songs without an album, catalog singles) as a
/// list, like a playlist. Each can be sorted.
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs = ref.watch(songsProvider);
    return Scaffold(
      appBar: AppBar(
        // The tabs are the page title (the bar below says "Libreria").
        title: isWideLayout(context) && (songs.value?.isNotEmpty ?? false)
            ? Row(
                children: [
                  const _TitleTabs(),
                  const SizedBox(width: 14),
                  Expanded(child: _tools(ref, songs.value!)),
                ],
              )
            : const _TitleTabs(),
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

  /// How much there is, its order, and the buttons to play it all.
  Widget _tools(WidgetRef ref, List<Song> songs) {
    final view = ref.watch(libraryViewProvider);
    final viewCtl = ref.read(libraryViewProvider.notifier);
    final parts = LibraryParts(songs);
    final player = ref.read(playerControllerProvider.notifier);
    final singlesTab = view.tab == LibraryTab.singles;
    final albums = sortAlbums(parts.albums, view.albumSort);
    final singles = sortSongs(parts.singles, view.singleSort);
    // Play all: the albums in the order shown, or the singles.
    final ordered = singlesTab ? singles : [for (final a in albums) ...a.songs];

    final sortMenu = singlesTab
        ? _SortButton<SongSort>(
            options: const [
              _SortOption(
                SongSort.recent,
                'Aggiunti di recente',
                'Recenti',
                Icons.schedule_outlined,
              ),
              _SortOption(SongSort.title, 'Titolo', 'Titolo', Icons.sort_by_alpha_outlined),
              _SortOption(SongSort.artist, 'Artista', 'Artista', Icons.mic_none_outlined),
            ],
            selected: view.singleSort,
            onSelected: viewCtl.setSingleSort,
          )
        : _SortButton<AlbumSort>(
            options: const [
              _SortOption(
                AlbumSort.recent,
                'Aggiunti di recente',
                'Recenti',
                Icons.schedule_outlined,
              ),
              _SortOption(AlbumSort.name, 'Titolo', 'Titolo', Icons.sort_by_alpha_outlined),
              _SortOption(AlbumSort.artist, 'Artista', 'Artista', Icons.mic_none_outlined),
              _SortOption(AlbumSort.year, 'Anno di uscita', 'Anno', Icons.calendar_today_outlined),
            ],
            selected: view.albumSort,
            onSelected: viewCtl.setAlbumSort,
          );

    return _PlayAllBar(
      summary: singlesTab
          ? (singles.length == 1 ? '1 singolo' : '${singles.length} singoli')
          : [
              albums.length == 1 ? '1 album' : '${albums.length} album',
              songs.length == 1 ? '1 brano' : '${songs.length} brani',
            ].join(' · '),
      sort: sortMenu,
      onPlay: ordered.isEmpty ? null : () => player.playSongs(ordered, shuffle: false),
      onShuffle: ordered.isEmpty
          ? null
          : () => player.playSongs(
              ordered,
              startIndex: DateTime.now().microsecond % ordered.length,
              shuffle: true,
            ),
    );
  }

  Widget _records(BuildContext context, WidgetRef ref, List<Song> songs) {
    final view = ref.watch(libraryViewProvider);
    final parts = LibraryParts(songs);
    final player = ref.read(playerControllerProvider.notifier);
    final singlesTab = view.tab == LibraryTab.singles;
    final albums = sortAlbums(parts.albums, view.albumSort);
    final singles = sortSongs(parts.singles, view.singleSort);
    void open(AlbumGroup album) {
      ref.read(usageProvider).albumOpened(AlbumFrom.library);
      Navigator.of(context).push(albumRoute(AlbumScreen(albumKey: album.key)));
    }

    return Column(
      children: [
        // In a wide window they are up in the app bar.
        if (!isWideLayout(context)) _tools(ref, songs),
        Expanded(
          child: singlesTab
              ? (singles.isEmpty
                    ? const EmptyState(
                        iconWidget: LpIcon(
                          LpGlyph.library,
                          size: 72,
                          color: LpColors.textSecondary,
                        ),
                        title: 'Nessun singolo',
                        body: 'I brani scaricati da soli, fuori da un album, finiscono qui.',
                      )
                    : ReadableWidth(
                        child: ListView.builder(
                          padding: const EdgeInsets.only(bottom: 16),
                          itemCount: singles.length,
                          itemBuilder: (context, i) => SongTile(
                            song: singles[i],
                            onTap: () => player.playSongs(singles, startIndex: i),
                            onMore: () => showSongActions(context, ref, singles[i]),
                          ),
                        ),
                      ))
              : albums.isEmpty
              ? const EmptyState(
                  iconWidget: LpIcon(LpGlyph.library, size: 72, color: LpColors.textSecondary),
                  title: 'Nessun album',
                  body: 'Gli album scaricati finiscono qui.',
                )
              // A new order starts again from the first one.
              : AlbumTitles.fits(context)
              ? AlbumTitles(
                  key: ValueKey(view.albumSort),
                  albums: albums,
                  onOpen: open,
                  onActions: (album) => showAlbumActions(context, ref, album),
                  playButton: _PlayAlbum.new,
                )
              : AlbumCrate(
                  key: ValueKey(view.albumSort),
                  albums: albums,
                  onOpen: open,
                  onActions: (album) => showAlbumActions(context, ref, album),
                ),
        ),
      ],
    );
  }
}

/// Plays the album in front, or stops it when it is the one playing.
class _PlayAlbum extends ConsumerWidget {
  const _PlayAlbum(this.album);

  final AlbumGroup album;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerControllerProvider.notifier);
    final current = ref.watch(playerControllerProvider.select((q) => q.current?.item.id));
    final mine = album.songs.any((s) => s.id == current);
    final playing = mine && (ref.watch(playerStateProvider).value?.playing ?? false);
    return IconButton(
      tooltip: playing ? 'Pausa' : 'Riproduci album',
      iconSize: 48,
      icon: LpIcon(playing ? LpGlyph.pause : LpGlyph.play),
      onPressed: () => mine ? player.togglePlay() : player.playSongs(album.songs, shuffle: false),
    );
  }
}

/// "Album" and "Singoli" as the page title: the one shown in full white with
/// the red line under it, the other dimmed; tap it to switch.
class _TitleTabs extends ConsumerWidget {
  const _TitleTabs();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(libraryViewProvider.select((v) => v.tab));
    final ctl = ref.read(libraryViewProvider.notifier);
    Widget item(LibraryTab value, String label) {
      final on = tab == value;
      return Semantics(
        selected: on,
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => ctl.setTab(value),
          child: Padding(
            padding: const EdgeInsets.only(right: 18, top: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 180),
                  style: TextStyle(
                    fontFamily: LpFonts.display,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                    color: on
                        ? LpColors.textPrimary
                        : LpColors.textSecondary.withValues(alpha: 0.45),
                  ),
                  child: Text(label),
                ),
                const SizedBox(height: 3),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: 3,
                  width: on ? 40 : 0,
                  decoration: BoxDecoration(color: LpColors.accentBright),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Shrinks on narrow phones, where the bar's actions leave less room.
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [item(LibraryTab.albums, 'Album'), item(LibraryTab.singles, 'Singoli')],
      ),
    );
  }
}

class _SortOption<T> {
  const _SortOption(this.value, this.label, this.short, this.icon);
  final T value;
  final String label;

  /// On the button.
  final String short;
  final IconData icon;
}

/// The order of a list: a box with the current order, opening a sheet.
class _SortButton<T> extends StatelessWidget {
  const _SortButton({required this.options, required this.selected, required this.onSelected});

  final List<_SortOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final current = options.firstWhere((o) => o.value == selected, orElse: () => options.first);
    return Tooltip(
      message: 'Ordina: ${current.label}',
      child: InkWell(
        onTap: () => _sheet(context),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(border: Border.all(color: LpColors.divider)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.swap_vert_outlined, size: 18),
              const SizedBox(width: 6),
              Text(
                current.short,
                style: const TextStyle(
                  fontFamily: LpFonts.body,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _sheet(BuildContext context) => showLpSheet<void>(
    context: context,
    title: 'Ordina per',
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // On a computer the box has the title already.
            if (!isWideLayout(context))
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Text(
                  'ORDINA PER',
                  style: TextStyle(
                    fontFamily: LpFonts.label,
                    fontSize: 12,
                    letterSpacing: 1.4,
                    fontWeight: FontWeight.w700,
                    color: LpColors.textSecondary,
                  ),
                ),
              ),
            for (final o in options)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: Icon(
                  o.icon,
                  color: o.value == selected ? LpColors.accentBright : LpColors.textSecondary,
                ),
                title: Text(
                  o.label,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: o.value == selected ? LpColors.accentBright : LpColors.textPrimary,
                  ),
                ),
                // The chosen one: a small record.
                trailing: o.value == selected ? const _RecordDot() : null,
                onTap: () {
                  Navigator.pop(sheet);
                  onSelected(o.value);
                },
              ),
          ],
        ),
      ),
    ),
  );
}

/// The chosen order: a small red record.
class _RecordDot extends StatelessWidget {
  const _RecordDot();

  @override
  Widget build(BuildContext context) => Container(
    width: 14,
    height: 14,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: LpColors.accentBright, width: 4),
    ),
  );
}

class _PlayAllBar extends StatelessWidget {
  const _PlayAllBar({
    required this.summary,
    required this.sort,
    required this.onPlay,
    required this.onShuffle,
  });
  final String summary;
  final Widget sort;
  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;

  @override
  Widget build(BuildContext context) {
    final count = Text(
      summary,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontFamily: LpFonts.body,
        fontSize: 14,
        fontWeight: FontWeight.w400,
        letterSpacing: 0,
        color: LpColors.textSecondary,
      ),
    );
    // In a wide window the order sits by the count, not across the screen.
    final wide = isWideLayout(context);
    return Padding(
      padding: wide ? EdgeInsets.zero : const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Row(
        children: [
          if (wide) ...[
            Expanded(
              child: Row(
                children: [
                  Flexible(child: count),
                  const SizedBox(width: 16),
                  sort,
                ],
              ),
            ),
          ] else ...[
            Expanded(child: count),
            sort,
          ],
          IconButton(
            tooltip: 'Tutto in ordine casuale',
            icon: const LpIcon(LpGlyph.shuffle),
            onPressed: onShuffle,
          ),
          IconButton(
            tooltip: 'Riproduci tutto',
            iconSize: wide ? null : 48,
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
