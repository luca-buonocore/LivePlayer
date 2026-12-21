import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/list_utils.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../data/repositories/playlists_repository.dart';
import '../../providers.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/lp_icons.dart';
import '../../widgets/record_deck.dart';
import '../../widgets/song_actions.dart';
import '../../widgets/song_tile.dart';
import '../player/player_controller.dart';
import 'liked_songs.dart';
import 'playlist_cover.dart';
import 'playlist_songs.dart';

/// A record to put on the turntable: a playlist, or the liked songs (a
/// playlist made from the likes, that cannot be edited).
class PlaylistRecord {
  const PlaylistRecord(Playlist this.playlist);
  const PlaylistRecord.liked() : playlist = null;

  final Playlist? playlist;

  /// The playlist, 0 for the liked songs (the database counts from 1).
  int get id => playlist?.id ?? 0;
  String get name => playlist?.name ?? likedSongsTitle;

  Widget cover(double size) => playlist == null
      ? LikedSongsCover(size: size)
      : PlaylistCover(playlist: playlist!, size: size);
}

/// A playlist on the turntable, its songs, and the sleeves of the others to
/// change it. In a wide window everything is on the page; on a phone the
/// songs open over the sleeves, and the record makes room for them.
///
/// The record never grows with the playlist: the arm goes through its songs,
/// from the first (the edge) to the last (the label), and the list follows.
class PlaylistTurntable extends ConsumerStatefulWidget {
  const PlaylistTurntable({
    super.key,
    required this.record,
    this.records = const [],
    this.onSelect,
    this.onActions,
    this.menu,
    this.startOpen = false,
  });

  final PlaylistRecord record;

  /// The sleeves to choose from; none when the page is of one playlist.
  final List<PlaylistRecord> records;
  final ValueChanged<PlaylistRecord>? onSelect;

  /// Long press or right click on a sleeve.
  final ValueChanged<PlaylistRecord>? onActions;

  /// The menu of [record], next to its name.
  final Widget? menu;

  /// On a phone, with the songs already open.
  final bool startOpen;

  /// The page width from which the songs stand beside the record.
  static const sideBySide = 820.0;

  /// The height of a song, at the normal text size.
  static const rowHeight = 56.0;

  @override
  ConsumerState<PlaylistTurntable> createState() => _PlaylistTurntableState();
}

class _PlaylistTurntableState extends ConsumerState<PlaylistTurntable> {
  /// Where the needle is (0 to 1). The list is scrolled by the same amount.
  final _position = ValueNotifier<double>(0);

  /// The song the arm was dragged to, marked in the list until it moves.
  final _target = ValueNotifier<int?>(null);

  /// The song under the needle, while a finger holds the arm.
  final _held = ValueNotifier<int?>(null);

  final _list = ScrollController();
  final _sleeves = ScrollController();
  final _search = TextEditingController();

  late bool _open = widget.startOpen;

  /// With the songs open over the sleeves, "back" closes them.
  LocalHistoryEntry? _back;

  /// The record the needle has been put on, once its songs are known.
  int? _placed;

  /// The list is being moved from here, not by a finger on it.
  bool _moving = false;

  /// Optimistic order shown while a reorder is being written to the database,
  /// so the dragged row does not jump back for a frame.
  List<PlaylistEntry>? _pending;

  static const _sleeve = 80.0;
  static const _sleeveGap = 10.0;
  static const _move = Duration(milliseconds: 380);

  @override
  void initState() {
    super.initState();
    _list.addListener(_scrolled);
  }

  @override
  void didUpdateWidget(PlaylistTurntable old) {
    super.didUpdateWidget(old);
    if (old.record.id != widget.record.id) {
      _search.clear();
      _pending = null;
      _placed = null;
      _target.value = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _centreSleeve());
    }
  }

  @override
  void dispose() {
    _position.dispose();
    _target.dispose();
    _held.dispose();
    _list.dispose();
    _sleeves.dispose();
    _search.dispose();
    super.dispose();
  }

  // -- the needle and the list ------------------------------------------------

  void _scrolled() {
    // Two lists for a moment, while one takes the place of the other.
    if (_moving || _list.positions.length != 1 || _search.text.trim().isNotEmpty) return;
    final max = _list.position.maxScrollExtent;
    if (max <= 0) return;
    _target.value = null;
    _position.value = (_list.offset / max).clamp(0.0, 1.0);
  }

  void _scrollToNeedle() {
    if (_list.positions.length != 1 || !_list.position.hasContentDimensions) return;
    _moving = true;
    _list.jumpTo(_position.value * _list.position.maxScrollExtent);
    _moving = false;
  }

  void _afterFrame(VoidCallback action) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) action();
  });

  /// Puts the needle on the song being played, or on the first one.
  void _place(int count, int? playing) {
    if (_placed == widget.record.id) return;
    _placed = widget.record.id;
    _afterFrame(() {
      _position.value = RecordDeck.positionOf(playing ?? 0, count);
      _scrollToNeedle();
    });
  }

  void _seek(int song) {
    if (_search.text.isNotEmpty) {
      // The needle moves on the whole playlist.
      setState(_search.clear);
      _afterFrame(_scrollToNeedle);
    } else {
      _scrollToNeedle();
    }
    _target.value = song;
    _held.value = song;
  }

  void _seekEnd() {
    _held.value = null;
    // Let go on the closed record: here are the songs around that one.
    _openSongs();
  }

  void _searched(String _) {
    _target.value = null;
    setState(() {});
    _afterFrame(() {
      if (_search.text.trim().isEmpty) {
        _scrollToNeedle();
      } else if (_list.hasClients) {
        _list.jumpTo(0);
      }
    });
  }

  // -- open, close, choose ----------------------------------------------------

  void _openSongs() {
    if (_open) return;
    setState(() => _open = true);
    // Without sleeves to go back to, "back" leaves the page.
    if (widget.records.isEmpty) return;
    _back = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        _back = null;
        if (mounted) _closed();
      },
    );
    ModalRoute.of(context)?.addLocalHistoryEntry(_back!);
  }

  void _closeSongs() {
    final back = _back;
    if (back == null) {
      _closed();
    } else {
      back.remove();
    }
  }

  void _closed() {
    FocusManager.instance.primaryFocus?.unfocus();
    final searching = _search.text.isNotEmpty;
    setState(() {
      _open = false;
      _search.clear();
    });
    if (searching) _afterFrame(_scrollToNeedle);
  }

  void _centreSleeve() {
    if (!mounted || !_sleeves.hasClients) return;
    final i = widget.records.indexWhere((r) => r.id == widget.record.id);
    if (i < 0) return;
    final p = _sleeves.position;
    final to = i * (_sleeve + _sleeveGap) - (p.viewportDimension - _sleeve) / 2 + 16;
    _sleeves.animateTo(
      to.clamp(0.0, p.maxScrollExtent),
      duration: _move,
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _reorder(List<PlaylistEntry> entries, int from, int to) async {
    if (to == from) return;
    setState(() => _pending = moveItem(entries, from, to));
    try {
      await ref.read(playlistsRepositoryProvider).moveEntry(widget.record.id, from, to);
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  // -- the page ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final playlist = record.playlist;
    final entriesAsync = playlist == null ? null : ref.watch(playlistEntriesProvider(playlist.id));
    final entries = playlist == null
        ? const <PlaylistEntry>[]
        : _pending ?? entriesAsync?.value ?? const <PlaylistEntry>[];
    final songs = playlist == null
        ? ref.watch(likedSongsProvider)
        : [for (final e in entries) e.song];
    final loading = entriesAsync != null && !entriesAsync.hasValue && !entriesAsync.hasError;

    final current = ref.watch(playerControllerProvider.select((q) => playingIndex(q, songs)));
    final playing = current != null && (ref.watch(playerStateProvider).value?.playing ?? false);
    if (!loading) _place(songs.length, current);

    final page = _Page(
      record: record,
      songs: songs,
      entries: entries,
      loading: loading,
      current: current,
      playing: playing,
      found: searchSongs(songs, _search.text),
    );
    return LayoutBuilder(
      builder: (context, c) => c.maxWidth >= PlaylistTurntable.sideBySide
          ? _wide(page, c.biggest)
          : _phone(page, c.biggest),
    );
  }

  Widget _wide(_Page page, Size size) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(
        width: (size.width * 0.46).clamp(380.0, 780.0),
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 0, 8),
                child: SizedBox.expand(child: _deck(page)),
              ),
            ),
            if (widget.records.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: SizedBox(height: _stripHeight, child: _strip()),
              ),
          ],
        ),
      ),
      Expanded(
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 16, 0),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: _title(page, 34)),
                      ..._buttons(page, play: 64),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _searchField(),
                  const SizedBox(height: 8),
                  Expanded(child: _songs(page)),
                ],
              ),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _phone(_Page page, Size size) {
    final w = size.width;
    final h = size.height;
    final text = MediaQuery.textScalerOf(context);
    final titleHeight = math.max(64.0, text.scale(24) * 1.15 + text.scale(14) * 1.5 + 8);
    final below = titleHeight + (widget.records.isEmpty ? 0 : _stripHeight) + 52 + 28;
    const board = DeckGeometry.board;

    // Closed: the record takes what the rest leaves.
    final big = math.min((w - 8) / board.width, (h - below) / board.height).clamp(0.3, 1.5);
    final closedDeck = Rect.fromLTWH(
      (w - board.width * big) / 2,
      math.max(0, (h - below - board.height * big) / 2),
      board.width * big,
      board.height * big,
    );
    // Open: a smaller record on top; none while there is only room to search
    // (the keyboard is up).
    final small = 0.6 * math.min(1.0, w / board.width);
    final cramped = _open && h < 380;
    final openDeck = Rect.fromLTWH(0, 4, board.width * small, board.height * small);
    final searchTop = cramped ? 4.0 : openDeck.bottom + 4;
    final listTop = searchTop + 44 + 6;

    return Stack(
      children: [
        AnimatedPositioned.fromRect(
          duration: _move,
          curve: Curves.easeInOutCubic,
          rect: _open ? openDeck : closedDeck,
          child: _Shown(visible: !cramped, child: _deck(page)),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: listTop,
          height: math.max(120, h - listTop),
          child: _Shown(visible: _open, child: _songs(page)),
        ),
        Positioned.fill(
          child: AnimatedSwitcher(
            duration: _move,
            child: _open
                ? Stack(
                    key: const ValueKey('open'),
                    children: [
                      if (!cramped)
                        Positioned(
                          left: openDeck.right + 6,
                          right: 8,
                          top: 8,
                          height: openDeck.height - 8,
                          child: _besideRecord(page),
                        ),
                      Positioned(
                        left: 16,
                        right: 16,
                        top: searchTop,
                        height: 44,
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Chiudi i brani',
                              style: IconButton.styleFrom(
                                backgroundColor: LpColors.surfaceHigh,
                                shape: const RoundedRectangleBorder(),
                                fixedSize: const Size.square(44),
                              ),
                              icon: const Icon(Icons.keyboard_arrow_down),
                              onPressed: _closeSongs,
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: _searchField()),
                          ],
                        ),
                      ),
                    ],
                  )
                : Stack(
                    key: const ValueKey('closed'),
                    children: [
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: below,
                        child: Column(
                          children: [
                            SizedBox(
                              height: titleHeight,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                                child: Row(
                                  children: [
                                    Expanded(child: _title(page, 24)),
                                    ..._buttons(page, play: 52),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            if (widget.records.isNotEmpty)
                              SizedBox(height: _stripHeight, child: _strip()),
                            const SizedBox(height: 12),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: _openButton(page),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  Widget _deck(_Page page) => RecordDeck(
    label: page.record.cover(120),
    spinKey: -1000 - page.record.id,
    count: page.songs.length,
    current: page.current,
    spinning: page.playing,
    position: _position,
    onSeek: _seek,
    onSeekEnd: _seekEnd,
  );

  /// The name and the length; while the arm is held, the song under it.
  Widget _title(_Page page, double size, {int lines = 1}) => Column(
    mainAxisSize: MainAxisSize.min,
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        page.record.name,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: LpFonts.display,
          fontSize: size,
          height: 1.15,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
        ),
      ),
      const SizedBox(height: 2),
      ValueListenableBuilder(
        valueListenable: _held,
        builder: (context, held, _) => Text(
          held != null && held < page.songs.length
              ? page.songs[held].title
              : [songCountLabel(page.songs.length), ?totalLength(page.songs)].join(' · '),
          maxLines: lines,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, color: LpColors.textSecondary),
        ),
      ),
    ],
  );

  List<Widget> _buttons(_Page page, {required double play}) {
    final player = ref.read(playerControllerProvider.notifier);
    final songs = page.songs;
    final playlistId = page.record.playlist?.id;
    return [
      ?widget.menu,
      IconButton(
        tooltip: 'Casuale',
        icon: const LpIcon(LpGlyph.shuffle),
        onPressed: songs.isEmpty
            ? null
            : () => player.playSongs(
                songs,
                startIndex: DateTime.now().microsecond % songs.length,
                shuffle: true,
                playlistId: playlistId,
              ),
      ),
      IconButton(
        tooltip: page.playing ? 'Pausa' : 'Riproduci',
        iconSize: play,
        padding: const EdgeInsets.all(4),
        icon: LpIcon(page.playing ? LpGlyph.pause : LpGlyph.play),
        onPressed: songs.isEmpty
            ? null
            : () => page.current != null
                  ? player.togglePlay()
                  : player.playSongs(songs, shuffle: false, playlistId: playlistId),
      ),
    ];
  }

  /// Beside the small record: the name above, the buttons below.
  Widget _besideRecord(_Page page) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        // The record beside it does not grow with the text.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.25,
          child: Align(alignment: Alignment.centerLeft, child: _title(page, 20, lines: 2)),
        ),
      ),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(children: _buttons(page, play: 52).reversed.toList()),
      ),
      const SizedBox(height: 8),
    ],
  );

  Widget _openButton(_Page page) => SizedBox(
    height: 52,
    child: OutlinedButton(
      onPressed: _openSongs,
      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 16)),
      child: Row(
        children: [
          Expanded(
            child: Text(
              songCountLabel(page.songs.length),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
          const Icon(Icons.keyboard_arrow_up),
        ],
      ),
    ),
  );

  Widget _searchField() => SizedBox(
    height: 44,
    child: TextField(
      controller: _search,
      onChanged: _searched,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: 'Cerca nella playlist',
        fillColor: LpColors.surfaceHigh,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Cancella',
                icon: const Icon(Icons.close),
                onPressed: () {
                  _search.clear();
                  _searched('');
                },
              ),
      ),
    ),
  );

  // -- the sleeves ------------------------------------------------------------

  double get _stripHeight =>
      _sleeve + 11 + 5 + MediaQuery.textScalerOf(context).scale(12) * 1.4 + 4;

  Widget _strip() => Listener(
    // A mouse wheel only goes up and down: here it goes through the sleeves.
    onPointerSignal: (e) {
      if (e is! PointerScrollEvent || !_sleeves.hasClients || e.scrollDelta.dy == 0) return;
      GestureBinding.instance.pointerSignalResolver.register(e, (_) {
        final p = _sleeves.position;
        _sleeves.jumpTo((p.pixels + e.scrollDelta.dy).clamp(0.0, p.maxScrollExtent));
      });
    },
    child: ListView.separated(
      controller: _sleeves,
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: widget.records.length,
      separatorBuilder: (_, _) => const SizedBox(width: _sleeveGap),
      itemBuilder: (context, i) {
        final r = widget.records[i];
        return _Sleeve(
          record: r,
          size: _sleeve,
          selected: r.id == widget.record.id,
          onTap: () => widget.onSelect?.call(r),
          onActions: r.playlist == null ? null : () => widget.onActions?.call(r),
        );
      },
    ),
  );

  // -- the songs --------------------------------------------------------------

  Widget _songs(_Page page) {
    if (page.loading) return const Center(child: CircularProgressIndicator());
    if (page.songs.isEmpty) {
      return const SingleChildScrollView(
        child: EmptyState(
          icon: Icons.playlist_add_outlined,
          title: LpStrings.emptyPlaylist,
          body: 'Dalla libreria: ⋮ → Aggiungi a playlist',
        ),
      );
    }
    if (page.found.isEmpty) {
      return const SingleChildScrollView(child: EmptyState(title: LpStrings.noResults));
    }
    final player = ref.read(playerControllerProvider.notifier);
    final playlistId = page.record.playlist?.id;
    final searching = _search.text.trim().isNotEmpty;
    final extent = MediaQuery.textScalerOf(context)
        .scale(PlaylistTurntable.rowHeight)
        .clamp(PlaylistTurntable.rowHeight, PlaylistTurntable.rowHeight * 2);

    Widget row(BuildContext _, int at) {
      final i = page.found[at];
      final song = page.songs[i];
      final entry = playlistId == null ? null : page.entries[i];
      return ValueListenableBuilder(
        key: ValueKey(entry?.entryId ?? -song.id - 1),
        valueListenable: _target,
        builder: (context, target, child) => ColoredBox(
          color: target == i ? LpColors.surfaceHigh : Colors.transparent,
          child: child,
        ),
        child: Row(
          children: [
            SizedBox(
              width: 42,
              child: Text(
                '${i + 1}',
                textAlign: TextAlign.right,
                maxLines: 1,
                style: TextStyle(
                  fontFamily: LpFonts.label,
                  fontSize: 12,
                  color: i == page.current ? LpColors.accentBright : LpColors.textSecondary,
                ),
              ),
            ),
            Expanded(
              child: ListTileTheme.merge(
                contentPadding: const EdgeInsets.only(left: 10, right: 4),
                horizontalTitleGap: 12,
                child: Material(
                  type: MaterialType.transparency,
                  child: SongTile(
                    song: song,
                    onTap: () =>
                        player.playSongs(page.songs, startIndex: i, playlistId: playlistId),
                    onMore: () => showSongActions(
                      context,
                      ref,
                      song,
                      onRemoveFromPlaylist: entry == null
                          ? null
                          : () => ref.read(playlistsRepositoryProvider).removeEntry(entry.entryId),
                    ),
                    trailing: entry == null || searching
                        ? null
                        : ReorderableDragStartListener(
                            index: at,
                            child: const Padding(
                              padding: EdgeInsets.all(8),
                              child: Icon(Icons.drag_handle_outlined),
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    const padding = EdgeInsets.only(bottom: 16);
    if (playlistId == null || searching) {
      return ListView.builder(
        controller: _list,
        padding: padding,
        itemExtent: extent,
        itemCount: page.found.length,
        itemBuilder: row,
      );
    }
    return ReorderableListView.builder(
      scrollController: _list,
      padding: padding,
      itemExtent: extent,
      buildDefaultDragHandles: false,
      itemCount: page.found.length,
      onReorderItem: (from, to) => _reorder(page.entries, from, to),
      itemBuilder: row,
    );
  }
}

/// What the page shows, worked out once per build.
class _Page {
  const _Page({
    required this.record,
    required this.songs,
    required this.entries,
    required this.loading,
    required this.current,
    required this.playing,
    required this.found,
  });

  final PlaylistRecord record;
  final List<Song> songs;

  /// The [songs] as entries of the playlist; empty for the liked songs.
  final List<PlaylistEntry> entries;
  final bool loading;

  /// The song being played from this playlist.
  final int? current;
  final bool playing;

  /// The songs in the list: all, or the ones searched for.
  final List<int> found;
}

/// Fades [child] in and out, keeping it (and its scroll) while hidden.
class _Shown extends StatelessWidget {
  const _Shown({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !visible,
    child: ExcludeFocus(
      excluding: !visible,
      child: ExcludeSemantics(
        excluding: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 250),
          child: TickerMode(enabled: visible, child: child),
        ),
      ),
    ),
  );
}

/// A playlist to choose: its sleeve, up and framed when it is on the
/// turntable, and its name.
class _Sleeve extends StatelessWidget {
  const _Sleeve({
    required this.record,
    required this.size,
    required this.selected,
    required this.onTap,
    required this.onActions,
  });

  final PlaylistRecord record;
  final double size;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onActions;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: record.name,
    excludeSemantics: true,
    onTap: onTap,
    onLongPress: onActions,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onActions,
        onSecondaryTap: onActions,
        child: SizedBox(
          width: size,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: EdgeInsets.only(top: selected ? 3 : 11, bottom: selected ? 8 : 0),
                foregroundDecoration: BoxDecoration(
                  border: selected ? Border.all(color: LpColors.accentBright, width: 3) : null,
                  color: selected ? null : LpColors.background.withValues(alpha: 0.35),
                ),
                child: record.cover(size),
              ),
              const SizedBox(height: 5),
              Text(
                record.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                  color: selected ? LpColors.textPrimary : LpColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
