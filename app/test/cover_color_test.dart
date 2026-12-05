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

  group('paletteFromPixels', () {
    // A 10x10 image: [inner] in the middle, [outer] all around (2 px).
    Uint8List framed((int, int, int) outer, (int, int, int) inner) => Uint8List.fromList([
      for (var y = 0; y < 10; y++)
        for (var x = 0; x < 10; x++)
          ...(x < 2 || y < 2 || x > 7 || y > 7
              ? [outer.$1, outer.$2, outer.$3, 255]
              : [inner.$1, inner.$2, inner.$3, 255]),
    ]);

    test('a yellow background with a pale subject in front is yellow', () {
      // 64 pale pixels in the middle, 36 yellow around them.
      final p = paletteFromPixels(framed((248, 186, 0), (240, 210, 208)))!;
      expect(p.main.b, lessThan(0.1));
      expect(p.main.r, greaterThan(0.9));
    });

    test('a black cover with a yellow title is black, with yellow second', () {
      final p = paletteFromPixels(
        Uint8List.fromList(
          pixels([(10, 10, 10, 255)], times: 80) + pixels([(240, 200, 20, 255)], times: 20),
        ),
      )!;
      expect(p.main.computeLuminance(), lessThan(0.02));
      expect(p.second, isNotNull);
      expect(p.second!.r, greaterThan(0.8));
      expect(p.second!.b, lessThan(0.2));
    });

    test('half red half blue is one of the two, never a mix', () {
      final p = paletteFromPixels(
        Uint8List.fromList(
          pixels([(220, 20, 20, 255)], times: 50) + pixels([(20, 20, 220, 255)], times: 50),
        ),
      )!;
      final isRed = p.main.r > 0.8 && p.main.b < 0.2;
      final isBlue = p.main.b > 0.8 && p.main.r < 0.2;
      expect(isRed || isBlue, isTrue);
    });

    test('a red cover with some white is red', () {
      final p = paletteFromPixels(
        Uint8List.fromList(
          pixels([(200, 30, 40, 255)], times: 60) + pixels([(250, 250, 250, 255)], times: 40),
        ),
      )!;
      expect(p.main.r, greaterThan(0.7));
      expect(p.main.g, lessThan(0.2));
    });

    test('a blue gradient is one colour, more than a flat orange', () {
      final p = paletteFromPixels(
        Uint8List.fromList(
          pixels([(20, 40, 140, 255)], times: 20) +
              pixels([(30, 60, 170, 255)], times: 20) +
              pixels([(40, 80, 200, 255)], times: 20) +
              pixels([(240, 120, 20, 255)], times: 35),
        ),
      )!;
      expect(p.main.b, greaterThan(p.main.r));
      expect(p.second!.r, greaterThan(0.8));
    });

    test('nothing to read', () {
      expect(paletteFromPixels(Uint8List(0)), isNull);
    });
  });
}
