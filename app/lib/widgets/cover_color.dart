import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../providers.dart';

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
    final codec = await ui.instantiateImageCodec(
      await file.readAsBytes(),
      targetWidth: 32,
      targetHeight: 32,
    );
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    frame.image.dispose();
    codec.dispose();
    if (data == null) return null;
    final accent = accentFromPixels(data.buffer.asUint8List());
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
