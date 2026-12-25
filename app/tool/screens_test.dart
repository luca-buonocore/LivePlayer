// Renders the main screens to PNG (build/screens/) with the real fonts, to
// review the look without a phone.  Run:  flutter test tool/screens_test.dart
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/features/player/audio_engine.dart';
import 'package:liveplayer/features/player/disc_scrubber.dart';
import 'package:liveplayer/app.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/core/app_version.dart';
import 'package:liveplayer/core/theme.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/repositories/playlists_repository.dart';
import 'package:liveplayer/features/home/recent_plays.dart';
import 'package:liveplayer/features/library/album_crate.dart';
import 'package:liveplayer/features/library/album_screen.dart';
import 'package:liveplayer/features/library/library_logic.dart';
import 'package:liveplayer/features/library/library_view.dart';
import 'package:liveplayer/features/player/player_controller.dart';
import 'package:liveplayer/features/playlists/playlist_detail_screen.dart';
import 'package:liveplayer/features/player/lyrics.dart';
import 'package:liveplayer/features/player/player_screen.dart';
import 'package:liveplayer/features/queue/queue_state.dart';
import 'package:liveplayer/features/search/search_screen.dart';
import 'package:liveplayer/features/settings/settings_screen.dart';
import 'package:liveplayer/features/wrapped/wrapped_screen.dart';
import 'package:liveplayer/features/wrapped/wrapped_stats.dart';
import 'package:liveplayer/providers.dart';
import 'package:liveplayer/widgets/lp_icons.dart';
import 'package:liveplayer/widgets/sleeve.dart';
import 'package:liveplayer/widgets/turnable_sleeve.dart';
import 'package:liveplayer/widgets/turntable.dart';
import 'package:material_ui/material_ui.dart';

const _flutterFonts = r'C:\Users\Luca\dev\flutter\bin\cache\artifacts\material_fonts';

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      final bytes = File(f).readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  await load('Manrope', [
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) 'assets/fonts/Manrope-$w.ttf',
  ]);
  await load('Syne', [
    for (final w in ['SemiBold', 'Bold', 'ExtraBold']) 'assets/fonts/Syne-$w.ttf',
  ]);
  await load('SpaceMono', [
    'assets/fonts/SpaceMono-Regular.ttf',
    'assets/fonts/SpaceMono-Bold.ttf',
  ]);
  await load('Anton', ['assets/fonts/Anton-Regular.ttf']);
  await load('MaterialIcons', ['$_flutterFonts/materialicons-regular.otf']);
}

/// A fake cover: two diagonal color bands.
Future<void> _cover(File file, Color a, Color b) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const r = Rect.fromLTWH(0, 0, 300, 300);
  canvas.drawRect(r, Paint()..shader = LinearGradient(colors: [a, b]).createShader(r));
  canvas.drawCircle(const Offset(150, 150), 60, Paint()..color = const Color(0xFF111111));
  final image = await recorder.endRecording().toImage(300, 300);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  await file.writeAsBytes(png!.buffer.asUint8List());
}

class _SinglesView extends LibraryViewController {
  @override
  LibraryView build() => const LibraryView(tab: LibraryTab.singles);
}

class _FixedController extends PlayerController {
  _FixedController(this.initial);
  final QueueState<Song> initial;
  @override
  QueueState<Song> build() => initial;
}

class _SeekingController extends _FixedController {
  _SeekingController(super.initial);
  final seeks = <Duration>[];
  @override
  Future<void> seek(Duration position) async => seeks.add(position);
}

void main() {
  late Directory root;
  late List<Song> songs;

  setUpAll(() async {
    await _loadFonts();
    root = Directory.systemTemp.createTempSync('lp_screens');
    Directory('${root.path}/covers').createSync();
    final colors = [
      (const Color(0xFFB71C1C), const Color(0xFFFF8A65)),
      (const Color(0xFF1A237E), const Color(0xFF4FC3F7)),
      (const Color(0xFF1B5E20), const Color(0xFFDCE775)),
    ];
    final albums = ['LOCURA', 'SIRIO', 'Re Mida'];
    songs = [];
    for (var a = 0; a < albums.length; a++) {
      final cover = File('${root.path}/covers/c$a.png');
      await _cover(cover, colors[a].$1, colors[a].$2);
      for (var t = 0; t < 4; t++) {
        songs.add(
          Song(
            id: a * 10 + t,
            title: ['CENERE', 'MOLOTOV', '100 MESSAGGI', 'ZONDA'][t],
            artist: 'Lazza',
            album: albums[a],
            albumId: '$a',
            trackNumber: t + 1,
            year: 2022 + a,
            durationMs: 180000 + t * 9000,
            filePath: 'songs/x$a$t.m4a',
            coverPath: 'covers/c$a.png',
            creditsResolved: false,
            addedAt: DateTime(2026, 1, a + 1),
          ),
        );
      }
    }
  });

  Future<void> shot(
    WidgetTester tester,
    String name,
    Widget app, {
    Size size = const Size(390, 844),
    EdgeInsets safeArea = EdgeInsets.zero,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    tester.view.padding = FakeViewPadding(top: safeArea.top * 2, bottom: safeArea.bottom * 2);
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: key, child: app));
    // Let file images and cover colors load (real IO).
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pump(const Duration(milliseconds: 400));
    }
    await tester.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      final out = File('build/screens/$name.png')..createSync(recursive: true);
      out.writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  /// The songs of the made-up playlists: 512 in the first, 9 in the others.
  List<PlaylistEntry> playlistEntries(int id) => [
    for (var i = 0; i < (id == 1 ? 512 : 9); i++)
      PlaylistEntry(
        entryId: id * 1000 + i,
        position: i,
        song: songs[(i * 5) % songs.length].copyWith(
          id: id * 1000 + i,
          title: '${songs[(i * 5) % songs.length].title} ${i + 1}',
        ),
      ),
  ];

  List<Override> overrides(
    QueueState<Song> queue, {
    bool playing = false,
    PlayerController Function()? controller,
  }) => [
    appPathsProvider.overrideWithValue(AppPaths(root)),
    audioPlayerProvider.overrideWithValue(FakeAudioEngine()),
    songsProvider.overrideWith((ref) => Stream.value(songs)),
    playlistsProvider.overrideWith(
      (ref) => Stream.value([
        PlaylistSummary(
          Playlist(
            id: 1,
            name: 'Tutto quanto',
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ),
          512,
        ),
        PlaylistSummary(
          Playlist(
            id: 2,
            name: 'Notte in macchina',
            coverPath: 'covers/c1.png',
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ),
          12,
        ),
        for (final (i, name) in ['Pioggia', 'Studio', 'Cena con amici', 'Treno per Parigi'].indexed)
          PlaylistSummary(
            Playlist(id: 3 + i, name: name, createdAt: DateTime(2026), updatedAt: DateTime(2026)),
            9,
          ),
      ]),
    ),
    for (var id = 1; id <= 6; id++) ...[
      playlistEntriesProvider(id).overrideWith((ref) => Stream.value(playlistEntries(id))),
      playlistCoversProvider(id).overrideWith(
        (ref) => Stream.value([
          if (id.isOdd)
            for (final c in [0, 1, 2, 1]) 'covers/c$c.png'
          else
            'covers/c${id % 3}.png',
        ]),
      ),
    ],
    playerControllerProvider.overrideWith(controller ?? () => _FixedController(queue)),
    playerStateProvider.overrideWith((ref) => Stream.value(LpPlayerState(playing))),
    positionProvider.overrideWith((ref) => Stream.value(const Duration(seconds: 71))),
    durationProvider.overrideWith((ref) => Stream.value(const Duration(seconds: 198))),
  ];

  testWidgets('player', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(0, 4));
    await shot(
      tester,
      'player',
      ProviderScope(
        overrides: overrides(queue),
        child: const _Themed(child: PlayerScreen()),
      ),
    );
  });

  testWidgets('library', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(4, 8));
    await shot(
      tester,
      'library',
      ProviderScope(overrides: overrides(queue), child: const LivePlayerApp()),
    );
  });

  testWidgets('library_singles', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(4, 8));
    final withSingles = [
      ...songs,
      for (final (i, title, artist) in [
        (100, 'CHIEF KEEF (feat. Sfera Ebbasta)', 'Rvssian'),
        (101, 'Digos', 'SHIVA'),
        (102, 'Della Gang', 'SHIVA'),
      ])
        Song(
          id: i,
          title: title,
          artist: artist,
          album: i == 100 ? title : null,
          albumId: i == 100 ? 'single' : null,
          durationMs: 170000,
          filePath: 'songs/s$i.m4a',
          coverPath: 'covers/c${i % 3}.png',
          creditsResolved: false,
          addedAt: DateTime(2026, 2, i - 99),
        ),
    ];
    final saved = songs;
    songs = withSingles;
    addTearDown(() => songs = saved);
    await shot(
      tester,
      'library_singles',
      ProviderScope(
        overrides: [...overrides(queue), libraryViewProvider.overrideWith(_SinglesView.new)],
        child: const LivePlayerApp(),
      ),
    );
  });

  // Real phone sizes, with the notch and the home bar.
  for (final (name, size, safe) in [
    ('iphone16', const Size(393, 852), const EdgeInsets.only(top: 59, bottom: 34)),
    ('iphone_se', const Size(375, 667), const EdgeInsets.only(top: 20)),
    ('iphone16_pro_max', const Size(440, 956), const EdgeInsets.only(top: 62, bottom: 34)),
    ('desktop', const Size(1100, 760), EdgeInsets.zero),
  ]) {
    testWidgets('library_$name', (tester) async {
      final queue = const QueueState<Song>().replace(songs.sublist(4, 8));
      await shot(
        tester,
        'library_$name',
        ProviderScope(overrides: overrides(queue), child: const LivePlayerApp()),
        size: size,
        safeArea: safe,
      );
    });

    testWidgets('player_$name', (tester) async {
      final queue = const QueueState<Song>().replace(songs.sublist(0, 4));
      await shot(
        tester,
        'player_$name',
        ProviderScope(
          overrides: overrides(queue, playing: true),
          child: const _Themed(child: PlayerScreen()),
        ),
        size: size,
        safeArea: safe,
      );
    });
  }

  // Opening an album from the library, frame by frame: the cover flies and
  // shrinks, then the record slides out.
  testWidgets('album_open', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(4, 8));
    await shot(
      tester,
      'album_open_0',
      ProviderScope(overrides: overrides(queue), child: const LivePlayerApp()),
      size: const Size(393, 852),
      safeArea: const EdgeInsets.only(top: 59, bottom: 34),
    );
    await tester.tap(find.byType(AlbumCrate));
    var elapsed = 0;
    for (final ms in [150, 350, 550, 750, 950, 1150, 1400]) {
      await tester.pump(Duration(milliseconds: ms - elapsed));
      elapsed = ms;
      await tester.runAsync(() async {
        final boundary =
            tester.renderObject(find.byType(RepaintBoundary).first) as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('build/screens/album_open_$ms.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    // Then the cover zoomed in and out, frame by frame: only the cover may
    // fly, never the record.
    Future<void> frame(String name) => tester.runAsync(() async {
      final boundary =
          tester.renderObject(find.byType(RepaintBoundary).first) as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/screens/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(AlbumCoverHero));
    for (final ms in [60, 140, 220]) {
      await tester.pump(const Duration(milliseconds: 70));
      await frame('album_zoom_in_$ms');
    }
    await tester.pump(const Duration(milliseconds: 400));
    await frame('album_zoom_open');
    await tester.tapAt(const Offset(200, 760));
    for (final ms in [50, 110, 170]) {
      await tester.pump(const Duration(milliseconds: 55));
      await frame('album_zoom_out_$ms');
    }
    await tester.pump(const Duration(milliseconds: 600));
    await frame('album_zoom_closed');
  });

  testWidgets('player_desktop_lyrics', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(0, 4));
    await shot(
      tester,
      'player_desktop_lyrics',
      ProviderScope(
        overrides: [
          ...overrides(queue, playing: true),
          lyricsProvider.overrideWith(
            (ref, q) async => Lyrics(
              synced: [
                for (var i = 0; i < 24; i++)
                  LyricLine(
                    Duration(seconds: i * 6),
                    [
                      'Heaven is a lie, just give me some truth',
                      'Cenere sulle mani, cenere nei bicchieri',
                      'Quello che volevo non era quello che serviva',
                      'E ricomincio da qui',
                    ][i % 4],
                  ),
              ],
            ),
          ),
        ],
        child: const _Themed(child: PlayerScreen()),
      ),
      size: const Size(1100, 760),
    );
  });

  // Tapping the player's record: it flies into its album's sleeve.
  for (final (name, size, safe) in [
    ('phone', const Size(393, 852), const EdgeInsets.only(top: 59, bottom: 34)),
    ('desktop', const Size(1100, 760), EdgeInsets.zero),
  ]) {
    testWidgets('disc_to_album_$name', (tester) async {
      final queue = const QueueState<Song>().replace(songs.sublist(4, 8));
      await shot(
        tester,
        'disc_to_album_${name}_start',
        ProviderScope(overrides: overrides(queue, playing: true), child: const LivePlayerApp()),
        size: size,
        safeArea: safe,
      );
      openPlayerScreen(tester.element(find.byType(HomeShell)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byType(RecordStage));
      var elapsed = 0;
      for (final ms in [16, 250, 500, 650, 800, 1200]) {
        await tester.pump(Duration(milliseconds: ms - elapsed));
        elapsed = ms;
        await tester.runAsync(() async {
          final boundary =
              tester.renderObject(find.byType(RepaintBoundary).first) as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File('build/screens/disc_to_album_${name}_$ms.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
      expect(find.byType(AlbumScreen), findsOneWidget);
      expect(find.byType(PlayerScreen), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      // One tap on back leaves the album.
      await tester.tap(find.byType(BackButton));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(AlbumScreen), findsNothing);
    });
  }

  // On the album's page, then the player over it, then its record: one back
  // leaves the album (no second copy of the page under it).
  testWidgets('disc_to_same_album', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(4, 8));
    await shot(
      tester,
      'disc_to_same_album_start',
      ProviderScope(overrides: overrides(queue, playing: true), child: const LivePlayerApp()),
      size: const Size(1100, 760),
    );
    currentTabNavigator!()!.push(
      MaterialPageRoute<void>(builder: (_) => AlbumScreen(albumKey: albumKey(songs[4])!)),
    );
    await tester.pump(const Duration(seconds: 1));
    openPlayerScreen(tester.element(find.byType(HomeShell)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byType(RecordStage));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(AlbumScreen), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(AlbumScreen, skipOffstage: false), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });

  // The zoomed cover is a sleeve: dragged around, it shows its back.
  for (final (name, size, safe) in [
    ('phone', const Size(393, 852), const EdgeInsets.only(top: 59, bottom: 34)),
    ('desktop', const Size(1100, 760), EdgeInsets.zero),
  ]) {
    testWidgets('sleeve_turn_$name', (tester) async {
      final queue = const QueueState<Song>().replace(songs.sublist(4, 8));
      await shot(
        tester,
        'sleeve_turn_${name}_library',
        ProviderScope(overrides: overrides(queue), child: const LivePlayerApp()),
        size: size,
        safeArea: safe,
      );
      await tester.tap(find.byType(AlbumCrate).first);
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(find.byType(AlbumCoverHero));
      Future<void> frame(String label) => tester.runAsync(() async {
        final boundary =
            tester.renderObject(find.byType(RepaintBoundary).first) as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('build/screens/sleeve_turn_${name}_$label.png')
            .writeAsBytesSync(png!.buffer.asUint8List());
      });
      // It turns around once while it flies in.
      var elapsed = 0;
      for (final ms in [192, 384, 576, 768, 1024, 1536]) {
        // Frame by frame, like on screen.
        while (elapsed < ms) {
          await tester.pump(const Duration(milliseconds: 16));
          elapsed += 16;
        }
        await frame('intro_$ms');
      }
      await frame('0');
      final sleeve = find.byType(TurnableSleeve);
      final side = tester.getSize(sleeve).width;
      final gesture = await tester.startGesture(tester.getCenter(sleeve));
      await gesture.moveBy(const Offset(30, 0)); // past the slop
      var moved = 30.0;
      for (final degrees in [40, 80, 100, 140]) {
        final dx = side * degrees / 180 - moved;
        await gesture.moveBy(Offset(dx, -dx * 0.08));
        moved += dx;
        await tester.pump(const Duration(milliseconds: 16));
        await frame('$degrees');
      }
      await gesture.up();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await frame('back');
      await tester.tap(sleeve); // flips to the front again
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await frame('front_again');
      await tester.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('player_open_tall', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(4, 8));
    await shot(
      tester,
      'player_open_tall_start',
      ProviderScope(overrides: overrides(queue, playing: true), child: const LivePlayerApp()),
      size: const Size(800, 1350),
    );
    openPlayerScreen(tester.element(find.byType(HomeShell)));
    for (final ms in [0, 16, 32, 80, 160, 240, 330, 500]) {
      await tester.pump(Duration(milliseconds: ms == 0 ? 0 : 16));
      if (ms > 16) await tester.pump(Duration(milliseconds: ms - 32));
      await tester.runAsync(() async {
        final boundary =
            tester.renderObject(find.byType(RepaintBoundary).first) as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 0.5);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('build/screens/player_open_tall_$ms.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
    await tester.pump(const Duration(seconds: 3));
  });

  // Turned by hand, the record lifts and moves the song (one turn: 20 s).
  testWidgets('player_turn', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(0, 4));
    final controller = _SeekingController(queue);
    await shot(
      tester,
      'player_turn_before',
      ProviderScope(
        overrides: overrides(queue, playing: true, controller: () => controller),
        child: const _Themed(child: PlayerScreen()),
      ),
    );
    final disc = find.byType(DiscScrubber);
    final box = tester.getRect(disc);
    final centre = box.center;
    final radius = box.width * 0.4;
    Offset at(double degrees) => centre + Offset.fromDirection(degrees * math.pi / 180, radius);
    final gesture = await tester.startGesture(at(0));
    await tester.pump(const Duration(milliseconds: 300));
    for (var d = 5; d <= 90; d += 5) {
      await gesture.moveTo(at(d.toDouble()));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() async {
      final boundary =
          tester.renderObject(find.byType(RepaintBoundary).first) as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/screens/player_turn_during.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
    expect(controller.seeks, isEmpty); // nothing moves until it is let go
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));
    // A quarter turn forward from 1:11: 5 s later.
    expect(controller.seeks.single.inMilliseconds, closeTo(76000, 1200));

    // Only touched: the song goes on, nothing moves.
    final touch = await tester.startGesture(at(0));
    await tester.pump(const Duration(milliseconds: 400));
    await touch.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.seeks, hasLength(1));
  });

  testWidgets('player_playing', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(0, 4)).withShuffle(true);
    await shot(
      tester,
      'player_playing',
      ProviderScope(
        overrides: overrides(queue, playing: true),
        child: const _Themed(child: PlayerScreen()),
      ),
    );
  });

  testWidgets('album', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(0, 4));
    await shot(
      tester,
      'album',
      ProviderScope(
        overrides: overrides(queue),
        child: const _Themed(child: AlbumScreen(albumKey: 'id:0')),
      ),
    );
  });

  testWidgets('home', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(0, 4));
    await shot(
      tester,
      'home',
      ProviderScope(
        overrides: [
          ...overrides(queue, playing: true),
          recentPlaysProvider.overrideWith(_FixedRecent.new),
          wrappedProvider.overrideWith((ref, year) async => sampleWrapped(songs)),
        ],
        child: const _Themed(child: SearchScreen()),
      ),
    );
  });

  testWidgets('settings', (tester) async {
    await shot(
      tester,
      'settings',
      ProviderScope(
        overrides: [
          ...overrides(const QueueState<Song>()),
          appVersionProvider.overrideWith((ref) async => '1.2.0 (build 53)'),
        ],
        child: const _Themed(child: SettingsScreen()),
      ),
      size: const Size(390, 1500),
    );
  });

  // The year in music, page by page.
  for (var page = 0; page < 9; page++) {
    testWidgets('wrapped_$page', (tester) async {
      final queue = const QueueState<Song>().replace(songs.sublist(0, 4));
      await shot(
        tester,
        'wrapped_$page',
        ProviderScope(
          overrides: overrides(queue),
          child: _Themed(
            child: WrappedScreen(stats: sampleWrapped(songs), initialPage: page),
          ),
        ),
      );
    });
  }

  testWidgets('playlist_detail', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(0, 4));
    final playlist = Playlist(
      id: 1,
      name: 'Palestra',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    await shot(
      tester,
      'playlist_detail',
      ProviderScope(
        overrides: [
          ...overrides(queue, playing: true),
          playlistProvider(1).overrideWith((ref) => Stream.value(playlist)),
        ],
        child: const _Themed(child: PlaylistDetailScreen(playlistId: 1)),
      ),
      size: const Size(393, 852),
      safeArea: const EdgeInsets.only(top: 59, bottom: 34),
    );
  });

  testWidgets('icons', (tester) async {
    Widget row(Color bg) => Container(
      color: bg,
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 14,
        runSpacing: 14,
        children: [for (final g in LpGlyph.values) LpIcon(g, size: 40)],
      ),
    );
    await shot(
      tester,
      'icons',
      _Themed(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [row(LpColors.background), row(const Color(0xFF7A2A20))],
        ),
      ),
      size: const Size(390, 440),
    );
  });

  // The PC window: every screen at 1280x800 (and the whole app, its tabs).
  const pc = Size(1280, 800);
  Future<void> capture(WidgetTester tester, String name) => tester.runAsync(() async {
    final boundary =
        tester.renderObject(find.byType(RepaintBoundary).first) as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('build/screens/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  testWidgets('pc_app', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(4, 8));
    await shot(
      tester,
      'pc_library',
      ProviderScope(
        overrides: [
          ...overrides(queue, playing: true),
          recentPlaysProvider.overrideWith(_FixedRecent.new),
        ],
        child: const LivePlayerApp(),
      ),
      size: pc,
    );
    for (final (tab, name) in [('Home', 'pc_home'), ('Playlist', 'pc_playlists')]) {
      await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text(tab)));
      await settle(tester);
      await capture(tester, name);
    }
  });

  testWidgets('equalizer', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(0, 4));
    await shot(
      tester,
      'player_eq_button',
      ProviderScope(
        overrides: overrides(queue),
        child: const _Themed(child: PlayerScreen()),
      ),
    );
    // The tone knobs, with a sound already chosen.
    await tester.tap(find.byTooltip('Suono'));
    await settle(tester);
    await tester.tap(find.text('Vinile caldo'));
    await settle(tester);
    await capture(tester, 'equalizer');
  });

  testWidgets('library_sort', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(4, 8));
    await shot(
      tester,
      'library_tabs',
      ProviderScope(overrides: overrides(queue), child: const LivePlayerApp()),
    );
    await tester.tap(find.text('Recenti'));
    await settle(tester);
    await capture(tester, 'library_sort');
  });

  testWidgets('pc_library_sort', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(4, 8));
    await shot(
      tester,
      'pc_library',
      ProviderScope(overrides: overrides(queue), child: const LivePlayerApp()),
      size: const Size(1280, 800),
    );
    await tester.tap(find.text('Recenti'));
    await settle(tester);
    await capture(tester, 'pc_library_sort');
  });

  testWidgets('pc_album', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(0, 4));
    await shot(
      tester,
      'pc_album',
      ProviderScope(
        overrides: overrides(queue),
        child: const _Themed(child: AlbumScreen(albumKey: 'id:0')),
      ),
      size: pc,
    );
    // The song menu opens where the click was, not as a sheet.
    await tester.tap(find.byIcon(Icons.more_vert_outlined).at(1));
    await settle(tester);
    await capture(tester, 'pc_song_menu');
    await tester.tapAt(const Offset(5, 5));
    await settle(tester);
    // The album's own menu, from the corner of the page.
    await tester.tap(find.byIcon(Icons.more_horiz));
    await settle(tester);
    await capture(tester, 'pc_album_menu');
  });

  testWidgets('pc_player', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(0, 4));
    await shot(
      tester,
      'pc_player',
      ProviderScope(
        overrides: overrides(queue, playing: true),
        child: const _Themed(child: PlayerScreen()),
      ),
      size: pc,
    );
    await tester.tap(find.byTooltip('Suono'));
    await settle(tester);
    await capture(tester, 'pc_equalizer');
  });

  testWidgets('pc_playlist_detail', (tester) async {
    final queue = const QueueState<Song>().replace(songs.sublist(0, 4));
    final playlist = Playlist(
      id: 1,
      name: 'Palestra',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    await shot(
      tester,
      'pc_playlist_detail',
      ProviderScope(
        overrides: [
          ...overrides(queue, playing: true),
          playlistProvider(1).overrideWith((ref) => Stream.value(playlist)),
        ],
        child: const _Themed(child: PlaylistDetailScreen(playlistId: 1)),
      ),
      size: pc,
    );
  });

  // The playlists in the colours of their covers: on top, the bar held,
  // down the songs, the next playlist.
  for (final (name, size, safe) in [
    ('iphone16', const Size(393, 852), const EdgeInsets.only(top: 59, bottom: 34)),
    ('iphone_se', const Size(375, 667), const EdgeInsets.only(top: 20)),
    ('desktop', const Size(1280, 800), EdgeInsets.zero),
    ('desktop_full', const Size(1920, 1040), EdgeInsets.zero),
  ]) {
    testWidgets('playlists_$name', (tester) async {
      final all = [for (final e in playlistEntries(1)) e.song];
      final queue = const QueueState<Song>().replace(all, startIndex: 147);
      await shot(
        tester,
        'playlists_$name',
        ProviderScope(overrides: overrides(queue, playing: true), child: const LivePlayerApp()),
        size: size,
        safeArea: safe,
      );
      await tester.tap(find.text('Playlist').last);
      // The colours of the covers are read from the files (real IO).
      for (var i = 0; i < 7; i++) {
        await settle(tester);
      }
      await capture(tester, 'playlists_$name');

      final bar = tester.getRect(find.bySemanticsLabel('Scorri i brani'));
      final hold = await tester.startGesture(Offset(bar.center.dx, bar.top + 28));
      for (var i = 1; i <= 8; i++) {
        await hold.moveTo(Offset(bar.center.dx, bar.top + 28 + (bar.height - 56) * 0.6 * i / 8));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await settle(tester);
      await capture(tester, 'playlists_${name}_drag');
      await hold.up();
      await settle(tester);
      await capture(tester, 'playlists_${name}_open');

      if (size.width < 820) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, 20000));
        await settle(tester);
        await tester.drag(find.byType(PageView), const Offset(-220, 0));
      } else {
        await tester.tap(find.byTooltip('Playlist successiva'));
      }
      await settle(tester);
      await capture(tester, 'playlists_${name}_short');
    });
  }
}

class _Themed extends StatelessWidget {
  const _Themed({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      MaterialApp(theme: buildTheme(), debugShowCheckedModeBanner: false, home: child);
}

class _FixedRecent extends RecentPlays {
  @override
  List<RecentPlay> build() => const [
    RecentPlay.album('id:0'),
    RecentPlay.playlist(2),
    RecentPlay.album('id:1'),
  ];
}

/// For the screenshots: a recap with made-up numbers.
WrappedStats sampleWrapped(List<Song> songs) => WrappedStats(
  year: 2026,
  totalMs: 1234 * 60000,
  plays: 412,
  topSongs: [
    for (final (i, s) in songs.take(5).indexed)
      WrappedSong(title: s.title, artist: s.artist, song: s, plays: 40 - i * 6, ms: 0),
  ],
  topArtists: [
    WrappedArtist(name: songs.first.artist, ms: 540 * 60000, plays: 180, song: songs.first),
    const WrappedArtist(name: 'Drake', ms: 210 * 60000, plays: 70),
  ],
  topAlbums: [
    WrappedAlbum(
      name: songs.first.album ?? 'Album',
      artist: songs.first.artist,
      ms: 300 * 60000,
      plays: 90,
      song: songs.first,
    ),
  ],
  busiestMonth: 11,
  busiestMonthMs: 31 * 3600000,
  recordDay: DateTime(2026, 11, 14),
  recordDayMs: 4 * 3600000 + 12 * 60000,
  songCount: 168,
  artistCount: 41,
  discovered: 57,
  partial: true,
);
