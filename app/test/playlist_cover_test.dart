import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/features/playlists/playlist_cover.dart';
import 'package:liveplayer/providers.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('wide pictures on the sleeve are not blown up soft', (tester) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('lp_cover');
    addTearDown(() => dir.deleteSync(recursive: true));
    // A video frame: 1280 x 720.
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
          .drawRect(const Rect.fromLTWH(0, 0, 1280, 720), Paint()..color = const Color(0xFF3366AA));
      final image = await recorder.endRecording().toImage(1280, 720);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory('${dir.path}/covers').createSync();
      for (final n in ['a', 'b', 'c', 'd']) {
        File('${dir.path}/covers/$n.png').writeAsBytesSync(png!.buffer.asUint8List());
      }
    });
    final playlist = Playlist(
      id: 1,
      name: 'Notte',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPathsProvider.overrideWithValue(AppPaths(dir)),
          playlistCoversProvider(1).overrideWith(
            (ref) => Stream.value(const [
              'covers/a.png',
              'covers/b.png',
              'covers/c.png',
              'covers/d.png',
            ]),
          ),
        ],
        child: MaterialApp(home: Center(child: PlaylistCover(playlist: playlist, size: 180))),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    final images = tester.widgetList<RawImage>(find.byType(RawImage)).toList();
    expect(images, hasLength(4));
    for (final raw in images) {
      // Each quarter is 90 points, 270 pixels: the picture has at least that
      // many in both directions.
      expect(raw.image, isNotNull);
      expect(raw.image!.height, greaterThanOrEqualTo(270));
      expect(raw.image!.width, greaterThanOrEqualTo(270));
    }
  });
}
