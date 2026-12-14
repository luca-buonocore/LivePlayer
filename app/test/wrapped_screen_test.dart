import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/features/wrapped/wrapped_screen.dart';
import 'package:liveplayer/features/wrapped/wrapped_stats.dart';
import 'package:liveplayer/providers.dart';
import 'package:material_ui/material_ui.dart';

Song _song(int id, String title, String artist) => Song(
  id: id,
  title: title,
  artist: artist,
  filePath: 'songs/$id.m4a',
  creditsResolved: false,
  addedAt: DateTime(2026, 3),
);

WrappedStats _stats({bool full = true, String album = 'Un album dal titolo lunghissimo'}) {
  final songs = [
    for (var i = 0; i < 5; i++) _song(i, 'Brano con un titolo lungo $i', 'Artista $i'),
  ];
  WrappedSong ws(int i) => WrappedSong(
    title: songs[i].title,
    artist: songs[i].artist,
    song: songs[i],
    plays: 100 - i,
    ms: 3600000,
  );
  return WrappedStats(
    year: 2026,
    totalMs: 987654 * 60000,
    plays: 123456,
    topSongs: [for (var i = 0; i < (full ? 5 : 1); i++) ws(i)],
    topArtists: [
      for (var i = 0; i < (full ? 5 : 1); i++)
        WrappedArtist(name: 'Un artista dal nome lungo $i', ms: 3600000, plays: 10, song: songs[i]),
    ],
    topAlbums: full ? [WrappedAlbum(name: album, artist: 'X', ms: 1, plays: 1)] : const [],
    busiestMonth: 9,
    busiestMonthMs: 3600000,
    monthMs: full ? [for (var m = 0; m < 12; m++) m * 600000] : const [],
    hourMs: full ? [for (var h = 0; h < 24; h++) h * 60000] : const [],
    artistNames: full ? [for (var i = 0; i < 150; i++) 'Artista $i'] : const [],
    recordDay: DateTime(2026, 9, 14),
    recordDayMs: 3600000,
    songCount: 1234,
    artistCount: 210,
    discovered: full ? 87 : 0,
    newSongs: full ? [ws(1), ws(2)] : const [],
    partial: true,
  );
}

void main() {
  // The real letters: the words are as wide as in the app.
  setUpAll(() async {
    final font = FontLoader('Anton')
      ..addFont(
        Future.value(
          ByteData.sublistView(File('assets/fonts/Anton-Regular.ttf').readAsBytesSync()),
        ),
      );
    await font.load();
  });

  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('lp_wrapped'));
  tearDown(() => root.delete(recursive: true));

  Future<int> pages(WidgetTester tester, WrappedStats stats, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var count = 0;
    for (var page = 0; page < 9; page++) {
      // A new app each time: the page view would come back where it was.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appPathsProvider.overrideWithValue(AppPaths(root))],
          child: MaterialApp(
            home: WrappedScreen(stats: stats, initialPage: page),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 700));
      // An overflow or a painting error fails the test here.
      expect(tester.takeException(), isNull, reason: 'page $page at $size');
      // Drawn on the whole screen, not only as high as the buttons.
      final drawn = find.descendant(
        of: find.byType(RepaintBoundary),
        matching: find.byWidgetPredicate((w) => w is CustomPaint && w.size == size),
      );
      expect(drawn, findsOneWidget);
      count++;
      if (find.text('Salva immagine').evaluate().isNotEmpty) break; // the last one
    }
    await tester.pumpWidget(const SizedBox());
    return count;
  }

  testWidgets('every page fits on a phone, and on a short window', (tester) async {
    expect(await pages(tester, _stats(), const Size(390, 844)), 9);
    expect(await pages(tester, _stats(), const Size(900, 480)), 9);
    expect(await pages(tester, _stats(), const Size(320, 568)), 9);
  });

  testWidgets('the pages turn by tap, key and swipe, and say what they show', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appPathsProvider.overrideWithValue(AppPaths(root))],
        child: MaterialApp(home: WrappedScreen(stats: _stats())),
      ),
    );
    Future<void> settle() async {
      // All the way through the passage, frame by frame.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
      }
    }

    Finder page(String label) => find.bySemanticsLabel(RegExp(label));
    await settle();
    expect(page('Il tuo 2026'), findsOneWidget);
    await tester.tapAt(const Offset(300, 400));
    await settle();
    expect(page('987.654 minuti'), findsOneWidget);
    Future<void> tap() async {
      await tester.tapAt(const Offset(300, 400));
      await settle();
    }

    // The top artists: each tap discovers one, from the last to the first.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle();
    expect(page('I tuoi artisti'), findsOneWidget);
    expect(page('Un artista dal nome lungo'), findsNothing);
    await tap();
    expect(page('5, Un artista dal nome lungo 4'), findsOneWidget);
    expect(page('1, Un artista dal nome lungo 0'), findsNothing);
    for (var i = 0; i < 4; i++) {
      await tap();
    }
    expect(page('1, Un artista dal nome lungo 0'), findsOneWidget);
    await tap();
    expect(page('Il tuo artista: Un artista dal nome lungo 0'), findsOneWidget);

    // The top songs, the same way; a swipe discovers too.
    await tester.flingFrom(const Offset(300, 400), const Offset(-200, 0), 1000);
    await settle();
    expect(page('Brano con un titolo lungo'), findsNothing);
    await tester.flingFrom(const Offset(300, 400), const Offset(-200, 0), 1000);
    await settle();
    expect(page('5, Brano con un titolo lungo 4'), findsOneWidget);

    // Back: the page before, all discovered.
    await tester.tapAt(const Offset(40, 400));
    await settle();
    await tester.tapAt(const Offset(40, 400));
    await settle();
    expect(page('1, Un artista dal nome lungo 0'), findsOneWidget);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a year with little in it skips the empty pages', (tester) async {
    // Everything but the album.
    expect(await pages(tester, _stats(full: false), const Size(390, 844)), 7);
  });
}
