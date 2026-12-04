// Draws the app icon and writes it for iOS (every size of the asset
// catalog) and Windows (app_icon.ico with PNG frames).
//   flutter test tool/icon_test.dart
// Also writes build/icon/preview.png to look at it.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/theme.dart';
import 'package:liveplayer/widgets/lp_logo.dart';
import 'package:material_ui/material_ui.dart';

/// A black record on a deep red square, a little turned so the light runs
/// across its grooves; the label is the app's red with the spiral logo.
void paintIcon(Canvas canvas, double s) {
  final full = Rect.fromLTWH(0, 0, s, s);
  canvas.drawRect(
    full,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFB8352E), Color(0xFF821D1D), Color(0xFF3A0D0D)],
        stops: [0, 0.55, 1],
      ).createShader(full),
  );

  final c = Offset(s * 0.5, s * 0.5);
  final r = s * 0.385;

  // Shadow under the record.
  canvas.drawCircle(
    c + Offset(s * 0.012, s * 0.03),
    r,
    Paint()
      ..color = Colors.black.withValues(alpha: 0.55)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.035),
  );

  // The vinyl.
  canvas.drawCircle(c, r, Paint()..color = const Color(0xFF0D0D0D));
  final groove = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = math.max(0.6, s * 0.0016)
    ..color = Colors.white.withValues(alpha: 0.07);
  for (var g = r * 0.47; g < r * 0.97; g += s * 0.009) {
    canvas.drawCircle(c, g, groove);
  }
  // The light on the grooves: two opposite soft wedges.
  canvas.drawCircle(
    c,
    r,
    Paint()
      ..shader = SweepGradient(
        center: Alignment.center,
        colors: [
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: 0.16),
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: 0.10),
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: 0),
        ],
        stops: const [0.02, 0.10, 0.18, 0.52, 0.60, 0.68, 1],
      ).createShader(Rect.fromCircle(center: c, radius: r)),
  );
  // Rim.
  canvas.drawCircle(
    c,
    r - s * 0.003,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.006
      ..color = Colors.white.withValues(alpha: 0.08),
  );

  // The label with the spiral.
  final label = r * 0.42;
  canvas.drawCircle(c, label, Paint()..color = LpColors.accentBright);
  canvas.save();
  canvas.translate(c.dx - label * 0.62, c.dy - label * 0.62);
  LpLogoPainter(
    color: const Color(0xFF1A0A0A),
    dotColor: const Color(0xFFF4F4F4),
  ).paint(canvas, Size.square(label * 1.24));
  canvas.restore();
}

Future<Uint8List> renderPng(int size) async {
  final recorder = ui.PictureRecorder();
  paintIcon(Canvas(recorder), size.toDouble());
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
      final px = (double.parse(m[1]!) * int.parse(m[2]!)).round();
      await f.writeAsBytes(await renderPng(px));
    }

    // Windows.
    final frames = [
      for (final size in const [16, 24, 32, 48, 64, 128, 256]) (size, await renderPng(size)),
    ];
    await File('windows/runner/resources/app_icon.ico').writeAsBytes(ico(frames));

    await Directory('build/icon').create(recursive: true);
    await File('build/icon/preview.png').writeAsBytes(await renderPng(512));
  });
}
