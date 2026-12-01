import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/widgets/cover_color.dart';
import 'package:liveplayer/widgets/disk_cached_image.dart';
import 'package:material_ui/material_ui.dart';

Uint8List pixels(List<(int, int, int, int)> list, {int times = 1}) => Uint8List.fromList([
  for (var t = 0; t < times; t++)
    for (final (r, g, b, a) in list) ...[r, g, b, a],
]);

void main() {
  test('a red cover on mostly black gives red, not dark grey', () {
    final color = accentFromPixels(
      pixels([
        (10, 10, 10, 255),
        (10, 10, 10, 255),
        (10, 10, 10, 255),
        (200, 30, 30, 255),
      ], times: 50),
    )!;
    final hsl = HSLColor.fromColor(color);
    expect(hsl.hue, anyOf(lessThan(15), greaterThan(345)));
    expect(hsl.saturation, greaterThan(0.5));
  });

  test('a grey cover stays grey; transparent or empty gives null', () {
    final grey = accentFromPixels(pixels([(120, 120, 120, 255)], times: 10))!;
    expect(HSLColor.fromColor(grey).saturation, lessThan(0.05));
    expect(accentFromPixels(pixels([(255, 0, 0, 0)])), isNull);
    expect(accentFromPixels(Uint8List(0)), isNull);
  });

  test('background tint is dark enough for white text', () {
    final tint = backgroundTint(const Color(0xFFFFEE00));
    expect(HSLColor.fromColor(tint).lightness, lessThanOrEqualTo(0.33));
  });

  test('image cache file names are stable and distinct', () {
    final a = DiskCachedImage.fileNameFor('https://x/a.jpg');
    expect(a, DiskCachedImage.fileNameFor('https://x/a.jpg'));
    expect(a, isNot(DiskCachedImage.fileNameFor('https://x/b.jpg')));
    expect(a, matches(RegExp(r'^[0-9a-f]{16}\.img$')));
  });
}
