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
import 'package:liveplayer/features/library/album_missing.dart';
import 'package:liveplayer/features/library/album_screen.dart';
import 'package:liveplayer/features/library/library_logic.dart';
import 'package:liveplayer/features/player/audio_engine.dart';
import 'package:liveplayer/features/player/player_controller.dart';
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
  testWidgets('an album shows, in grey, the tracks that could not be recovered', (tester) async {
    late Directory root;
    late AppDatabase db;
    final api = FakeLpApi();
    AlbumTrack t(int n, String title, {bool onYouTube = true}) => AlbumTrack(
      title: title,
      artist: 'Artista',
      trackNumber: n,
      durationSec: 200,
      videoId: onYouTube ? 'video${n}_____'.substring(0, 11) : null,
    );
    api.catalogAlbums['500'] = AlbumInfo(
      albumId: '500',
      name: 'Disco',
      artist: 'Artista',
      tracks: [
        t(1, 'Uno'),
        t(2, 'Due', onYouTube: false),
        t(3, 'Tre'),
        t(4, 'Quattro'), // simply not downloaded: not shown
      ],
    );
    await tester.runAsync(() async {
      // The real fonts: the test one is much wider than any ("Album completo:
      // scarica gli altri brani" would not fit on a phone).
      await _loadFonts();
      root = await Directory.systemTemp.createTemp('lp_missing_screen');
      db = AppDatabase(NativeDatabase.memory());
      for (final (n, title) in [(1, 'Uno'), (3, 'Tre')]) {
        await db
            .into(db.songs)
            .insert(
              SongsCompanion.insert(
                title: title,
                artist: 'Artista',
                album: const Value('Disco'),
                albumId: const Value('500'),
                albumArtist: const Value('Artista'),
                trackNumber: Value(n),
                durationMs: const Value(200000),
                filePath: 'songs/$n.m4a',
              ),
            );
      }
    });

    final container = ProviderContainer(
      overrides: [
        appPathsProvider.overrideWithValue(AppPaths(root)),
        databaseProvider.overrideWithValue(db),
        apiProvider.overrideWithValue(api),
        audioPlayerProvider.overrideWithValue(FakeAudioEngine()),
      ],
    );
    addTearDown(container.dispose);
    late String albumKey;
    await tester.runAsync(() async {
      container.listen(songsProvider, (_, _) {});
      final songs = await container.read(songsProvider.future);
      albumKey = groupAlbums(songs).single.key;
      container.listen(albumTracklistProvider('500'), (_, _) {});
      container.listen(resolvedAlbumProvider('500'), (_, _) {});
      await container.read(albumTracklistProvider('500').future);
      await container.read(resolvedAlbumProvider('500').future);
    });

    final key = GlobalKey();
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildTheme(),
          home: RepaintBoundary(
            key: key,
            child: AlbumScreen(albumKey: albumKey),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Due'), findsOneWidget);
    expect(find.text('Non è stato possibile recuperarla'), findsOneWidget);
    expect(find.text('Quattro'), findsNothing);
    expect(find.textContaining('1 non recuperabile'), findsOneWidget);
    // In its place, between track 1 and track 3.
    final y = [
      for (final s in ['Uno', 'Due', 'Tre']) tester.getTopLeft(find.text(s)).dy,
    ];
    expect(y[0] < y[1] && y[1] < y[2], isTrue);
    expect(tester.takeException(), isNull);

    if (_shots != null) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -420));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await b.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$_shots/album_missing.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(() async {
      await db.close();
      await root.delete(recursive: true);
    });
  });
}
