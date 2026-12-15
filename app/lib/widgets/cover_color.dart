import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../providers.dart';
import 'cover_pixels.dart';
import 'disk_cached_image.dart';

/// The most characteristic color of an image, from its raw RGBA pixels:
/// the average of the pixels weighted by how colorful they are, so a red
/// cover on black gives red, not dark grey. Null for an empty image.
Color? accentFromPixels(Uint8List rgba) {
  var r = 0.0, g = 0.0, b = 0.0, total = 0.0;
  var plainR = 0.0, plainG = 0.0, plainB = 0.0;
  var count = 0;
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue; // transparent
    final pr = rgba[i] / 255, pg = rgba[i + 1] / 255, pb = rgba[i + 2] / 255;
    final maxC = [pr, pg, pb].reduce((a, c) => a > c ? a : c);
    final minC = [pr, pg, pb].reduce((a, c) => a < c ? a : c);
    final saturation = maxC == 0 ? 0.0 : (maxC - minC) / maxC;
    // Colorful and not too dark pixels count the most.
    final weight = saturation * saturation * maxC + 0.001;
    r += pr * weight;
    g += pg * weight;
    b += pb * weight;
    total += weight;
    plainR += pr;
    plainG += pg;
    plainB += pb;
    count++;
  }
  if (count == 0) return null;
  final weighted = Color.from(alpha: 1, red: r / total, green: g / total, blue: b / total);
  final plain = Color.from(
    alpha: 1,
    red: plainR / count,
    green: plainG / count,
    blue: plainB / count,
  );
  // A grey cover stays grey instead of amplifying noise.
  return HSLColor.fromColor(weighted).saturation < 0.15 ? plain : weighted;
}

/// The colours of a cover as one would name them: [main], the colour of the
/// cover (the yellow of a yellow background, even with a pink coat and a
/// white guitar on it; the black of a black cover with a small yellow
/// title), and [second], the most present one clearly different from it.
typedef CoverPalette = ({Color main, Color? second});

/// [CoverPalette] of raw RGBA pixels (a square image); null when empty.
///
/// Pixels are sorted into boxes of similar colour (8 levels a channel). A
/// box scores its pixels, most of those of the boxes next to it (a gradient
/// is one colour), double for the pixels along the edges (the background
/// is there), and up to 2.5 times as much when it is vivid: one names a
/// cover by its colour, not by the whites, greys and skin tones on it. The
/// colour is the average of the pixels of the box: a colour of the cover,
/// never a mix of two.
CoverPalette? paletteFromPixels(Uint8List rgba) {
  final weight = <int, double>{};
  final count = <int, int>{};
  final sums = <int, List<double>>{};
  final slots = rgba.length ~/ 4;
  final side = math.sqrt(slots).round();
  final square = side * side == slots && side >= 8;
  final rim = side * 0.12;
  var pixels = 0;
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue; // transparent
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    final box = (r >> 5) << 6 | (g >> 5) << 3 | (b >> 5);
    var w = 1.0;
    if (square) {
      final x = (i ~/ 4) % side, y = (i ~/ 4) ~/ side;
      if (x < rim || y < rim || x >= side - rim || y >= side - rim) w = 2;
    }
    weight[box] = (weight[box] ?? 0) + w;
    count[box] = (count[box] ?? 0) + 1;
    final sum = sums.putIfAbsent(box, () => [0, 0, 0]);
    sum[0] += r;
    sum[1] += g;
    sum[2] += b;
    pixels++;
  }
  if (pixels == 0) return null;
  Color colorOf(int box) {
    final sum = sums[box]!, n = count[box]!;
    return Color.fromARGB(255, sum[0] ~/ n, sum[1] ~/ n, sum[2] ~/ n);
  }

  final scores = <int, double>{};
  for (final box in weight.keys) {
    final r = box >> 6, g = box >> 3 & 7, b = box & 7;
    var near = 0.0;
    for (var dr = -1; dr <= 1; dr++) {
      for (var dg = -1; dg <= 1; dg++) {
        for (var db = -1; db <= 1; db++) {
          final nr = r + dr, ng = g + dg, nb = b + db;
          if ((dr | dg | db) == 0 || nr < 0 || ng < 0 || nb < 0 || nr > 7 || ng > 7 || nb > 7) {
            continue;
          }
          near += weight[nr << 6 | ng << 3 | nb] ?? 0;
        }
      }
    }
    final hsv = HSVColor.fromColor(colorOf(box));
    scores[box] = (weight[box]! + near * 0.75) * (1 + 1.5 * hsv.saturation * hsv.value);
  }

  final ranked = scores.keys.toList()..sort((a, b) => scores[b]!.compareTo(scores[a]!));
  final main = colorOf(ranked.first);
  Color? second;
  for (final box in ranked.skip(1)) {
    if (count[box]! < pixels * 0.02) continue; // a speck
    final c = colorOf(box);
    final dr = c.r - main.r, dg = c.g - main.g, db = c.b - main.b;
    if (dr * dr + dg * dg + db * db > 0.12) {
      second = c;
      break;
    }
  }
  return (main: main, second: second);
}

/// [CoverPalette] of a cover, a file or from the network; null when it
/// cannot be read. Kept by [key] (the album), once per run.
Future<CoverPalette?> coverPalette(Object key, ImageProvider cover) =>
    _palettes[key] ??= _readPalette(cover);

final _palettes = <Object, Future<CoverPalette?>>{};

Future<CoverPalette?> _readPalette(ImageProvider cover) async {
  final file = switch (cover) {
    FileImage(:final file) => file,
    DiskCachedImage() => cover.file,
    _ => null,
  };
  if (file != null && await file.exists()) {
    final pixels = await coverPixels(await file.readAsBytes(), 48);
    return pixels == null ? null : paletteFromPixels(pixels);
  }
  // Not on disk yet.
  final done = Completer<CoverPalette?>();
  final stream = ResizeImage(cover, width: 48, height: 48).resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) async {
      stream.removeListener(listener);
      try {
        final data = await info.image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (!done.isCompleted) {
          done.complete(data == null ? null : paletteFromPixels(data.buffer.asUint8List()));
        }
      } catch (_) {
        if (!done.isCompleted) done.complete(null);
      } finally {
        info.dispose();
      }
    },
    onError: (_, _) {
      stream.removeListener(listener);
      if (!done.isCompleted) done.complete(null);
    },
  );
  stream.addListener(listener);
  return done.future;
}

/// Version of [color] usable as a dark background behind white text.
Color backgroundTint(Color color) {
  final hsl = HSLColor.fromColor(color);
  return hsl
      .withLightness(hsl.lightness.clamp(0.20, 0.32))
      .withSaturation((hsl.saturation * 0.9).clamp(0.0, 0.75))
      .toColor();
}

/// Accent of a local cover (relative path); null when there is none.
final coverColorProvider = FutureProvider.family<Color?, String>((ref, coverPath) async {
  final file = File(ref.watch(appPathsProvider).absolute(coverPath));
  if (!await file.exists()) return null;
  try {
    final pixels = await coverPixels(await file.readAsBytes(), 32);
    if (pixels == null) return null;
    final accent = accentFromPixels(pixels);
    return accent == null ? null : backgroundTint(accent);
  } catch (_) {
    return null;
  }
});

/// The brand color used when a song has no cover.
const defaultTint = Color(0xFF3A1414);

/// Fills the area with a vertical gradient from [color] to the app
/// background, animating when the color changes (next song).
class TintedBackground extends StatelessWidget {
  const TintedBackground({super.key, required this.color, required this.child});

  final Color? color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: color ?? defaultTint),
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeOut,
      builder: (context, value, child) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [value ?? defaultTint, LpColors.background],
            stops: const [0, 0.75],
          ),
        ),
        child: child,
      ),
      child: child,
    );
  }
}
