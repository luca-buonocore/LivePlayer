import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import 'album_crate.dart';
import 'album_flip.dart';
import 'library_logic.dart';

/// The library in a wide window on a computer: the names of the albums,
/// large, beside the cover of the one they are on. Going through them everything
/// moves at once and without steps: the list, the white from a name to the
/// next, a cover into the other. A click on a name gets to it, on the one in front (or on the
/// cover) opens the album.
class AlbumTitles extends ConsumerStatefulWidget {
  const AlbumTitles({
    super.key,
    required this.albums,
    required this.onOpen,
    this.onActions,
    this.playButton,
  });

  final List<AlbumGroup> albums;
  final void Function(AlbumGroup album) onOpen;
  final void Function(AlbumGroup album)? onActions;

  /// Below the cover.
  final Widget Function(AlbumGroup album)? playButton;

  static bool fits(BuildContext context) =>
      isWideLayout(context) &&
      switch (defaultTargetPlatform) {
        TargetPlatform.windows || TargetPlatform.macOS || TargetPlatform.linux => true,
        _ => false,
      };

  @override
  ConsumerState<AlbumTitles> createState() => _AlbumTitlesState();
}

class _AlbumTitlesState extends ConsumerState<AlbumTitles>
    with SingleTickerProviderStateMixin, AlbumFlip {
  @override
  List<AlbumGroup> get albums => widget.albums;

  /// The names as built: moving them does not build them again.
  final _built = <int, Widget>{};
  double _fontSize = 0;

  /// The names and the cover together, at their widest: in a larger window
  /// the room goes to the sides.
  static const _maxContent = 1500.0;
  static const _top = 24.0;

  /// The play button and the details below the cover.
  static const _details = 84.0;

  /// Larger than this the covers, 1000 pixels wide, start to look soft.
  static const _maxCover = 560.0;

  @override
  void didUpdateWidget(AlbumTitles old) {
    super.didUpdateWidget(old);
    if (identical(old.albums, widget.albums)) return;
    _built.clear();
    albumsChanged();
  }

  Widget _name(int i) => _built[i] ??= _Name(
    widget.albums[i].name,
    index: i,
    position: position,
    fontSize: _fontSize,
    onTap: () => i == front.value ? widget.onOpen(widget.albums[i]) : show(i),
    onSecondaryTap: widget.onActions == null ? null : () => widget.onActions!(widget.albums[i]),
  );

  /// How far the list goes up for each album. It moves all the way, also
  /// near its ends: the name in front comes down with it, from the first
  /// line to the last.
  double _scrollPerAlbum(double height, double line) =>
      math.max(0, _top * 2 + line * widget.albums.length - height) / math.max(1, last);

  /// The names in view.
  List<Widget> _names(double height, double line) {
    final scrolled = page * _scrollPerAlbum(height, line);
    final first = math.max(0, ((scrolled - _top) / line).floor());
    final end = math.min(last, ((scrolled + height - _top) / line).floor());
    return [
      for (var i = first; i <= end; i++)
        Positioned(
          key: ValueKey(i),
          left: 0,
          right: 0,
          top: _top + i * line - scrolled,
          height: line,
          child: _name(i),
        ),
    ];
  }

  /// The cover in front; on the way to the next one, that one over it.
  Widget _covers(double size) {
    final page = this.page;
    final below = page.floor();
    return Stack(
      children: [
        for (var i = below; i <= page.ceil(); i++)
          Opacity(
            key: ValueKey(i),
            opacity: i == below ? 1 : page - below,
            child: RepaintBoundary(
              child: AlbumSleeve(album: widget.albums[i], size: size),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final margin = math
          .max((c.maxWidth - _maxContent) / 2, (c.maxWidth * 0.1).clamp(32.0, 220.0))
          .floorToDouble();
      final cover = math
          .min(math.min(c.maxHeight - _top - _details, c.maxWidth * 0.36), _maxCover)
          .clamp(80.0, _maxCover)
          .floorToDouble(); // whole pixels: a cover across two is blurred
      // Between the cover and the names.
      final gap = (c.maxWidth * 0.07).clamp(64.0, 140.0).floorToDouble();
      final above = ((c.maxHeight - cover - _details) / 2).floorToDouble();
      final fontSize = math.min(c.maxWidth * 0.028, c.maxHeight / 16).clamp(24.0, 50.0);
      if (fontSize != _fontSize) {
        _fontSize = fontSize;
        _built.clear();
      }
      final line = (fontSize * 1.5).roundToDouble();
      final scroll = _scrollPerAlbum(c.maxHeight, line);
      perAlbum = scroll > 0 ? scroll : line;
      final actions = widget.onActions;
      AlbumGroup shown() => widget.albums[math.min(front.value, last)];

      return Listener(
        onPointerSignal: (event) {
          if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
            wheel(event.scrollDelta.dy);
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (_) => dragStart(),
          onVerticalDragUpdate: (d) => dragBy(-d.delta.dy),
          onVerticalDragEnd: (d) => dragEnd(-d.velocity.pixelsPerSecond.dy),
          onVerticalDragCancel: () => dragEnd(0),
          child: Stack(
            children: [
              Positioned(
                left: margin + cover + gap,
                right: margin,
                top: 0,
                bottom: 0,
                child: RepaintBoundary(
                  child: ClipRect(
                    child: AnimatedBuilder(
                      animation: position,
                      builder: (context, _) => Stack(children: _names(c.maxHeight, line)),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: margin,
                top: above,
                width: cover,
                child: Column(
                  children: [
                    GestureDetector(
                      onTap: () => widget.onOpen(shown()),
                      onSecondaryTap: actions == null ? null : () => actions(shown()),
                      child: SizedBox.square(
                        dimension: cover,
                        child: AnimatedBuilder(
                          animation: position,
                          builder: (context, _) => _covers(cover),
                        ),
                      ),
                    ),
                    SizedBox(
                      height: _details,
                      child: ValueListenableBuilder(
                        valueListenable: front,
                        builder: (context, _, _) =>
                            _Details(shown(), position: position, play: widget.playButton),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _Name extends StatefulWidget {
  const _Name(
    this.name, {
    required this.index,
    required this.position,
    required this.fontSize,
    required this.onTap,
    this.onSecondaryTap,
  });

  final String name;
  final int index;
  final ValueNotifier<double> position;
  final double fontSize;
  final VoidCallback onTap;
  final VoidCallback? onSecondaryTap;

  @override
  State<_Name> createState() => _NameState();
}

class _NameState extends State<_Name> {
  bool _hovered = false;

  /// The text as built, for its [_alpha]: only the names coming to the front
  /// and leaving it change as the list moves.
  Widget? _text;
  double _alpha = 0;

  @override
  void didUpdateWidget(_Name old) {
    super.didUpdateWidget(old);
    _text = null;
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onSecondaryTap: widget.onSecondaryTap,
        child: ValueListenableBuilder(
          valueListenable: widget.position,
          builder: (context, position, _) {
            // White when in front, and the more the nearer it gets.
            final near = math.max(0.0, 1 - (position - widget.index).abs());
            final rest = _hovered ? 0.65 : 0.3;
            final alpha = rest + (1 - rest) * near;
            if (_text != null && alpha == _alpha) return _text!;
            _alpha = alpha;
            return _text = Semantics(
              button: true,
              selected: near > 0.5,
              child: Text(
                widget.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: LpFonts.display,
                  fontSize: widget.fontSize,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  letterSpacing: widget.fontSize * -0.028,
                  color: LpColors.textPrimary.withValues(alpha: alpha),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

/// The name is in the list: here the button to play it, whose it is and how
/// much music.
class _Details extends StatelessWidget {
  const _Details(this.album, {required this.position, this.play});

  final AlbumGroup album;
  final ValueNotifier<double> position;
  final Widget Function(AlbumGroup album)? play;

  @override
  Widget build(BuildContext context) {
    final minutes = (album.totalDurationMs / 60000).round();
    return Row(
      children: [
        // The icon, not the space around it, lines up with the cover.
        if (play != null) Transform.translate(offset: const Offset(-11, 0), child: play!(album)),
        Expanded(
          child: ValueListenableBuilder(
            valueListenable: position,
            // Gone halfway between two albums, where it changes.
            builder: (context, position, child) =>
                Opacity(opacity: (2 * (position - position.round()).abs() - 1).abs(), child: child),
            child: Text(
              [
                if (!album.isLoose) album.artist,
                if (!album.isLoose && album.year != null) '${album.year}',
                album.songs.length == 1 ? '1 brano' : '${album.songs.length} brani',
                if (minutes > 0) '$minutes min',
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, color: LpColors.textSecondary),
            ),
          ),
        ),
      ],
    );
  }
}
