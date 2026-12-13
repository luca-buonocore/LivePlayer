import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/core/theme.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/remote/remote_models.dart';
import 'package:liveplayer/features/library/album_check_controller.dart';
import 'package:liveplayer/features/library/album_check_screen.dart';
import 'package:liveplayer/features/settings/settings.dart';
import 'package:liveplayer/providers.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_api.dart';

/// Where to save a picture of the screen (LP_SHOTS=dir), to look at it.
final _shots = Platform.environment['LP_SHOTS'];

Future<void> _loadFonts() async {
  for (final (family, files) in [
    ('Manrope', ['Manrope-Regular', 'Manrope-SemiBold', 'Manrope-Bold']),
    ('Syne', ['Syne-Bold']),
    ('Roboto', ['Manrope-Regular']),
  ]) {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(
        Future.value(ByteData.sublistView(File('assets/fonts/$f.ttf').readAsBytesSync())),
      );
    }
    await loader.load();
  }
}

void main() {
  testWidgets('shows each album to fix, with its problems and buttons', (tester) async {
    late Directory root;
    late AppDatabase db;
    final api = FakeLpApi();
    AlbumTrack t(int n, String title) => AlbumTrack(
      title: title,
      artist: 'Artista',
      trackNumber: n,
      durationSec: 200,
      videoId: 'video${n}_____'.substring(0, 11),
    );
    api.catalogAlbums['500'] = AlbumInfo(
      albumId: '500',
      name: 'Disco',
      artist: 'Artista',
      tracks: [t(1, 'Uno'), t(2, 'Due'), t(3, 'Tre')],
    );
    await tester.runAsync(() async {
      if (_shots != null) await _loadFonts();
      root = await Directory.systemTemp.createTemp('lp_check_screen');
      await Directory('${root.path}/songs').create();
      db = AppDatabase(NativeDatabase.memory());
      Future<void> add(String title, int? track, String id) async {
        await File('${root.path}/songs/$id.m4a').writeAsBytes([1]);
        await db
            .into(db.songs)
            .insert(
              SongsCompanion.insert(
                title: title,
                artist: 'Artista',
                album: const Value('Disco'),
                albumId: const Value('500'),
                trackNumber: Value(track),
                durationMs: const Value(200000),
                filePath: 'songs/$id.m4a',
                youtubeId: Value(id),
              ),
            );
      }

      await add('Uno', 1, 'aaaaaaaaaaa');
      await add('Uno', 1, 'bbbbbbbbbbb');
      await add('Tre', 2, 'ccccccccccc');
    });

    // The check runs first, for real (files, database): the screen shows it.
    final container = ProviderContainer(
      overrides: [
        appPathsProvider.overrideWithValue(AppPaths(root)),
        databaseProvider.overrideWithValue(db),
        apiProvider.overrideWithValue(api),
      ],
    );
    addTearDown(container.dispose);
    container.listen(albumCheckProvider, (_, _) {});
    await tester.runAsync(() => container.read(albumCheckProvider.notifier).start());

    final key = GlobalKey();
    tester.view.physicalSize = const Size(390 * 2, 700 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildTheme(),
          home: RepaintBoundary(key: key, child: const AlbumCheckScreen()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('1 album da sistemare'), findsOneWidget);
    expect(find.text('Sistema tutto'), findsOneWidget);
    expect(find.text('Manca la traccia 2: Due'), findsOneWidget);
    expect(find.text('Doppione: Uno'), findsOneWidget);
    expect(find.text('Tre è la traccia 3, non la 2'), findsOneWidget);
    expect(tester.takeException(), isNull);

    if (_shots != null) {
      await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await b.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$_shots/album_check.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await db.close();
      await root.delete(recursive: true);
    });
  });
}
