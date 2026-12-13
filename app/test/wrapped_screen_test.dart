import 'dart:io';

import 'package:flutter/rendering.dart';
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
    final font = FontLoader('Syne')
      ..addFont(
        Future.value(
          ByteData.sublistView(File('assets/fonts/Syne-ExtraBold.ttf').readAsBytesSync()),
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
    for (var page = 0; page < 8; page++) {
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
      count++;
      if (find.text('Salva immagine').evaluate().isNotEmpty) break; // the last one
    }
    await tester.pumpWidget(const SizedBox());
    return count;
  }

  testWidgets('every page fits on a phone, and on a short window', (tester) async {
    expect(await pages(tester, _stats(), const Size(390, 844)), 8);
    expect(await pages(tester, _stats(), const Size(900, 480)), 8);
    expect(await pages(tester, _stats(), const Size(320, 568)), 8);
  });

  testWidgets('a long word in an album name gets smaller, it is not broken', (tester) async {
    const name = 'Precipitevolissimevolmente dicembre';
    for (final size in const [Size(390, 844), Size(320, 568), Size(1280, 800)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appPathsProvider.overrideWithValue(AppPaths(root))],
          child: MaterialApp(
            home: WrappedScreen(stats: _stats(album: name), initialPage: 4),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 700));
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text(name), matching: find.byType(RichText)),
      );
      for (final word in RegExp(r'\S+').allMatches(name)) {
        final lines = {
          for (final b in text.getBoxesForSelection(
            TextSelection(baseOffset: word.start, extentOffset: word.end),
          ))
            b.top.round(),
        };
        expect(lines, hasLength(1), reason: '"${word[0]}" at $size');
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a year with little in it skips the empty pages', (tester) async {
    // Intro, minutes, artist, songs, time, summary: no album, no new songs.
    expect(await pages(tester, _stats(full: false), const Size(390, 844)), 6);
  });
}
