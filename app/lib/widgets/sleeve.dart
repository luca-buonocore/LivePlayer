import 'package:material_ui/material_ui.dart';

import '../data/db/database.dart';
import 'cover_art.dart';
import 'cover_viewer.dart';
import 'disc_flight.dart';
import 'vinyl_disc.dart';

/// An album sleeve with its record half pulled out to the right; the record
/// spins while the album plays.
///
/// When the page opens, the record comes out along the cover's flight (see
/// [AlbumCoverHero]): here it shows only once the page is in place, already
/// out, so the two never overlap.
class SleeveWithRecord extends StatefulWidget {
  const SleeveWithRecord({
    super.key,
    required this.song,
    required this.coverSize,
    required this.sleeve,
    this.spinning = false,
    this.albumKey,
  });

  /// The album (for the record coming from the player: [DiscFlight]).
  final String? albumKey;

  /// Any song of the album (its cover is the record label).
  final Song song;
  final double coverSize;

  /// The sleeve itself (the cover), with its own tap and Hero.
  final Widget sleeve;
  final bool spinning;

  /// How far the record comes out, as a fraction of the cover.
  static const pulledOut = 0.40;

  /// The record, as a fraction of the cover.
  static const discFraction = 0.94;

  static double widthFor(double coverSize) => coverSize * (1 + pulledOut);

  @override
  State<SleeveWithRecord> createState() => _SleeveWithRecordState();
}

class _SleeveWithRecordState extends State<SleeveWithRecord> {
  /// The record from the player, waiting to know where to land.
  void _landFlight() {
    final key = widget.albumKey;
    if (key == null) return;
    final flight = DiscFlight.landing(key);
    if (flight == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = context.findRenderObject() as RenderBox?;
      if (!mounted || box == null || !box.hasSize) return;
      final origin = box.localToGlobal(Offset.zero);
      final size = widget.coverSize;
      final disc = size * SleeveWithRecord.discFraction;
      flight.land(
        song: widget.song,
        sleeve: origin & Size.square(size),
        disc: Rect.fromLTWH(
          origin.dx + (size - disc) / 2 + size * SleeveWithRecord.pulledOut,
          origin.dy + (size - disc) / 2,
          disc,
          disc,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    _landFlight();
    final coverSize = widget.coverSize;
    final disc = coverSize * SleeveWithRecord.discFraction;
    final route = ModalRoute.of(context)?.animation;
    final record = VinylDisc(song: widget.song, size: disc, spinning: widget.spinning);
    return SizedBox(
      width: SleeveWithRecord.widthFor(coverSize),
      height: coverSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: (coverSize - disc) / 2 + coverSize * SleeveWithRecord.pulledOut,
            top: (coverSize - disc) / 2,
            child: AnimatedBuilder(
              animation: Listenable.merge([?route, DiscFlight.flyingTo]),
              // Hidden while the page comes and goes (the flying cover
              // carries its own record then) and while the player's record
              // flies in.
              builder: (context, child) => Visibility.maintain(
                visible:
                    (route == null || route.status == AnimationStatus.completed) &&
                    (widget.albumKey == null || DiscFlight.flyingTo.value != widget.albumKey),
                child: child!,
              ),
              child: record,
            ),
          ),
          Positioned(left: 0, top: 0, child: _SleeveShadow(child: widget.sleeve)),
        ],
      ),
    );
  }
}

class _SleeveShadow extends StatelessWidget {
  const _SleeveShadow({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.45),
          blurRadius: 18,
          offset: const Offset(6, 6),
        ),
      ],
    ),
    child: child,
  );
}

/// The cover of an album on its page, flying from where it was tapped
/// (library crate, search). It is like taking a record from the collection,
/// in two clear moves: the sleeve is lifted out of the pile and brought to
/// its place; then, as it settles, the record is pulled out of it, a hand's
/// gesture of its own (it speeds up, then slows down to a stop). Going back,
/// the record goes in first, then the sleeve returns to the pile.
class AlbumCoverHero extends StatelessWidget {
  const AlbumCoverHero({
    super.key,
    required this.albumKey,
    required this.song,
    required this.child,
    this.spinning = false,
  });

  final String albumKey;

  /// Any song of the album (for the record's label).
  final Song song;
  final Widget child;
  final bool spinning;

  /// The pull, in the page's opening time: it starts as the sleeve settles.
  static const _pull = Interval(0.5, 1, curve: Curves.easeInOutCubic);

  @override
  Widget build(BuildContext context) => Hero(
    tag: albumCoverTag(albumKey),
    // From the pile: lifted, then the record is pulled out. To and from the
    // zoomed cover: just the cover, on a straight path.
    createRectTween: (begin, end) => coverZoomInFlight
        ? RectTween(begin: begin, end: end)
        : LiftRectTween(begin: begin, end: end),
    flightShuttleBuilder: (_, animation, _, _, _) => AnimatedBuilder(
      animation: animation,
      builder: (context, _) => LayoutBuilder(
        builder: (context, c) {
          final size = c.biggest.shortestSide;
          if (coverZoomInFlight) return CoverArt(song: song, size: size, radius: 0);
          final disc = size * SleeveWithRecord.discFraction;
          final out = _pull.transform(animation.value);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: (size - disc) / 2 + size * SleeveWithRecord.pulledOut * out,
                top: (size - disc) / 2,
                child: VinylDisc(song: song, size: disc, spinning: spinning),
              ),
              Positioned.fill(
                child: _SleeveShadow(
                  child: CoverArt(song: song, size: size, radius: 0),
                ),
              ),
            ],
          );
        },
      ),
    ),
    child: child,
  );
}

/// The path of a sleeve taken from the pile: first lifted straight up (and
/// a little closer), then down to where it goes, where it waits for the
/// record to be pulled out (the end of the flight is all [AlbumCoverHero]'s
/// pull). The flight's [t] is already eased (fast out, slow in).
class LiftRectTween extends RectTween {
  LiftRectTween({super.begin, super.end});

  /// The share of the flight spent lifting, and where the sleeve is in
  /// place.
  static const _lift = 0.3;
  static const _placed = 0.9;

  @override
  Rect? lerp(double t) {
    final b = begin, e = end;
    if (b == null || e == null) return super.lerp(t);
    final up = Rect.fromCenter(
      center: b.center.translate(0, -b.height * 0.08),
      width: b.width * 1.03,
      height: b.height * 1.03,
    );
    if (t < _lift) return Rect.lerp(b, up, Curves.easeOut.transform(t / _lift));
    if (t >= _placed) return e;
    return Rect.lerp(up, e, Curves.easeInOut.transform((t - _lift) / (_placed - _lift)));
  }
}

/// Opens an album page from the player: the page fades in while the
/// player's record flies into its sleeve ([DiscFlight]). The cover does not
/// fly from the pile on the way in; going back, it returns to it.
Route<void> albumFromPlayerRoute(Widget page) => PageRouteBuilder<void>(
  transitionDuration: DiscFlight.duration,
  reverseTransitionDuration: const Duration(milliseconds: 650),
  pageBuilder: (_, animation, _) => _HeroesAfterArrival(
    animation: animation,
    child: EdgeSwipeBack(child: page),
  ),
  transitionsBuilder: (_, animation, _, child) => FadeTransition(
    opacity: CurvedAnimation(parent: animation, curve: const Interval(0, 0.45)),
    child: child,
  ),
);

/// No Hero flies while the page comes in; from then on they do.
class _HeroesAfterArrival extends StatefulWidget {
  const _HeroesAfterArrival({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_HeroesAfterArrival> createState() => _HeroesAfterArrivalState();
}

class _HeroesAfterArrivalState extends State<_HeroesAfterArrival> {
  late bool _arrived = widget.animation.status == AnimationStatus.completed;

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_changed);
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_changed);
    super.dispose();
  }

  void _changed(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_arrived) setState(() => _arrived = true);
  }

  @override
  Widget build(BuildContext context) => HeroMode(enabled: _arrived, child: widget.child);
}

/// Opens an album page: the page fades in while the cover flies to its
/// place with the record coming out ([AlbumCoverHero]).
Route<void> albumRoute(Widget page) => PageRouteBuilder<void>(
  transitionDuration: const Duration(milliseconds: 1300),
  reverseTransitionDuration: const Duration(milliseconds: 650),
  pageBuilder: (_, _, _) => EdgeSwipeBack(child: page),
  transitionsBuilder: (_, animation, _, child) => FadeTransition(
    opacity: CurvedAnimation(parent: animation, curve: const Interval(0, 0.4)),
    child: child,
  ),
);

/// Swipe from the left edge to the right to go back, as on iPhone pages
/// (routes with their own transition do not get it from the platform).
class EdgeSwipeBack extends StatefulWidget {
  const EdgeSwipeBack({super.key, required this.child});

  final Widget child;

  /// How far from the left edge the swipe must start.
  static const edge = 28.0;

  @override
  State<EdgeSwipeBack> createState() => _EdgeSwipeBackState();
}

class _EdgeSwipeBackState extends State<EdgeSwipeBack> {
  double _dx = 0;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      Positioned(
        left: 0,
        top: 0,
        bottom: 0,
        width: EdgeSwipeBack.edge,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: (_) => _dx = 0,
          onHorizontalDragUpdate: (d) => _dx += d.delta.dx,
          onHorizontalDragEnd: (d) {
            if (_dx > 80 || (d.primaryVelocity ?? 0) > 500) Navigator.of(context).maybePop();
          },
        ),
      ),
    ],
  );
}

/// The Hero tag of an album's cover in the library (crate, search, album page).
String albumCoverTag(String albumKey) => 'cover-$albumKey';
