import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/core/theme.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/repositories/playlists_repository.dart';
import 'package:liveplayer/features/player/audio_engine.dart';
import 'package:liveplayer/features/player/player_controller.dart';
import 'package:liveplayer/features/playlists/liked_songs.dart';
import 'package:liveplayer/features/playlists/playlist_detail_screen.dart';
import 'package:liveplayer/features/playlists/playlist_songs.dart';
import 'package:liveplayer/features/playlists/playlists_screen.dart';
import 'package:liveplayer/features/queue/queue_state.dart';
import 'package:liveplayer/providers.dart';
import 'package:liveplayer/widgets/record_deck.dart';
import 'package:material_ui/material_ui.dart';

Song _song(int id, {String? title, String? cover, String? album, DateTime? liked}) => Song(
  id: id,
  title: title ?? 'Brano $id',
  artist: id.isEven ? 'Pari' : 'Dispari',
  album: album,
  durationMs: 180000,
  filePath: 'songs/$id.m4a',
  coverPath: cover,
  creditsResolved: false,
  addedAt: DateTime(2026),
  likedAt: liked,
);

class _Player extends PlayerController {
  _Player(this.initial);
  final QueueState<Song> initial;
  final played = <({List<Song> songs, int start, bool shuffle, int? playlist})>[];
  int toggles = 0;

  @override
  QueueState<Song> build() => initial;

  @override
  Future<void> playSongs(
    List<Song> songs, {
    int startIndex = 0,
    bool shuffle = false,
    int? playlistId,
  }) async => played.add((songs: songs, start: startIndex, shuffle: shuffle, playlist: playlistId));

  @override
  Future<void> togglePlay() async => toggles++;
}

Playlist _playlist(int id, String name) =>
    Playlist(id: id, name: name, createdAt: DateTime(2026), updatedAt: DateTime(2026));

void main() {
  final long = [for (var i = 1; i <= 512; i++) _song(i)];
  final short = [for (var i = 1001; i <= 1009; i++) _song(i)];

  Future<_Player> pump(
    WidgetTester tester, {
    Size size = const Size(390, 560),
    QueueState<Song> queue = const QueueState<Song>(),
    bool playing = false,
    List<Song> library = const [],
    Widget screen = const PlaylistsScreen(),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final player = _Player(queue);
    Stream<List<PlaylistEntry>> entries(List<Song> songs) => Stream.value([
      for (final (i, s) in songs.indexed) PlaylistEntry(entryId: s.id, position: i, song: s),
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPathsProvider.overrideWithValue(AppPaths(Directory.systemTemp)),
          audioPlayerProvider.overrideWithValue(FakeAudioEngine()),
          songsProvider.overrideWith((ref) => Stream.value(library)),
          playlistsProvider.overrideWith(
            (ref) => Stream.value([
              PlaylistSummary(_playlist(1, 'Tutto quanto'), 512),
              PlaylistSummary(_playlist(2, 'Pioggia'), 9),
              PlaylistSummary(_playlist(3, 'Da riempire'), 0),
            ]),
          ),
          playlistProvider(1).overrideWith((ref) => Stream.value(_playlist(1, 'Tutto quanto'))),
          for (final (id, songs) in [(1, long), (2, short), (3, const <Song>[])]) ...[
            playlistEntriesProvider(id).overrideWith((ref) => entries(songs)),
            playlistCoversProvider(id).overrideWith((ref) => Stream.value(const [])),
          ],
          playerControllerProvider.overrideWith(() => player),
          playerStateProvider.overrideWith((ref) => Stream.value(LpPlayerState(playing))),
        ],
        child: MaterialApp(theme: buildTheme(), home: screen),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    return player;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  double needle(WidgetTester tester) =>
      tester.widget<RecordDeck>(find.byType(RecordDeck)).position.value;

  /// A point of the 390 × 330 board, on the screen.
  Offset onDeck(WidgetTester tester, Offset board) {
    final gesture = find.descendant(
      of: find.byType(RecordDeck),
      matching: find.byType(RawGestureDetector),
    );
    return (tester.renderObject(gesture.first) as RenderBox).localToGlobal(board);
  }

  Future<void> dragArm(WidgetTester tester, double from, double to, {bool letGo = true}) async {
    final gesture = await tester.startGesture(onDeck(tester, DeckGeometry.needleAt(from)));
    for (var i = 1; i <= 10; i++) {
      final at = from + (to - from) * i / 10;
      await gesture.moveTo(onDeck(tester, DeckGeometry.needleAt(at)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    if (!letGo) {
      addTearDown(gesture.up);
      return;
    }
    await gesture.up();
    await settle(tester);
  }

  test('the needle goes from the edge to the label', () {
    for (final p in [0.0, 0.25, 0.5, 1.0]) {
      final needle = DeckGeometry.needleAt(p);
      final r = (needle - DeckGeometry.centre).distance;
      expect(r, closeTo(DeckGeometry.radiusAt(p), 0.001));
      expect(DeckGeometry.positionAt(needle), closeTo(p, 0.001));
    }
    // The arm turns inwards, and stays on the board.
    expect(DeckGeometry.armAngle(1), greaterThan(DeckGeometry.armAngle(0)));
    expect(DeckGeometry.armAngle(1), lessThan(math.pi / 5));
  });

  test('lengths, search and the song being played', () {
    expect(totalLength(long), '25 h 36 min');
    expect(totalLength(short), '27 min');
    expect(totalLength(const []), isNull);

    final songs = [_song(1, title: 'Perché no'), _song(2, title: 'Vetro'), _song(3)];
    expect(searchSongs(songs, 'perche'), [0]);
    expect(searchSongs(songs, 'dispari brano'), [2]);
    expect(searchSongs(songs, ' '), [0, 1, 2]);

    final queue = const QueueState<Song>().replace(short, startIndex: 4);
    expect(playingIndex(queue, short), 4);
    // One more song in the playlist since it started: still this one.
    expect(playingIndex(queue, [...short, _song(1)]), 4);
    // An album with one song that is in the playlist too: not the playlist.
    expect(playingIndex(const QueueState<Song>().replace([short.first, _song(1)]), short), isNull);
  });

  testWidgets('the arm goes through 512 songs, and opens them where it is let go', (tester) async {
    await pump(tester);
    expect(find.text('512 brani · 25 h 36 min'), findsOneWidget);
    expect(needle(tester), 0);

    await dragArm(tester, 0, 0.6, letGo: false);
    expect(find.text('di 512'), findsOneWidget);
    expect(needle(tester), closeTo(0.6, 0.01));
    final song = RecordDeck.songAt(needle(tester), 512) + 1;
    expect(find.text('$song'), findsWidgets);
  });

  testWidgets('let go, the songs around the needle are on screen and play', (tester) async {
    final player = await pump(tester);
    await dragArm(tester, 0, 0.6);
    final i = RecordDeck.songAt(needle(tester), 512);
    final row = find.text('Brano ${i + 1}');
    expect(row.hitTestable(), findsOneWidget);

    await tester.tap(row);
    await settle(tester);
    expect(player.played.single.start, i);
    expect(player.played.single.songs, hasLength(512));
    expect(player.played.single.playlist, 1);
  });

  testWidgets('scrolling the list moves the needle, down to the last song', (tester) async {
    await pump(tester);
    await tester.tap(find.text('512 brani'));
    await settle(tester);
    await tester.fling(find.text('Brano 2'), const Offset(0, -400), 4000);
    await settle(tester);
    final middle = needle(tester);
    expect(middle, greaterThan(0));

    await dragArm(tester, middle, 1);
    expect(needle(tester), 1);
    expect(find.text('Brano 512').hitTestable(), findsOneWidget);
  });

  testWidgets('search finds a song far down, and closing goes back to the sleeves', (tester) async {
    final player = await pump(tester);
    await tester.tap(find.text('512 brani'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'brano 498');
    await settle(tester);
    await tester.tap(find.text('Brano 498'));
    await settle(tester);
    expect(player.played.single.start, 497);

    await tester.enterText(find.byType(TextField), 'zzz');
    await settle(tester);
    expect(find.text('Nessun risultato trovato.'), findsOneWidget);

    // The back gesture closes the songs, not the page.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    expect(navigator.canPop(), isTrue);
    navigator.pop();
    await settle(tester);
    expect(find.text('512 brani').hitTestable(), findsOneWidget);
    expect(navigator.canPop(), isFalse);
  });

  testWidgets('a sleeve changes the record without touching the music', (tester) async {
    final player = await pump(tester);
    await tester.tap(find.text('Pioggia'));
    await settle(tester);
    expect(find.text('9 brani · 27 min'), findsOneWidget);
    expect(player.played, isEmpty);
    await tester.tap(find.byTooltip('Riproduci'));
    expect(player.played.single.playlist, 2);
    expect(player.played.single.shuffle, isFalse);
    await tester.tap(find.byTooltip('Casuale'));
    expect(player.played.last.shuffle, isTrue);
  });

  testWidgets('the needle starts on the song being played', (tester) async {
    final player = await pump(
      tester,
      queue: const QueueState<Song>().replace(long, startIndex: 300),
      playing: true,
    );
    expect(needle(tester), closeTo(300 / 511, 0.0001));
    await tester.tap(find.byTooltip('Pausa'));
    expect(player.toggles, 1);
  });

  testWidgets('an empty playlist: no arm to drag, and what to do', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Da riempire'));
    await settle(tester);
    await dragArm(tester, 0, 0.5);
    expect(needle(tester), 0);
    await tester.tap(find.text('0 brani').last);
    await settle(tester);
    expect(find.text('Playlist vuota.').hitTestable(), findsOneWidget);
  });

  testWidgets('the liked songs are the first record, without a menu', (tester) async {
    final player = await pump(
      tester,
      library: [
        _song(1, liked: DateTime(2026, 2)),
        _song(2, liked: DateTime(2026, 3)),
        _song(3),
      ],
    );
    expect(find.text(likedSongsTitle), findsWidgets);
    expect(find.text('2 brani · 6 min'), findsOneWidget);
    expect(find.byIcon(Icons.more_vert_outlined).hitTestable(), findsNothing);
    await tester.tap(find.byTooltip('Riproduci'));
    // The latest like first.
    expect([for (final s in player.played.single.songs) s.id], [2, 1]);
  });

  for (final (name, size, scale) in [
    ('small phone', const Size(375, 505), 1.0),
    ('phone with the keyboard up', const Size(390, 330), 1.0),
    ('large text', const Size(393, 620), 1.6),
    ('computer', const Size(1200, 700), 1.0),
    ('low computer window', const Size(900, 480), 1.0),
    ('big screen', const Size(1840, 980), 1.0),
  ]) {
    testWidgets('fits: $name', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, size: size);
      expect(tester.takeException(), isNull);
      if (size.width < 820) {
        await tester.tap(find.text('512 brani'), warnIfMissed: false);
        await settle(tester);
      } else {
        // The songs are beside the record, always.
        expect(find.text('Brano 1').hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the page of one playlist has the songs open and no sleeves', (tester) async {
    await pump(tester, screen: const PlaylistDetailScreen(playlistId: 1));
    expect(find.text('Brano 1').hitTestable(), findsOneWidget);
    expect(find.text('Pioggia'), findsNothing);
    await tester.tap(find.byTooltip('Chiudi i brani'));
    await settle(tester);
    expect(find.text('512 brani').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('the sleeve of a playlist: the first four albums, once each', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = PlaylistsRepository(db);
    final id = await repo.create('Mista');
    Future<int> add(String? album, String? cover) => db
        .into(db.songs)
        .insert(
          SongsCompanion.insert(
            title: 'x',
            artist: 'y',
            filePath: 'songs/$album$cover.m4a',
            album: Value(album),
            coverPath: Value(cover),
          ),
        );
    final ids = [
      await add('A', 'a1'),
      await add('A', 'a2'),
      await add(null, null),
      await add('B', 'b'),
      await add(null, 'c'),
    ];
    await repo.addSongs(id, ids);
    expect(await repo.watchCovers(id).first, ['a1', 'b', 'c']);
    await repo.addSongs(id, [await add('D', 'd'), await add('E', 'e')]);
    expect(await repo.watchCovers(id).first, ['a1', 'b', 'c', 'd']);
  });
}
