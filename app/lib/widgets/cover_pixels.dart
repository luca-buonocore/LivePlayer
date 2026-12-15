import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The picture in [bytes] as raw RGBA pixels, [side] by [side]; null when it
/// cannot be read.
///
/// Decoded in Dart, off the main thread, and not with `Image.toByteData`:
/// that one has the picture on the graphics card and copies it back, and on
/// Windows the engine has crashed in that copy, while the app was starting.
Future<Uint8List?> coverPixels(Uint8List bytes, int side) => Isolate.run(() {
  try {
    final picture = img.decodeImage(bytes);
    if (picture == null) return null;
    return img
        .copyResize(
          picture.convert(format: img.Format.uint8, numChannels: 4, alpha: 255),
          width: side,
          height: side,
          interpolation: img.Interpolation.average,
        )
        .getBytes(order: img.ChannelOrder.rgba);
  } on Object {
    return null; // not a picture, or a broken one
  }
});
