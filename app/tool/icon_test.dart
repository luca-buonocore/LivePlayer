// Draws the app icon and writes it for iOS (every size of the asset
// catalog), Windows (app_icon.ico with PNG frames) and Android.
//   flutter test tool/icon_test.dart
// Also writes build/icon/preview.png to look at it.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/theme.dart';
import 'package:liveplayer/widgets/lp_logo.dart';
import 'package:material_ui/material_ui.dart';

/// The ground of all the Live icons (also ic_launcher_background on Android).
const _ground = Color(0xFF161616);

Future<Uint8List> renderPng(int size, {bool small = false}) => _png(size, (canvas) {
  canvas.drawColor(_ground, BlendMode.src);
  paintTurntable(canvas, LpColors.accentBright, small: small);
});

/// Android's foreground: transparent, inside the circle every launcher keeps.
Future<Uint8List> _foreground(int size) => _png(size, (canvas) {
  canvas
    ..translate(60, 60)
    ..scale(0.84)
    ..translate(-58.5, -55);
  paintTurntable(canvas, LpColors.accentBright, small: false);
});

Future<Uint8List> _png(int size, void Function(Canvas) paint) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder)..scale(size / 120));
  final image = await recorder.endRecording().toImage(size, size);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// An .ico file whose frames are PNGs (Windows Vista and later).
Uint8List ico(List<(int, Uint8List)> frames) {
  final header = BytesBuilder()
    ..add(_u16(0))
    ..add(_u16(1))
    ..add(_u16(frames.length));
  var offset = 6 + 16 * frames.length;
  final dir = BytesBuilder();
  for (final (size, png) in frames) {
    dir
      ..addByte(size >= 256 ? 0 : size)
      ..addByte(size >= 256 ? 0 : size)
      ..addByte(0)
      ..addByte(0)
      ..add(_u16(1))
      ..add(_u16(32))
      ..add(_u32(png.length))
      ..add(_u32(offset));
    offset += png.length;
  }
  final out = BytesBuilder()
    ..add(header.toBytes())
    ..add(dir.toBytes());
  for (final (_, png) in frames) {
    out.add(png);
  }
  return out.toBytes();
}

List<int> _u16(int v) => [v & 0xff, (v >> 8) & 0xff];
List<int> _u32(int v) => [v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff];

void main() {
  test('app icon', () async {
    // iOS: Icon-App-<points>x<points>@<scale>x.png
    final dir = Directory('ios/Runner/Assets.xcassets/AppIcon.appiconset');
    final name = RegExp(r'Icon-App-([\d.]+)x[\d.]+@(\d)x\.png$');
    for (final f in dir.listSync().whereType<File>()) {
      final m = name.firstMatch(f.path);
      if (m == null) continue;
      final points = double.parse(m[1]!);
      final px = (points * int.parse(m[2]!)).round();
      await f.writeAsBytes(await renderPng(px, small: points < 60));
    }

    // Windows.
    final frames = [
      for (final size in const [16, 24, 32, 48, 64, 128, 256])
        (size, await renderPng(size, small: size < 60)),
    ];
    await File('windows/runner/resources/app_icon.ico').writeAsBytes(ico(frames));

    // Android: the old square icon and the two layers of the new one.
    const res = 'android/app/src/main/res';
    const densities = {'mdpi': 1.0, 'hdpi': 1.5, 'xhdpi': 2.0, 'xxhdpi': 3.0, 'xxxhdpi': 4.0};
    for (final MapEntry(key: name, value: scale) in densities.entries) {
      await File('$res/mipmap-$name/ic_launcher.png')
          .writeAsBytes(await renderPng((48 * scale).round(), small: true));
      await File('$res/drawable-$name/ic_launcher_foreground.png')
          .writeAsBytes(await _foreground((108 * scale).round()));
    }
    await File('assets/icon/app_icon.png').writeAsBytes(await renderPng(1024));
    await File('assets/icon/app_icon_foreground.png').writeAsBytes(await _foreground(1024));

    await Directory('build/icon').create(recursive: true);
    await File('build/icon/preview.png').writeAsBytes(await renderPng(512));
    for (final size in const [16, 24, 32, 48]) {
      await File('build/icon/small_$size.png').writeAsBytes(await renderPng(size, small: true));
    }
  });
}
