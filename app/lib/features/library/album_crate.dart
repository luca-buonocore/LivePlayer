import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../widgets/cover_art.dart';
import 'library_logic.dart';

/// The library as a stack of records: the front one shows its whole cover,
/// the next ones peek out behind it. Swipe (drag or mouse wheel on PC) to
/// flip through them; tap the front one to open it.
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

  /// Records visible behind the front one.
  static const _behind = 4;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  double get _page => _pages.hasClients && _pages.position.haveDimensions ? _pages.page ?? 0 : 0;

  void _flip(int by) {
    final target = (_page.round() + by).clamp(0, widget.albums.length - 1);
    _pages.animateToPage(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final albums = widget.albums;
    return LayoutBuilder(
      builder: (context, c) {
        // Stack (cover + peeking records) plus ~90 px of title and artist
        // below must fit the height.
        final cover = math
            .min(math.min(c.maxWidth - 48, 400.0), (c.maxHeight - 110) / 1.36)
            .clamp(80.0, 400.0);
        final peek = cover * 0.09;
        final stackHeight = cover + peek * _behind;
        final left = (c.maxWidth - cover) / 2;

        return Listener(
          // Mouse wheel on PC: one record per notch.
          onPointerSignal: (event) {
            if (event is! PointerScrollEvent) return;
            final now = DateTime.now();
            if (now.difference(_lastWheel) < const Duration(milliseconds: 180)) return;
            _lastWheel = now;
            _flip(event.scrollDelta.dy > 0 ? 1 : -1);
          },
          // Scrolling up and down flips the records too (the natural
          // gesture on a phone), anywhere on the page: dragging up brings
          // the next record forward, like scrolling down a list.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (_) => _dragStart(),
            onVerticalDragUpdate: (d) => _dragBy(d.delta.dy, perRecord: cover * 0.6),
            onVerticalDragEnd: (d) => _dragEnd(d.velocity.pixelsPerSecond.dy),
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
                      // Gestures: an invisible pager on top of everything.
                      Positioned.fill(
                        child: ScrollConfiguration(
                          // Drag with the mouse too, not only touch.
                          behavior: ScrollConfiguration.of(context)
                              .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
                          child: PageView.builder(
                            controller: _pages,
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
                            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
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

  /// Grab the records: stop any flip still animating.
  void _dragStart() {
    if (_pages.hasClients) _pages.position.jumpTo(_pages.position.pixels);
  }

  /// Follows the finger: [perRecord] pixels of vertical drag move one record.
  void _dragBy(double dy, {required double perRecord}) {
    if (!_pages.hasClients) return;
    final p = _pages.position;
    final pixels = p.pixels - dy * p.viewportDimension / perRecord;
    p.jumpTo(pixels.clamp(p.minScrollExtent, p.maxScrollExtent));
  }

  /// Settles on a record: a quick flick goes on to the next one, a slow
  /// release snaps to the nearest.
  void _dragEnd(double velocityY) {
    if (!_pages.hasClients) return;
    final page = _page;
    final int target;
    if (velocityY < -250) {
      target = page.floor() + 1;
    } else if (velocityY > 250) {
      target = page.ceil() - 1;
    } else {
      target = page.round();
    }
    _pages.animateToPage(
      target.clamp(0, widget.albums.length - 1),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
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
              child: _Record(album: albums[i], size: cover, shade: (d * 0.18).clamp(0, 0.75)),
            ),
          ),
        );
      } else {
        // Flipped forward and out to the left.
        records.add(
          Positioned(
            key: ValueKey(i),
            left: left + d * c.maxWidth * 0.9,
            top: peek * _behind,
            child: Opacity(
              opacity: (1 + d).clamp(0.0, 1.0),
              child: Transform.rotate(
                angle: d * 0.25,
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
  const _Record({required this.album, required this.size, required this.shade});
  final AlbumGroup album;
  final double size;
  final double shade;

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
        : CoverArt(song: album.coverSong, size: size, radius: LpRadius.small),
  );
}
