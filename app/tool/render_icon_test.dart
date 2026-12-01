// Renders the app icon PNGs from the same painter used in the app.
// Run:  flutter test tool/render_icon_test.dart
// then: dart run flutter_launcher_icons
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/theme.dart';
import 'package:liveplayer/widgets/lp_logo.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _render(String path, {required bool background, required double scale}) async {
  const size = 1024.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  if (background) {
    canvas.drawRect(const Rect.fromLTWH(0, 0, size, size), Paint()..color = LpColors.background);
  }
  final logo = size * scale;
  canvas.translate((size - logo) / 2, (size - logo) / 2);
  LpLogoPainter(color: LpColors.accentBright).paint(canvas, const Size.square(size) * scale);
  final image = await recorder.endRecording().toImage(size.toInt(), size.toInt());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  await File(path).create(recursive: true);
  await File(path).writeAsBytes(bytes!.buffer.asUint8List());
}

void main() {
  testWidgets('render app icon', (tester) async {
    await tester.runAsync(() async {
      // Full icon (iOS, Windows, legacy Android): logo on charcoal.
      await _render('assets/icon/app_icon.png', background: true, scale: 0.62);
      // Android adaptive foreground: transparent, inside the 66% safe zone.
      await _render('assets/icon/app_icon_foreground.png', background: false, scale: 0.5);
    });
  });
}
