import 'package:material_ui/material_ui.dart';

import '../core/layout.dart';

/// True while a cover is zoomed in, or flying in or out of the zoom. A Hero
/// with its own flight (the album sleeve, which pulls its record out) flies
/// as a plain cover then: see [AlbumCoverHero].
bool coverZoomInFlight = false;

const _zoomIn = Duration(milliseconds: 280);
const _zoomOut = Duration(milliseconds: 220);

/// Shows a cover over most of the screen, flying from its place (Hero).
/// Pinch/scroll to zoom; tap anywhere or the close button to go back.
///
/// [builder] receives the side of the square to draw.
Future<void> openCoverViewer(
  BuildContext context, {
  required Object heroTag,
  required Widget Function(double side) builder,
}) async {
  coverZoomInFlight = true;
  // Phone: over the whole screen, so the cover sits in its middle. Computer:
  // over the page it was opened from (the side bar and player bar stay clear).
  await Navigator.of(context, rootNavigator: !isWideLayout(context)).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.92),
      transitionDuration: _zoomIn,
      reverseTransitionDuration: _zoomOut,
      pageBuilder: (context, _, _) => _CoverViewer(heroTag: heroTag, builder: builder),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
  );
  // The way back flies after the pop: wait for it to land.
  await Future<void>.delayed(_zoomOut + const Duration(milliseconds: 80));
  coverZoomInFlight = false;
}

class _CoverViewer extends StatelessWidget {
  const _CoverViewer({required this.heroTag, required this.builder});
  final Object heroTag;
  final Widget Function(double side) builder;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final side = (size.shortestSide * 0.94).clamp(100.0, 900.0);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).pop(),
      child: Stack(
        children: [
          Center(
            child: InteractiveViewer(
              maxScale: 4,
              child: Hero(
                tag: heroTag,
                // The cover alone, both ways: no record, no lift.
                flightShuttleBuilder: (_, _, _, _, _) =>
                    LayoutBuilder(builder: (context, c) => builder(c.biggest.shortestSide)),
                // Square corners, like a real sleeve.
                child: SizedBox.square(dimension: side, child: builder(side)),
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
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
