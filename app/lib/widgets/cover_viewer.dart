import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// Shows a cover over most of the screen, flying from its place (Hero).
/// Pinch/scroll to zoom; tap anywhere or the close button to go back.
///
/// [builder] receives the side of the square to draw.
void openCoverViewer(
  BuildContext context, {
  required Object heroTag,
  required Widget Function(double side) builder,
}) {
  Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.92),
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (context, _, _) => _CoverViewer(heroTag: heroTag, builder: builder),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
  );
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
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(LpRadius.card),
                  child: SizedBox.square(dimension: side, child: builder(side)),
                ),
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
