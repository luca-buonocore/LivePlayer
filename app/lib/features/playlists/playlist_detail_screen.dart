import '../../core/layout.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/list_utils.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../data/repositories/playlists_repository.dart';
import '../../providers.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/song_actions.dart';
import '../../widgets/song_tile.dart';
import '../player/player_controller.dart';
import '../../widgets/cover_color.dart';
import 'playlist_cover.dart';
import 'playlists_screen.dart';
import '../../widgets/lp_icons.dart';

class PlaylistDetailScreen extends ConsumerStatefulWidget {
  const PlaylistDetailScreen({super.key, required this.playlistId});
  final int playlistId;

  @override
  ConsumerState<PlaylistDetailScreen> createState() => _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends ConsumerState<PlaylistDetailScreen> {
  /// Optimistic order shown while a reorder is being written to the database,
  /// so the dragged row does not jump back for a frame.
  List<PlaylistEntry>? _pending;

  @override
  Widget build(BuildContext context) {
    final playlist = ref.watch(playlistProvider(widget.playlistId)).value;
    final entriesAsync = ref.watch(playlistEntriesProvider(widget.playlistId));
    final entries = _pending ?? entriesAsync.value ?? const <PlaylistEntry>[];
    final songs = [for (final e in entries) e.song];

    final coverPath = playlist?.coverPath;
    final tint = coverPath == null ? null : ref.watch(coverColorProvider(coverPath)).value;
    final player = ref.read(playerControllerProvider.notifier);
    return TintedBackground(
      // Without a picture the page keeps the plain background.
      color: tint ?? LpColors.background,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          title: Text(playlist?.name ?? ''),
          actions: [
            if (playlist != null)
              PopupMenuButton<String>(
                onSelected: (value) async {
                  if (value == 'rename') {
                    await renamePlaylist(context, ref, playlist);
                  } else if (value == 'cover') {
                    await pickPlaylistCover(context, ref, playlist);
                  } else if (value == 'nocover') {
                    await removePlaylistCover(ref, playlist);
                  } else if (await deletePlaylist(context, ref, playlist) && context.mounted) {
                    Navigator.of(context).pop();
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'rename', child: Text('Rinomina')),
                  const PopupMenuItem(value: 'cover', child: Text('Cambia foto')),
                  if (playlist.coverPath != null)
                    const PopupMenuItem(value: 'nocover', child: Text('Rimuovi foto')),
                  const PopupMenuItem(value: 'delete', child: Text('Elimina playlist')),
                ],
              ),
          ],
        ),
        body: entriesAsync.isLoading && entries.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : entries.isEmpty
            ? ListView(
                children: [
                  if (playlist != null) _header(playlist),
                  const SizedBox(
                    height: 280,
                    child: EmptyState(
                      icon: Icons.playlist_add_outlined,
                      title: LpStrings.emptyPlaylist,
                      body: 'Dalla libreria: ⋮ → Aggiungi a playlist',
                    ),
                  ),
                ],
              )
            : LayoutBuilder(
                builder: (context, c) {
                  final controls = Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Row(
                      children: [
                        Text(
                          entries.length == 1 ? '1 brano' : '${entries.length} brani',
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Casuale',
                          icon: const LpIcon(LpGlyph.shuffle),
                          onPressed: () => player.playSongs(
                            songs,
                            startIndex: DateTime.now().microsecond % songs.length,
                            shuffle: true,
                            playlistId: widget.playlistId,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Riproduci',
                          iconSize: 48,
                          icon: const LpIcon(LpGlyph.play),
                          onPressed: () => player.playSongs(
                            songs,
                            shuffle: false,
                            playlistId: widget.playlistId,
                          ),
                        ),
                      ],
                    ),
                  );
                  Widget list({Widget? header}) => ReorderableListView.builder(
                    header: header,
                    buildDefaultDragHandles: false,
                    itemCount: entries.length,
                    onReorderItem: (oldIndex, newIndex) => _reorder(entries, oldIndex, newIndex),
                    itemBuilder: (context, i) {
                      final entry = entries[i];
                      return SongTile(
                        key: ValueKey(entry.entryId),
                        song: entry.song,
                        onTap: () =>
                            player.playSongs(songs, startIndex: i, playlistId: widget.playlistId),
                        onMore: () => showSongActions(
                          context,
                          ref,
                          entry.song,
                          onRemoveFromPlaylist: () =>
                              ref.read(playlistsRepositoryProvider).removeEntry(entry.entryId),
                        ),
                        trailing: ReorderableDragStartListener(
                          index: i,
                          child: const Padding(
                            padding: EdgeInsets.all(8),
                            child: Icon(Icons.drag_handle_outlined),
                          ),
                        ),
                      );
                    },
                  );
                  // Wide window: picture and buttons on the left, songs on
                  // the right (see TwoPaneList).
                  if (c.maxWidth >= TwoPaneList.sideBySide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: TwoPaneList.headerWidth,
                          child: ListView(
                            padding: const EdgeInsets.only(top: 8),
                            children: [
                              if (playlist != null) _header(playlist, size: 260),
                              controls,
                            ],
                          ),
                        ),
                        Expanded(child: ReadableWidth(child: list())),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      controls,
                      Expanded(child: list(header: playlist == null ? null : _header(playlist))),
                    ],
                  );
                },
              ),
      ),
    );
  }

  /// Big picture; tap to change it.
  Widget _header(Playlist playlist, {double size = 180}) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
    child: Center(
      child: Tooltip(
        message: 'Cambia foto',
        child: InkWell(
          borderRadius: BorderRadius.circular(LpRadius.card),
          onTap: () => pickPlaylistCover(context, ref, playlist),
          child: PlaylistCover(playlist: playlist, size: size, radius: LpRadius.card),
        ),
      ),
    ),
  );

  Future<void> _reorder(List<PlaylistEntry> entries, int oldIndex, int to) async {
    if (to == oldIndex) return;
    setState(() => _pending = moveItem(entries, oldIndex, to));
    try {
      await ref.read(playlistsRepositoryProvider).moveEntry(widget.playlistId, oldIndex, to);
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }
}
