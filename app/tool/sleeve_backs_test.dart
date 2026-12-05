// The drawn backs of the real covers of this PC's library, next to their
// front: flutter test tool/sleeve_backs_test.dart → build/screens/.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/theme.dart';
import 'package:liveplayer/widgets/turnable_sleeve.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
    }
    await loader.load();
  }

  await load('Manrope', ['assets/fonts/Manrope-Regular.ttf', 'assets/fonts/Manrope-Bold.ttf']);
  await load('Syne', ['assets/fonts/Syne-Bold.ttf', 'assets/fonts/Syne-ExtraBold.ttf']);
  await load('SpaceMono', ['assets/fonts/SpaceMono-Regular.ttf']);
  await load('Anton', ['assets/fonts/Anton-Regular.ttf']);
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('sleeve_backs_real', (tester) async {
    final dir = Directory('${Platform.environment['APPDATA']}/com.luca/LivePlayer/covers');
    if (!dir.existsSync()) fail('no library: ${dir.path}');
    final all =
        dir
            .listSync()
            .whereType<File>()
            .where((f) => RegExp(r'album_\d+\.jpg$').hasMatch(f.path))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    final from = int.tryParse(Platform.environment['LP_FROM'] ?? '') ?? 0;
    final covers = all.skip(from).take(18).toList();
    const side = 200.0;
    tester.view.physicalSize = const Size(side * 6 + 70, side * 6 + 60);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          child: ColoredBox(
            color: LpColors.background,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final (i, f) in covers.indexed) ...[
                    Image.file(f, width: side, height: side, fit: BoxFit.cover),
                    GeneratedSleeveBack(
                      side: side,
                      info: SleeveBackInfo(
                        artist: 'Artista $i',
                        title: 'Album $i',
                        year: 2024,
                        cover: FileImage(f),
                        tracks: [
                          for (var t = 0; t < 10; t++) (title: 'Brano ${t + 1}', seconds: 200),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.runAsync(() async {
      final boundary =
          tester.renderObject(find.byType(RepaintBoundary).first) as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/screens/sleeve_backs_real_$from.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
