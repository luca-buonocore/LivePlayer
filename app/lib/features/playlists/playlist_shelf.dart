import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/list_utils.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../data/repositories/playlists_repository.dart';
import '../../providers.dart';
import '../../widgets/cover_color.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/lp_icons.dart';
import '../../widgets/song_actions.dart';
import '../../widgets/song_tile.dart';
import '../player/player_controller.dart';
import 'liked_songs.dart';
import 'playlist_cover.dart';
import 'playlist_songs.dart';

/// A playlist to show: one of the user's, or the liked songs (a playlist
/// made from the likes, that cannot be edited).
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

/// The colours of a playlist, from its picture or from the covers of its
/// first albums, darkened enough to stay behind white text.
final playlistGlowProvider = FutureProvider.autoDispose
    .family<List<Color>, ({int id, String? picture})>((ref, key) async {
      if (key.id == 0) return const [LpColors.accent];
      final paths = ref.watch(appPathsProvider);
      final files = key.picture != null
          ? [key.picture!]
          : (await ref.watch(playlistCoversProvider(key.id).future)).take(3).toList();
      final colors = <Color>[];
      for (final f in files) {
        final palette = await coverPalette(f, FileImage(File(paths.absolute(f))));
        if (palette == null) continue;
        colors.add(palette.main);
        if (files.length == 1 && palette.second != null) colors.add(palette.second!);
      }
      return [for (final c in colors) glowTint(c)];
    });

/// [color] as a glow behind white text: lit, but never pale.
Color glowTint(Color color) {
  final hsl = HSLColor.fromColor(color);
  return hsl
      .withLightness(hsl.lightness.clamp(0.34, 0.5))
      .withSaturation(math.min(hsl.saturation, 0.9))
      .toColor();
}

/// The playlists: the one shown takes the colours of its covers; the sleeves
/// of the others peek in at its sides and slide to change it. Its songs are
/// below (beside it in a wide window), with a bar to grab and run through
/// them, however many.
class PlaylistShelf extends ConsumerStatefulWidget {
  const PlaylistShelf({
    super.key,
    required this.record,
    this.records = const [],
    this.onSelect,
    this.onActions,
    this.menu,
  });

  final PlaylistRecord record;

  /// The sleeves to slide through; none when the page is of one playlist.
  final List<PlaylistRecord> records;
  final ValueChanged<PlaylistRecord>? onSelect;

  /// Long press or right click on a sleeve.
  final ValueChanged<PlaylistRecord>? onActions;

  /// The menu of [record], next to its buttons.
  final Widget? menu;

  /// The page width from which the songs stand beside the sleeves.
  static const sideBySide = 820.0;

  /// The height of a song, at the normal text size.
  static const rowHeight = 56.0;

  @override
  ConsumerState<PlaylistShelf> createState() => _PlaylistShelfState();
}

class _PlaylistShelfState extends ConsumerState<PlaylistShelf> {
  final _list = ScrollController();
  final _search = TextEditingController();
  final _header = GlobalKey();
  PageController? _deck;
  double _deckFraction = 0;

  /// The playlist whose list has been put on the song being played.
  int? _placed;

  /// Optimistic order shown while a reorder is being written to the database,
  /// so the dragged row does not jump back for a frame.
  List<PlaylistEntry>? _pending;

  /// A wheel turn is a few events: one sleeve per notch.
  double _wheel = 0;

  static const _slide = Duration(milliseconds: 320);

  int get _index => widget.records.indexWhere((r) => r.id == widget.record.id);

  @override
  void didUpdateWidget(PlaylistShelf old) {
    super.didUpdateWidget(old);
    if (old.record.id == widget.record.id) return;
    _search.clear();
    _pending = null;
    _placed = null;
    // Chosen from elsewhere (a new playlist): slide there.
    final deck = _deck;
    final i = _index;
    if (deck != null && deck.hasClients && i >= 0 && deck.page?.round() != i) {
      deck.animateToPage(i, duration: _slide, curve: Curves.easeOutCubic);
    }
    _afterFrame(() {
      if (_list.positions.length == 1) _list.jumpTo(0);
    });
  }

  @override
  void dispose() {
    _list.dispose();
    _search.dispose();
    _deck?.dispose();
    super.dispose();
  }

  void _afterFrame(VoidCallback action) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) action();
  });

  /// How tall what is above the songs is, as last laid out.
  double get _headerHeight {
    final box = _header.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box.size.height : 0;
  }

  /// Beside the sleeves, the list opens on the song being played.
  void _place(int? playing, double extent, bool wide) {
    if (_placed == widget.record.id) return;
    _placed = widget.record.id;
    if (!wide || playing == null) return;
    _afterFrame(() {
      if (_list.positions.length != 1 || !_list.position.hasContentDimensions) return;
      final to = math.max(0, playing - 2) * extent;
      _list.jumpTo(to.clamp(0.0, _list.position.maxScrollExtent));
    });
  }

  void _searched(String _) {
    setState(() {});
    _afterFrame(() {
      if (_list.positions.length != 1) return;
      // The songs found, right under the search field.
      final top = _headerHeight;
      if (_list.offset > top) _list.jumpTo(top.clamp(0.0, _list.position.maxScrollExtent));
    });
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
    final glow =
        ref.watch(playlistGlowProvider((id: record.id, picture: playlist?.coverPath))).value ??
        const <Color>[];
    // The colours of the sleeves at the sides, ready before they slide in.
    final i = _index;
    for (final n in [i - 1, i + 1]) {
      if (i < 0 || n < 0 || n >= widget.records.length) continue;
      final r = widget.records[n];
      ref.watch(playlistGlowProvider((id: r.id, picture: r.playlist?.coverPath)));
    }

    final page = _Page(
      record: record,
      songs: songs,
      entries: entries,
      loading: loading,
      current: current,
      playing: playing,
      found: searchSongs(songs, _search.text),
      glow: glow,
    );
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= PlaylistShelf.sideBySide;
        if (!loading) _place(current, _extent(context), wide);
        return wide ? _wide(page, c.biggest) : _phone(page, c.biggest);
      },
    );
  }

  double _extent(BuildContext context) =>
      MediaQuery.textScalerOf(context)
          .scale(PlaylistShelf.rowHeight)
          .clamp(PlaylistShelf.rowHeight, PlaylistShelf.rowHeight * 2);

  Widget _phone(_Page page, Size size) {
    final cover = math.min(180.0, size.width * 0.48).floorToDouble();
    return Stack(
      children: [
        // The colour scrolls away with the sleeves.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: 520,
          child: AnimatedBuilder(
            animation: _list,
            builder: (context, child) => Transform.translate(
              offset: Offset(0, _list.positions.length == 1 ? -math.max(0.0, _list.offset) : 0),
              child: child,
            ),
            child: _Glow(colors: page.glow, wide: false),
          ),
        ),
        Positioned.fill(
          child: _songs(
            page,
            header: Column(
              children: [
                const SizedBox(height: 14),
                _sleeves(page, cover, size.width),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _info(page, 26),
                ),
                const SizedBox(height: 12),
                _buttons(page),
                const SizedBox(height: 12),
                Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: _searchField()),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _wide(_Page page, Size size) {
    final left = (size.width * 0.4).clamp(380.0, 640.0);
    // Whole pixels: a cover across two is blurred.
    final cover = (left * 0.55)
        .clamp(200.0, 340.0)
        .clamp(120.0, size.height * 0.45)
        .floorToDouble();
    return Stack(
      children: [
        Positioned.fill(
          child: _Glow(colors: page.glow, wide: true, reach: left + 160),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: left,
              child: SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: size.height),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(height: 12),
                      Stack(
                        alignment: Alignment.center,
                        children: [
                          _sleeves(page, cover, left),
                          if (widget.records.length > 1) ...[
                            Positioned(left: 12, child: _arrow(page, -1)),
                            Positioned(right: 12, child: _arrow(page, 1)),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: _info(page, 34),
                      ),
                      const SizedBox(height: 14),
                      _buttons(page),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 16, 0, 0),
                    child: Column(
                      children: [
                        Padding(padding: const EdgeInsets.only(right: 28), child: _searchField()),
                        const SizedBox(height: 8),
                        Expanded(child: _songs(page)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // -- the sleeves ------------------------------------------------------------

  /// The sleeve of the playlist; with others to choose, theirs at its sides.
  Widget _sleeves(_Page page, double cover, double width) {
    final records = widget.records;
    if (records.isEmpty) return page.record.cover(cover);
    final fraction = ((cover + 32) / width).clamp(0.2, 1.0);
    if (_deck == null || (fraction - _deckFraction).abs() > 0.001) {
      final old = _deck;
      _deck = PageController(viewportFraction: fraction, initialPage: math.max(0, _index));
      _deckFraction = fraction;
      if (old != null) _afterFrame(old.dispose);
    }
    final deck = _deck!;
    return SizedBox(
      height: cover + 12,
      child: Listener(
        // A mouse wheel only goes up and down: here it goes through the sleeves.
        onPointerSignal: (e) {
          if (e is! PointerScrollEvent || e.scrollDelta.dy == 0) return;
          GestureBinding.instance.pointerSignalResolver.register(e, (_) {
            _wheel += e.scrollDelta.dy;
            if (_wheel.abs() < 40) return;
            _go(page, _wheel.sign.toInt());
            _wheel = 0;
          });
        },
        child: ScrollConfiguration(
          // The sleeves slide under a mouse too, not only under a finger.
          behavior: ScrollConfiguration.of(context)
              .copyWith(dragDevices: {...PointerDeviceKind.values}, scrollbars: false),
          child: PageView.builder(
            controller: deck,
            itemCount: records.length,
            onPageChanged: (i) => widget.onSelect?.call(records[i]),
            itemBuilder: (context, i) {
              final r = records[i];
              return AnimatedBuilder(
                animation: deck,
                builder: (context, child) {
                  final at = deck.hasClients && deck.position.haveDimensions
                      ? deck.page ?? i.toDouble()
                      : _index.toDouble();
                  final far = (at - i).abs().clamp(0.0, 1.0);
                  return Opacity(
                    opacity: 1 - far * 0.55,
                    child: Transform.scale(scale: 1 - far * 0.14, child: child),
                  );
                },
                child: Center(
                  child: _Sleeve(
                    record: r,
                    size: cover,
                    selected: r.id == widget.record.id,
                    onTap: () =>
                        deck.animateToPage(i, duration: _slide, curve: Curves.easeOutCubic),
                    onActions: r.playlist == null ? null : () => widget.onActions?.call(r),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _go(_Page page, int step) {
    final deck = _deck;
    final i = _index;
    if (deck == null || !deck.hasClients || i < 0) return;
    final to = (i + step).clamp(0, widget.records.length - 1);
    if (to != i) deck.animateToPage(to, duration: _slide, curve: Curves.easeOutCubic);
  }

  Widget _arrow(_Page page, int step) {
    final i = _index;
    final can = step < 0 ? i > 0 : i < widget.records.length - 1;
    return IconButton(
      tooltip: step < 0 ? 'Playlist precedente' : 'Playlist successiva',
      style: IconButton.styleFrom(
        backgroundColor: LpColors.background.withValues(alpha: 0.6),
        shape: const RoundedRectangleBorder(),
        fixedSize: const Size.square(44),
      ),
      icon: Icon(step < 0 ? Icons.chevron_left : Icons.chevron_right, size: 30),
      onPressed: can ? () => _go(page, step) : null,
    );
  }

  // -- name and buttons -------------------------------------------------------

  Widget _info(_Page page, double size) {
    final records = widget.records;
    final i = _index;
    return Column(
      children: [
        Text(
          page.record.name,
          maxLines: 2,
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: LpFonts.display,
            fontSize: size,
            height: 1.1,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          [songCountLabel(page.songs.length), ?totalLength(page.songs)].join(' · ').toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontFamily: LpFonts.label,
            fontSize: 11,
            letterSpacing: 0.3,
            color: Color(0xFFDDDDDD),
          ),
        ),
        if (records.length > 1 && i >= 0) ...[
          const SizedBox(height: 10),
          ExcludeSemantics(
            child: records.length <= 12
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var k = 0; k < records.length; k++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: k == i ? 18 : 6,
                          height: 6,
                          color: k == i ? LpColors.textPrimary : const Color(0x55FFFFFF),
                        ),
                    ],
                  )
                : Text(
                    '${i + 1} di ${records.length}',
                    style: const TextStyle(
                      fontFamily: LpFonts.label,
                      fontSize: 11,
                      color: LpColors.textSecondary,
                    ),
                  ),
          ),
        ],
      ],
    );
  }

  Widget _buttons(_Page page) {
    final player = ref.read(playerControllerProvider.notifier);
    final songs = page.songs;
    final playlistId = page.record.playlist?.id;
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          ),
          icon: Icon(page.playing ? Icons.pause : Icons.play_arrow),
          label: Text(page.playing ? 'Pausa' : 'Riproduci'),
          onPressed: songs.isEmpty
              ? null
              : () => page.current != null
                    ? player.togglePlay()
                    : player.playSongs(songs, shuffle: false, playlistId: playlistId),
        ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            backgroundColor: LpColors.background.withValues(alpha: 0.5),
            side: const BorderSide(color: Color(0x40FFFFFF)),
          ),
          icon: const LpIcon(LpGlyph.shuffle, size: 20),
          label: const Text('Casuale'),
          onPressed: songs.isEmpty
              ? null
              : () => player.playSongs(
                  songs,
                  startIndex: DateTime.now().microsecond % songs.length,
                  shuffle: true,
                  playlistId: playlistId,
                ),
        ),
        ?widget.menu,
      ],
    );
  }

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

  // -- the songs --------------------------------------------------------------

  /// The songs, under [header] when there is one, with the bar to grab.
  Widget _songs(_Page page, {Widget? header}) {
    final playlistId = page.record.playlist?.id;
    final searching = _search.text.trim().isNotEmpty;
    final extent = _extent(context);
    final Widget body;
    if (page.loading) {
      body = const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    } else if (page.songs.isEmpty) {
      body = const SliverToBoxAdapter(
        child: EmptyState(
          icon: Icons.playlist_add_outlined,
          title: LpStrings.emptyPlaylist,
          body: 'Dalla libreria: ⋮ → Aggiungi a playlist',
        ),
      );
    } else if (page.found.isEmpty) {
      body = const SliverToBoxAdapter(child: EmptyState(title: LpStrings.noResults));
    } else if (playlistId == null || searching) {
      body = SliverFixedExtentList(
        itemExtent: extent,
        delegate: SliverChildBuilderDelegate(
          (context, at) => _row(page, at, reorder: false),
          childCount: page.found.length,
        ),
      );
    } else {
      body = SliverReorderableList(
        itemExtent: extent,
        itemCount: page.found.length,
        onReorderItem: (from, to) => _reorder(page.entries, from, to),
        itemBuilder: (context, at) => _row(page, at, reorder: true),
      );
    }
    final list = CustomScrollView(
      controller: _list,
      slivers: [
        if (header != null)
          SliverToBoxAdapter(
            child: KeyedSubtree(key: _header, child: header),
          ),
        body,
        const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
      ],
    );
    final count = page.found.length;
    return Stack(
      children: [
        Positioned.fill(child: list),
        if (count > 20 && !page.loading)
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            child: _SongBar(
              controller: _list,
              top: () => header == null ? 0 : _headerHeight,
              count: count,
              extent: extent,
              title: (at) => page.songs[page.found[at]].title,
              number: (at) => page.found[at] + 1,
            ),
          ),
      ],
    );
  }

  Widget _row(_Page page, int at, {required bool reorder}) {
    final player = ref.read(playerControllerProvider.notifier);
    final playlistId = page.record.playlist?.id;
    final i = page.found[at];
    final song = page.songs[i];
    final entry = playlistId == null ? null : page.entries[i];
    return Row(
      key: ValueKey(entry?.entryId ?? -song.id - 1),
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
            contentPadding: const EdgeInsets.only(left: 10, right: 30),
            horizontalTitleGap: 12,
            child: Material(
              type: MaterialType.transparency,
              child: SongTile(
                song: song,
                onTap: () => player.playSongs(page.songs, startIndex: i, playlistId: playlistId),
                onMore: () => showSongActions(
                  context,
                  ref,
                  song,
                  onRemoveFromPlaylist: entry == null
                      ? null
                      : () => ref.read(playlistsRepositoryProvider).removeEntry(entry.entryId),
                ),
                trailing: !reorder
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
    required this.glow,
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

  /// The colours of its covers; none while they are read.
  final List<Color> glow;
}

/// The colours of the playlist, strong at the top (at the left in a wide
/// window) and fading into the background; they cross-fade when it changes.
class _Glow extends StatelessWidget {
  const _Glow({required this.colors, required this.wide, this.reach = 0});

  final List<Color> colors;
  final bool wide;

  /// In a wide window, how far from the left the colour goes.
  final double reach;

  @override
  Widget build(BuildContext context) {
    final c = colors.isEmpty ? const [defaultTint] : colors;
    return IgnorePointer(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 500),
        layoutBuilder: (current, previous) =>
            Stack(fit: StackFit.expand, children: [...previous, ?current]),
        child: CustomPaint(
          key: ValueKey(c.map((x) => x.toARGB32()).join(',')),
          painter: _GlowPainter(c, wide: wide, reach: reach),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.colors, {required this.wide, required this.reach});

  final List<Color> colors;
  final bool wide;
  final double reach;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas.drawRect(all, Paint()..color = LpColors.background);
    final short = size.shortestSide;
    void spot(Color color, Alignment at, double radius) {
      final centre = at.withinRect(all);
      canvas.drawRect(
        all,
        Paint()
          ..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)])
              .createShader(Rect.fromCircle(center: centre, radius: radius * short)),
      );
    }

    final c = colors;
    spot(c[0], const Alignment(-0.6, -1), 1.1);
    spot(c.length > 1 ? c[1] : c[0], const Alignment(0.95, -0.7), 0.9);
    if (c.length > 2) spot(c[2].withValues(alpha: 0.55), const Alignment(0, -0.2), 0.7);

    // Into the background: downwards on a phone, to the right beside the list.
    final end = wide ? (reach / size.width).clamp(0.3, 1.0) : 0.95;
    canvas.drawRect(
      all,
      Paint()
        ..shader = LinearGradient(
          begin: wide ? Alignment.centerLeft : Alignment.topCenter,
          end: wide ? Alignment.centerRight : Alignment.bottomCenter,
          colors: [
            LpColors.background.withValues(alpha: 0),
            LpColors.background.withValues(alpha: wide ? 0.4 : 0.6),
            LpColors.background,
          ],
          stops: [0, end * (wide ? 0.7 : 0.65), end],
        ).createShader(all),
    );
  }

  @override
  bool shouldRepaint(_GlowPainter old) =>
      old.wide != wide || old.reach != reach || !listEquals(old.colors, colors);
}

/// The bar along the songs: grab it and run through them; while it is
/// held, the number and the title of the song at the top of the list.
class _SongBar extends StatefulWidget {
  const _SongBar({
    required this.controller,
    required this.top,
    required this.count,
    required this.extent,
    required this.title,
    required this.number,
  });

  final ScrollController controller;

  /// Where the songs start in the scroll (below what is above them).
  final double Function() top;
  final int count;
  final double extent;
  final String Function(int at) title;
  final int Function(int at) number;

  @override
  State<_SongBar> createState() => _SongBarState();
}

class _SongBarState extends State<_SongBar> {
  bool _held = false;
  bool _hover = false;

  /// Where the bar starts while it is held: it stays under the finger even
  /// when what is above the songs scrolls away.
  double? _start;

  static const _knob = 56.0;
  static const _width = 28.0;

  ScrollPosition? get _position =>
      widget.controller.positions.length == 1 ? widget.controller.position : null;

  /// How far down the songs the list is (0 to 1).
  double get _fraction {
    final p = _position;
    if (p == null || !p.hasContentDimensions) return 0;
    final top = widget.top();
    final span = p.maxScrollExtent - top;
    if (span <= 0) return 0;
    return ((p.pixels - top) / span).clamp(0.0, 1.0);
  }

  /// The song at the top of the list.
  int get _song {
    final p = _position;
    if (p == null) return 0;
    return ((p.pixels - widget.top()) / widget.extent).round().clamp(0, widget.count - 1);
  }

  void _jump(double fraction) {
    final p = _position;
    if (p == null || !p.hasContentDimensions) return;
    final top = widget.top();
    final to = top + fraction.clamp(0.0, 1.0) * math.max(0, p.maxScrollExtent - top);
    p.jumpTo(to.clamp(0.0, p.maxScrollExtent));
  }

  void _drag(double y, double height) => _jump((y - _knob / 2) / math.max(1, height - _knob));

  /// The bar starts where the songs do: what is above them stays free.
  double _top(double height) {
    final p = _position;
    final above = p == null ? 0.0 : widget.top() - p.pixels;
    return above.clamp(0.0, math.max(0.0, height - _knob * 3));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final full = box.maxHeight;
      return AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) {
          final start = _start ?? _top(full);
          final height = full - start;
          final y = _fraction * (height - _knob);
          final song = _song;
          final step = 1 / math.max(1, widget.count - 1) * math.max(1, widget.count ~/ 20);
          return SizedBox(
            width: _held ? 280 : _width,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  right: 0,
                  top: start,
                  bottom: 0,
                  width: _width,
                  child: Semantics(
                    slider: true,
                    label: 'Scorri i brani',
                    value: 'Brano ${widget.number(song)} di ${widget.count}',
                    increasedValue: 'Più avanti',
                    decreasedValue: 'Più indietro',
                    onIncrease: () => _jump(_fraction + step),
                    onDecrease: () => _jump(_fraction - step),
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      onEnter: (_) => setState(() => _hover = true),
                      onExit: (_) => setState(() => _hover = false),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragStart: (d) {
                          setState(() {
                            _held = true;
                            _start = start;
                          });
                          _drag(d.localPosition.dy, height);
                        },
                        onVerticalDragUpdate: (d) => _drag(d.localPosition.dy, height),
                        onVerticalDragEnd: (_) => _letGo(),
                        onVerticalDragCancel: _letGo,
                        onTapDown: (d) => _drag(d.localPosition.dy, height),
                        child: Stack(
                          children: [
                            AnimatedPositioned(
                              duration: const Duration(milliseconds: 120),
                              right: _held || _hover ? 5 : 6,
                              top: y,
                              width: _held || _hover ? 8 : 6,
                              height: _knob,
                              child: ColoredBox(
                                color: _held || _hover
                                    ? LpColors.textPrimary
                                    : const Color(0xFF777777),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                // After the bar, so the bar keeps its place (and the finger).
                if (_held)
                  Positioned(
                    right: _width + 6,
                    top: (start + y + _knob / 2 - 34).clamp(0.0, math.max(0, full - 68)),
                    child: ExcludeSemantics(child: _bubble(song)),
                  ),
              ],
            ),
          );
        },
      );
    },
  );

  void _letGo() => setState(() {
    _held = false;
    _start = null;
  });

  Widget _bubble(int song) => Container(
    constraints: const BoxConstraints(maxWidth: 240),
    padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
    color: LpColors.textPrimary,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${widget.number(song)}',
          style: const TextStyle(
            fontFamily: LpFonts.poster,
            fontSize: 34,
            height: 1,
            color: LpColors.background,
          ),
        ),
        Text(
          widget.title(song),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: LpColors.background,
          ),
        ),
      ],
    ),
  );
}

/// A sleeve to slide to; tap to bring it in front.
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
        child: DecoratedBox(
          decoration: const BoxDecoration(
            boxShadow: [BoxShadow(color: Color(0x88000000), blurRadius: 40, offset: Offset(0, 14))],
          ),
          child: record.cover(size),
        ),
      ),
    ),
  );
}
