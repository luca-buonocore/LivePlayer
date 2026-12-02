import '../../widgets/sleeve.dart';

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../widgets/cover_art.dart';
import 'library_logic.dart';

/// The library as a stack of records: the front one shows its whole cover,
/// the next ones peek out behind it. Scroll up and down (finger, mouse drag
/// or wheel) to flip through them; tap the front one to open it.
class AlbumCrate extends StatefulWidget {
  const AlbumCrate({super.key, required this.albums, required this.onOpen, this.onActions});

  final List<AlbumGroup> albums;
  final void Function(AlbumGroup album) onOpen;
  final void Function(AlbumGroup album)? onActions;

  @override
  State<AlbumCrate> createState() => _AlbumCrateState();
}

class _AlbumCrateState extends State<AlbumCrate> {
  final _pages = PageController();
  DateTime _lastWheel = DateTime.fromMillisecondsSinceEpoch(0);
  int _wheelTarget = 0;

  /// Records visible behind the front one.
  static const _behind = 4;

  /// Largest cover, for big windows.
  static const _maxCover = 520.0;

  /// How far each record behind peeks out, as a fraction of the cover.
  static const _minPeek = 0.035;
  static const _maxPeek = 0.09;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  double get _page => _pages.hasClients && _pages.position.haveDimensions ? _pages.page ?? 0 : 0;

  @override
  Widget build(BuildContext context) {
    final albums = widget.albums;
    return LayoutBuilder(
      builder: (context, c) {
        // Stack (cover + peeking records) plus the title and artist below
        // must fit the height. The cover comes first: as wide as the screen
        // allows (16 px margins on a phone); the records behind peek out
        // with whatever height is left, from a sliver on a phone to a tenth
        // of the cover on a large window.
        const textBlock = 108.0; // with some air above the mini player
        final room = c.maxHeight - textBlock;
        final cover = math
            .min(math.min(c.maxWidth - 32, _maxCover), room / (1 + _behind * _minPeek))
            .clamp(80.0, _maxCover);
        final peek = ((room - cover) / _behind).clamp(cover * _minPeek, cover * _maxPeek);
        final stackHeight = cover + peek * _behind;
        final left = (c.maxWidth - cover) / 2;

        return Listener(
          // Mouse wheel on PC: one record per notch; notches add up, so a
          // fast spin goes over many records.
          onPointerSignal: (event) {
            if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
            final now = DateTime.now();
            final going = now.difference(_lastWheel) < const Duration(milliseconds: 350);
            _lastWheel = now;
            final from = going ? _wheelTarget : _page.round();
            _wheelTarget = (from + (event.scrollDelta.dy > 0 ? 1 : -1)).clamp(
              0,
              widget.albums.length - 1,
            );
            _pages.animateToPage(
              _wheelTarget,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
            );
          },
          // Scrolling up and down, anywhere on the page. The front record
          // follows the finger: pulled down, it slides out and the next one
          // comes forward; pushed up, the previous one comes back. A long
          // flick glides over many records, like scrolling a web page. The
          // pager itself does not scroll: it only holds the position.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (_) => _dragStart(),
            onVerticalDragUpdate: (d) => _dragBy(d.delta.dy, perRecord: _perRecord = cover * 0.6),
            onVerticalDragEnd: (d) => _dragEnd(d.velocity.pixelsPerSecond.dy),
            onVerticalDragCancel: () => _dragEnd(0),
            child: Column(
              children: [
                const Spacer(),
                SizedBox(
                  height: stackHeight,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // The records change in number as you flip, so they live
                      // in their own Stack: the pager below must never be
                      // swapped with one of them (it would lose its position).
                      Positioned.fill(
                        child: AnimatedBuilder(
                          animation: _pages,
                          builder: (context, _) => Stack(
                            clipBehavior: Clip.none,
                            children: _records(cover, peek, left, c),
                          ),
                        ),
                      ),
                      // Taps: an invisible pager on top of everything (it
                      // only holds the position; the drags are handled above).
                      Positioned.fill(
                        child: PageView.builder(
                          controller: _pages,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: albums.length,
                          itemBuilder: (context, i) => GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: () => widget.onOpen(albums[i]),
                            onLongPress: widget.onActions == null
                                ? null
                                : () => widget.onActions!(albums[i]),
                            onSecondaryTap: widget.onActions == null
                                ? null
                                : () => widget.onActions!(albums[i]),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                AnimatedBuilder(
                  animation: _pages,
                  builder: (context, _) {
                    final album = albums[_page.round().clamp(0, albums.length - 1)];
                    return Padding(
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
                                : [
                                    album.artist,
                                    if (album.year != null) '${album.year}',
                                  ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16, color: LpColors.textSecondary),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const Spacer(),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Pixels of vertical drag per record (depends on the cover size).
  double _perRecord = 200;

  /// Grab the records: stop any glide still going.
  void _dragStart() {
    if (_pages.hasClients) _pages.position.jumpTo(_pages.position.pixels);
  }

  /// Follows the finger: one record every [perRecord] pixels, downwards to
  /// go forward.
  void _dragBy(double dy, {required double perRecord}) {
    if (!_pages.hasClients || dy == 0) return;
    final p = _pages.position;
    final pixels = p.pixels + dy * p.viewportDimension / perRecord;
    p.jumpTo(pixels.clamp(p.minScrollExtent, p.maxScrollExtent));
  }

  /// Settles on a record. After a flick the stack keeps going, like a
  /// scrolled web page: the faster the flick, the more records go by,
  /// slowing down to a stop. A slow release snaps to the nearest record.
  void _dragEnd(double velocityY) {
    if (!_pages.hasClients) return;
    final page = _page;
    final target =
        (velocityY.abs() > 250
                ? momentumTarget(page: page, recordsPerSecond: velocityY / _perRecord)
                : page.round())
            .clamp(0, widget.albums.length - 1);
    final distance = (target - page).abs();
    _pages.animateToPage(
      target,
      // Long glides take longer, but never drag on.
      duration: Duration(milliseconds: (260 + 110 * distance).clamp(260, 1500).round()),
      curve: distance > 1.5 ? Curves.decelerate : Curves.easeOutCubic,
    );
  }

  List<Widget> _records(double cover, double peek, double left, BoxConstraints c) {
    final albums = widget.albums;
    final page = _page;
    final records = <Widget>[];
    final first = math.max(0, page.floor() - 1);
    final last = math.min(albums.length - 1, page.floor() + _behind);
    // Farthest first, so nearer records are painted on top.
    for (var i = last; i >= first; i--) {
      final d = i - page;
      if (d > _behind || d < -1) continue;
      if (d >= 0) {
        records.add(
          Positioned(
            key: ValueKey(i),
            left: left,
            top: peek * (_behind - d),
            child: Transform.scale(
              scale: 1 - d * 0.05,
              alignment: Alignment.topCenter,
              child: _Record(
                album: albums[i],
                size: cover,
                shade: (d * 0.18).clamp(0, 0.75),
                // The front one flies to the album page when opened.
                hero: d < 0.5,
              ),
            ),
          ),
        );
      } else {
        // Pulled forward and down, out of the stack.
        records.add(
          Positioned(
            key: ValueKey(i),
            left: left,
            top: peek * _behind - d * cover * 0.9,
            child: Opacity(
              opacity: (1 + d).clamp(0.0, 1.0),
              child: Transform.scale(
                scale: 1 - d * 0.04,
                child: _Record(album: albums[i], size: cover, shade: 0),
              ),
            ),
          ),
        );
      }
    }
    return records;
  }
}

/// One record in its sleeve; [shade] darkens the ones further back.
class _Record extends StatelessWidget {
  const _Record({required this.album, required this.size, required this.shade, this.hero = false});
  final AlbumGroup album;
  final double size;
  final double shade;
  final bool hero;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(LpRadius.small),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.55),
          blurRadius: 14,
          offset: const Offset(0, -2),
        ),
      ],
    ),
    foregroundDecoration: BoxDecoration(
      color: Colors.black.withValues(alpha: shade),
      borderRadius: BorderRadius.circular(LpRadius.small),
    ),
    child: album.isLoose
        ? Container(
            decoration: BoxDecoration(
              color: LpColors.surfaceHigh,
              borderRadius: BorderRadius.circular(LpRadius.small),
              border: Border.all(color: LpColors.divider),
            ),
            child: Icon(Icons.music_note_outlined, size: size * 0.3, color: LpColors.textSecondary),
          )
        : hero
        ? Hero(
            tag: albumCoverTag(album.key),
            child: CoverArt(song: album.coverSong, size: size, radius: LpRadius.small),
          )
        : CoverArt(song: album.coverSong, size: size, radius: LpRadius.small),
  );
}

/// Where a flick at [recordsPerSecond] ends, from [page]: the stack glides
/// on and slows down like a scrolled page (friction), then stops on a whole
/// record, at least one away from where the finger left it.
int momentumTarget({required double page, required double recordsPerSecond}) {
  // A friction simulation with drag 0.135 travels velocity / ln(1/0.135),
  // about half a second of the starting speed.
  final glide = recordsPerSecond / 2.0;
  final target = (page + glide).round();
  if (recordsPerSecond > 0) return math.max(target, page.floor() + 1);
  return math.min(target, page.ceil() - 1);
}
