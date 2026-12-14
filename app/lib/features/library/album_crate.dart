import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/sleeve.dart';
import 'album_flip.dart';
import 'library_logic.dart';

/// The library as a stack of records: the front one shows its whole cover,
/// the next ones peek out behind it. Scroll up and down (finger, mouse drag
/// or wheel) to flip through them; tap the front one to open it.
class AlbumCrate extends ConsumerStatefulWidget {
  const AlbumCrate({super.key, required this.albums, required this.onOpen, this.onActions});

  final List<AlbumGroup> albums;
  final void Function(AlbumGroup album) onOpen;
  final void Function(AlbumGroup album)? onActions;

  @override
  ConsumerState<AlbumCrate> createState() => _AlbumCrateState();
}

class _AlbumCrateState extends ConsumerState<AlbumCrate>
    with SingleTickerProviderStateMixin, AlbumFlip {
  @override
  List<AlbumGroup> get albums => widget.albums;

  /// The covers as built: moving them does not build them again.
  final _built = <int, Widget>{};
  double _cover = 0;

  /// Records visible behind the front one.
  static const _behind = 4;

  /// Largest cover, for big windows.
  static const _maxCover = 520.0;

  /// How far each record behind peeks out, as a fraction of the cover.
  static const _minPeek = 0.035;
  static const _maxPeek = 0.09;

  @override
  void didUpdateWidget(AlbumCrate old) {
    super.didUpdateWidget(old);
    if (identical(old.albums, widget.albums)) return;
    _built.clear();
    albumsChanged();
  }

  /// A record in its sleeve, [shade] darker the further back it is, moved
  /// down by [y] from the top centre of the page.
  Widget _record(int i, double width, double y, double scale, double shade) => Positioned(
    key: ValueKey(i),
    left: ((width - _cover) / 2).floorToDouble(),
    top: 0,
    child: Transform(
      alignment: Alignment.center,
      transform: Matrix4.translationValues(0, y, 0)..scaleByDouble(scale, scale, 1, 1),
      child: Stack(
        children: [
          _built[i] ??= RepaintBoundary(
            child: _Record(album: widget.albums[i], size: _cover),
          ),
          if (shade > 0)
            Positioned.fill(
              child: ColoredBox(color: Colors.black.withValues(alpha: shade)),
            ),
        ],
      ),
    ),
  );

  List<Widget> _stack(double peek, double width) {
    final page = this.page;
    final records = <Widget>[];
    // Farthest first, so nearer records are painted on top.
    for (var i = math.min(last, page.floor() + _behind); i >= math.max(0, page.floor() - 1); i--) {
      final d = i - page;
      if (d > _behind || d <= -1) continue;
      if (d >= 0) {
        final scale = 1 - d * 0.05;
        // Scaled from the top edge.
        final y = peek * (_behind - d) - _cover * (1 - scale) / 2;
        records.add(_record(i, width, y, scale, (d * 0.18).clamp(0, 0.75)));
      } else {
        // Pulled forward and down, out of the stack.
        records.add(
          Positioned.fill(
            key: ValueKey(i),
            child: Opacity(
              opacity: (1 + d).clamp(0.0, 1.0),
              child: Stack(
                clipBehavior: Clip.none,
                children: [_record(i, width, peek * _behind - d * _cover * 0.9, 1 - d * 0.04, 0)],
              ),
            ),
          ),
        );
      }
    }
    return records;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        // Stack (cover + peeking records) plus the title and artist below
        // must fit the height. The cover comes first: as wide as the screen
        // allows (16 px margins on a phone); the records behind peek out
        // with whatever height is left, from a sliver on a phone to a tenth
        // of the cover on a large window.
        const textBlock = 108.0;
        final room = c.maxHeight - textBlock;
        final cover = math
            .min(math.min(c.maxWidth - 32, _maxCover), room / (1 + _behind * _minPeek))
            .clamp(80.0, _maxCover)
            .floorToDouble(); // whole pixels: a cover across two is blurred
        final peek = ((room - cover) / _behind).clamp(cover * _minPeek, cover * _maxPeek);
        if (cover != _cover) {
          _cover = cover;
          _built.clear();
        }
        perAlbum = cover * 0.6;
        final above = (math.max(0, room - cover - peek * _behind) / 2).floorToDouble();
        final actions = widget.onActions;

        return Listener(
          onPointerSignal: (event) {
            if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
              wheel(event.scrollDelta.dy);
            }
          },
          // Scrolling anywhere on the page. The front record follows the
          // finger: pulled down, it slides out and the next one comes
          // forward; pushed up, the previous one comes back. A long flick
          // glides over many records, like scrolling a web page.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (_) => dragStart(),
            onVerticalDragUpdate: (d) => dragBy(d.delta.dy),
            onVerticalDragEnd: (d) => dragEnd(d.velocity.pixelsPerSecond.dy),
            onVerticalDragCancel: () => dragEnd(0),
            child: Column(
              children: [
                SizedBox(height: above),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onOpen(widget.albums[front.value]),
                  onLongPress: actions == null ? null : () => actions(widget.albums[front.value]),
                  onSecondaryTap: actions == null
                      ? null
                      : () => actions(widget.albums[front.value]),
                  child: SizedBox(
                    width: double.infinity,
                    height: cover + peek * _behind,
                    child: AnimatedBuilder(
                      animation: position,
                      builder: (context, _) =>
                          Stack(clipBehavior: Clip.none, children: _stack(peek, c.maxWidth)),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                ValueListenableBuilder(
                  valueListenable: front,
                  builder: (context, front, _) => _Title(widget.albums[math.min(front, last)]),
                ),
                const Spacer(),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.album);

  final AlbumGroup album;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Column(
      children: [
        Text(
          album.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: LpFonts.display,
            fontSize: 24,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          album.isLoose
              ? '${album.songs.length} brani'
              : [album.artist, if (album.year != null) '${album.year}'].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16, color: LpColors.textSecondary),
        ),
      ],
    ),
  );
}

/// One record in its sleeve.
class _Record extends StatelessWidget {
  const _Record({required this.album, required this.size});
  final AlbumGroup album;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.55),
          blurRadius: 14,
          offset: const Offset(0, -2),
        ),
      ],
    ),
    child: AlbumSleeve(album: album, size: size),
  );
}

/// The cover of an album, which flies to its page when opened; a plain one
/// for the songs without an album.
class AlbumSleeve extends StatelessWidget {
  const AlbumSleeve({super.key, required this.album, required this.size});

  final AlbumGroup album;
  final double size;

  @override
  Widget build(BuildContext context) => album.isLoose
      ? Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: LpColors.surfaceHigh,
            border: Border.all(color: LpColors.divider),
          ),
          child: Icon(Icons.music_note_outlined, size: size * 0.3, color: LpColors.textSecondary),
        )
      : Hero(
          tag: albumCoverTag(album.key),
          child: CoverArt(
            song: album.coverSong,
            size: size,
            filterQuality: size * MediaQuery.devicePixelRatioOf(context) >= 500
                ? FilterQuality.high
                : FilterQuality.medium,
          ),
        );
}
