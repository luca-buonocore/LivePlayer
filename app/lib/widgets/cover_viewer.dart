import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'turnable_sleeve.dart';
import '../features/usage/usage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// True while a cover is zoomed in, or flying in or out of the zoom. A Hero
/// with its own flight (the album sleeve, which pulls its record out) flies
/// as a plain cover then: see [AlbumCoverHero].
bool coverZoomInFlight = false;

const _zoomIn = Duration(milliseconds: 280);
const _zoomOut = Duration(milliseconds: 220);

/// A sleeve turns around once while it flies in: slowly, the app is meant
/// to be calm.
const _sleeveIn = Duration(milliseconds: 1500);

/// Shows a cover over most of the screen, flying from its place (Hero).
/// Pinch/scroll to zoom; tap around it or the close button to go back.
/// With [back] it is a sleeve to turn around (drag, or tap to flip).
///
/// [builder] receives the side of the square to draw.
Future<void> openCoverViewer(
  BuildContext context, {
  required Object heroTag,
  required Widget Function(double side) builder,
  SleeveBackInfo? back,
}) async {
  coverZoomInFlight = true;
  // Over the whole window, the player bar too: only the cover.
  await Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.92),
      transitionDuration: back == null ? _zoomIn : _sleeveIn,
      reverseTransitionDuration: _zoomOut,
      pageBuilder: (context, _, _) => _CoverViewer(heroTag: heroTag, builder: builder, back: back),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
  );
  // The way back flies after the pop: wait for it to land.
  await Future<void>.delayed(_zoomOut + const Duration(milliseconds: 80));
  coverZoomInFlight = false;
}

class _CoverViewer extends StatefulWidget {
  const _CoverViewer({required this.heroTag, required this.builder, this.back});
  final Object heroTag;
  final Widget Function(double side) builder;
  final SleeveBackInfo? back;

  @override
  State<_CoverViewer> createState() => _CoverViewerState();
}

class _CoverViewerState extends State<_CoverViewer> {
  final _sleeve = TurnableSleeveController();

  /// The front first: the way back flies the front of the cover.
  Future<void> _close() async {
    await _sleeve.showFront();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final heroTag = widget.heroTag;
    final builder = widget.builder;
    final back = widget.back;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      // Text styles of the app (this page has no Scaffold).
      child: Material(
        type: MaterialType.transparency,
        // A turning sleeve leaves room around it for its corners.
        child: LayoutBuilder(
          builder: (context, c) {
            final room = back == null
                ? c.biggest.shortestSide * 0.94
                : math.min(c.maxWidth, c.maxHeight) * 0.86;
            final side = room.clamp(100.0, 900.0);
            return _gestures(context, heroTag, builder, back, side);
          },
        ),
      ),
    );
  }

  Widget _gestures(
    BuildContext context,
    Object heroTag,
    Widget Function(double side) builder,
    SleeveBackInfo? back,
    double side,
  ) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _close,
      child: Stack(
        children: [
          Center(
            child: back == null
                ? InteractiveViewer(
                    maxScale: 4,
                    child: Hero(
                      tag: heroTag,
                      // The cover alone, both ways: no record, no lift.
                      flightShuttleBuilder: (_, _, _, _, _) =>
                          LayoutBuilder(builder: (context, c) => builder(c.biggest.shortestSide)),
                      // Square corners, like a real sleeve.
                      child: SizedBox.square(dimension: side, child: builder(side)),
                    ),
                  )
                : Hero(
                    tag: heroTag,
                    // In: it turns around once on its way (it can be turned,
                    // and it has a back). Out: the cover alone.
                    flightShuttleBuilder: (_, animation, direction, _, _) => LayoutBuilder(
                      builder: (context, c) {
                        final s = c.biggest.shortestSide;
                        if (direction == HeroFlightDirection.pop) return builder(s);
                        return AnimatedBuilder(
                          animation: animation,
                          builder: (context, _) => SleevePose(
                            side: s,
                            // The flight is already eased (fast out, slow
                            // in): easing it again made the middle a whirl.
                            turn: animation.value * 2 * math.pi,
                            front: builder(s),
                            back: back,
                          ),
                        );
                      },
                    ),
                    child: TurnableSleeve(
                      side: side,
                      front: builder(side),
                      back: back,
                      controller: _sleeve,
                      onBack: () => ProviderScope.containerOf(
                        context,
                        listen: false,
                      ).read(usageProvider).sleeveTurned(),
                    ),
                  ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: IconButton(
                  tooltip: 'Chiudi',
                  icon: const Icon(Icons.close_outlined, size: 28),
                  onPressed: _close,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
