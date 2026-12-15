import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:liveplayer/widgets/cover_pixels.dart';

void main() {
  test('a picture becomes small RGBA pixels, opaque, of the same colours', () async {
    final red = img.Image(width: 300, height: 300)..clear(img.ColorRgb8(200, 30, 10));
    for (final file in [img.encodeJpg(red, quality: 95), img.encodePng(red)]) {
      final pixels = (await coverPixels(file, 32))!;
      expect(pixels.length, 32 * 32 * 4);
      expect(pixels[0], closeTo(200, 6));
      expect(pixels[1], closeTo(30, 6));
      expect(pixels[2], closeTo(10, 6));
      expect(pixels[3], 255);
    }
  });

  test('what is not a picture gives null', () async {
    expect(await coverPixels(Uint8List.fromList([1, 2, 3, 4]), 32), isNull);
    expect(await coverPixels(Uint8List(0), 32), isNull);
  });
}
