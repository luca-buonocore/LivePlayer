import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import 'cover_art.dart';
import 'vinyl_disc.dart';

/// The record of the player going back into its sleeve on the album page:
/// tapped in the player, it leaves from where it spins and, still spinning,
/// comes to the side of the album's sleeve, level with it; then it slides
/// half into it, like a hand putting it back.
///
/// [start] puts the record over everything at once (the player closes under
/// it); the album page, once laid out, tells where its sleeve is with
/// [landing] and the flight begins. Until it lands the page hides its own
/// record ([flyingTo]).
class DiscFlight {
  DiscFlight._(this.albumKey, this.song, this.from, this.fromLabel);

  final String albumKey;
  final Song song;
  final Rect from;
  final double fromLabel;

  final _target = ValueNotifier<({Rect sleeve, Rect disc, Song song})?>(null);
  OverlayEntry? _entry;
  Timer? _giveUp;

  /// How long the record takes to reach the sleeve (the album page fades in
  /// in the same time).
  static const duration = Duration(milliseconds: 900);

  static DiscFlight? _current;

  /// The album whose record is flying in, if any.
  static final flyingTo = ValueNotifier<String?>(null);

  /// The flight waiting for album [albumKey]'s page to tell where to land.
  static DiscFlight? landing(String albumKey) {
    final f = _current;
    return f != null && f.albumKey == albumKey && f._target.value == null ? f : null;
  }

  static void start(
    OverlayState overlay, {
    required String albumKey,
    required Song song,
    required Rect from,
    required double fromLabel,
  }) {
    _current?._end();
    final flight = DiscFlight._(albumKey, song, from, fromLabel);
    _current = flight;
    flyingTo.value = albumKey;
    flight._entry = OverlayEntry(builder: (_) => _DiscFlightView(flight: flight));
    overlay.insert(flight._entry!);
    // The page never showed up: do not leave a record floating.
    flight._giveUp = Timer(const Duration(seconds: 2), () {
      if (flight._target.value == null) flight._end();
    });
  }

  /// Where to go: the sleeve and the record's place beside it (global), and
  /// the song the album page's record shows (so it goes on turning from the
  /// same angle when the page takes over).
  void land({required Rect sleeve, required Rect disc, required Song song}) =>
      _target.value = (sleeve: sleeve, disc: disc, song: song);

  void _end() {
    _giveUp?.cancel();
    _entry?.remove();
    _entry = null;
    if (identical(_current, this)) {
      _current = null;
      flyingTo.value = null;
    }
  }
}

class _DiscFlightView extends StatefulWidget {
  const _DiscFlightView({required this.flight});

  final DiscFlight flight;

  @override
  State<_DiscFlightView> createState() => _DiscFlightViewState();
}

class _DiscFlightViewState extends State<_DiscFlightView> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: DiscFlight.duration)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.flight._end();
    });

  @override
  void initState() {
    super.initState();
    widget.flight._target.addListener(_go);
  }

  void _go() {
    if (widget.flight._target.value != null) _controller.forward();
  }

  @override
  void dispose() {
    widget.flight._target.removeListener(_go);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.flight;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final target = f._target.value;
          final v = _controller.value;
          // First to the side of the sleeve, level with it and all out;
          // then into it, slowing down as it goes in.
          final come = Curves.easeInOutCubic.transform(const Interval(0, 0.6).transform(v));
          final slide = Curves.easeOutCubic.transform(const Interval(0.6, 1).transform(v));
          Rect rect;
          if (target == null) {
            rect = f.from;
          } else {
            final beside = target.disc.translate(target.sleeve.width * 0.5, 0);
            rect = v < 0.6
                ? Rect.lerp(f.from, beside, come)!
                : Rect.lerp(beside, target.disc, slide)!;
          }
          // The sleeve shows up as the page does; the record ends behind it,
          // half inside.
          final sleeveIn = const Interval(0, 0.45).transform(v);
          final t = come;
          return Stack(
            children: [
              Positioned.fromRect(
                rect: rect,
                child: VinylDisc(
                  song: target?.song ?? f.song,
                  size: rect.shortestSide,
                  spinning: true,
                  labelFraction: lerpDouble(f.fromLabel, VinylDisc.pictureLabel, t)!,
                ),
              ),
              if (target != null)
                Positioned.fromRect(
                  rect: target.sleeve,
                  child: Opacity(
                    opacity: sleeveIn,
                    child: RepaintBoundary(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.45),
                              blurRadius: 18,
                              offset: const Offset(6, 6),
                            ),
                          ],
                        ),
                        child: CoverArt(song: f.song, size: target.sleeve.width, radius: 0),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
