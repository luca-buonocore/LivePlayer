import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db/database.dart';
import '../providers.dart';

/// Song cover from local storage, or a generated gradient placeholder.
class CoverArt extends ConsumerWidget {
  const CoverArt({
    super.key,
    required this.song,
    this.size = 48,
    this.filterQuality = FilterQuality.medium,
  });

  final Song? song;
  final double size;

  /// High for a large cover, shown at half its pixels or more: medium mixes
  /// in a smaller copy of the picture, and softens it.
  final FilterQuality filterQuality;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coverPath = song?.coverPath;
    Widget child;
    if (coverPath != null) {
      final file = File(ref.watch(appPathsProvider).absolute(coverPath));
      child = Image.file(
        file,
        width: size,
        height: size,
        filterQuality: filterQuality,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        // Fade in instead of popping in while scrolling.
        frameBuilder: (_, image, frame, sync) => sync
            ? image
            : AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                duration: const Duration(milliseconds: 200),
                child: image,
              ),
        errorBuilder: (_, _, _) => _placeholder(),
      );
    } else {
      child = _placeholder();
    }
    return ClipRect(
      child: SizedBox.square(dimension: size, child: child),
    );
  }

  Widget _placeholder() {
    // Brand-consistent placeholder: deep oxide-red to charcoal, with a small
    // per-song variation so lists do not look flat.
    final seed = (song?.title ?? '').hashCode.abs();
    final c1 = HSLColor.fromAHSL(
      1,
      (seed % 16).toDouble(),
      0.62,
      0.22 + (seed % 7) / 100,
    ).toColor();
    const c2 = Color(0xFF161616);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [c1, c2],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Icon(
          Icons.music_note_outlined,
          size: size * 0.42,
          color: Colors.white.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}
