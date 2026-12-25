import 'dart:io';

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
import 'package:liveplayer/features/playlists/playlist_shelf.dart';
import 'package:liveplayer/features/playlists/playlist_songs.dart';
import 'package:liveplayer/features/playlists/playlists_screen.dart';
import 'package:liveplayer/features/queue/queue_state.dart';
import 'package:liveplayer/providers.dart';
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

  /// What scrolls the songs (not the sleeves).
  Finder songsList() =>
      find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);

  /// The bar along the songs.
  Finder bar() => find.bySemanticsLabel('Scorri i brani');

  /// Drags the bar from its top to [to] (0 = top, 1 = bottom).
  Future<void> dragBar(WidgetTester tester, double to, {bool letGo = true}) async {
    final box = tester.getRect(bar());
    final gesture = await tester.startGesture(Offset(box.center.dx, box.top + 28));
    for (var i = 1; i <= 10; i++) {
      await gesture.moveTo(Offset(box.center.dx, box.top + 28 + (box.height - 56) * to * i / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    if (!letGo) {
      addTearDown(gesture.up);
      return;
    }
    await gesture.up();
    await settle(tester);
  }

  /// Slides the sleeves [steps] to the left (the next playlists).
  Future<void> slide(WidgetTester tester, int steps) async {
    for (var i = 0; i < steps; i++) {
      await tester.drag(find.byType(PageView), const Offset(-220, 0));
      await settle(tester);
    }
  }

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

  test('the glow stays dark enough for white text', () {
    for (final c in const [
      Color(0xFFFFFFFF),
      Color(0xFFFFEE00),
      Color(0xFF000000),
      Color(0xFF0033FF),
    ]) {
      final l = HSLColor.fromColor(glowTint(c)).lightness;
      expect(l, inInclusiveRange(0.33, 0.51));
    }
  });

  testWidgets('the bar runs through 512 songs, down to the last', (tester) async {
    await pump(tester);
    expect(bar(), findsOneWidget);
    await dragBar(tester, 0.5, letGo: false);
    // While it is held: the number of the song at the top of the list.
    expect(
      find.text('256').evaluate().isNotEmpty || find.text('255').evaluate().isNotEmpty,
      isTrue,
    );
    expect(find.text('Brano 256').hitTestable(), findsOneWidget);
  });

  testWidgets('let go at the bottom, the last song is there and plays', (tester) async {
    final player = await pump(tester);
    await dragBar(tester, 1);
    await tester.tap(find.text('Brano 512'));
    expect(player.played.single.start, 511);
    expect(player.played.single.playlist, 1);
  });

  testWidgets('search finds a song far down', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), 'brano 498');
    await settle(tester);
    expect(find.text('Brano 498').hitTestable(), findsOneWidget);
    expect(find.text('Brano 1'), findsNothing);
    await tester.enterText(find.byType(TextField), 'nessuno così');
    await settle(tester);
    expect(find.text('Nessun risultato trovato.'), findsOneWidget);
  });

  testWidgets('sliding the sleeves changes the playlist without touching the music', (
    tester,
  ) async {
    final player = await pump(tester);
    expect(find.text('Tutto quanto'), findsOneWidget);
    await slide(tester, 1);
    expect(find.text('Pioggia'), findsOneWidget);
    expect(find.text('9 BRANI · 27 MIN'), findsOneWidget);
    // Nine songs: nothing to grab.
    expect(bar(), findsNothing);
    expect(player.played, isEmpty);
    await tester.tap(find.text('Riproduci'));
    expect(player.played.single.playlist, 2);
    expect(player.played.single.shuffle, isFalse);
    await tester.tap(find.text('Casuale'));
    expect(player.played.last.shuffle, isTrue);
  });

  testWidgets('a tap on a sleeve at the side brings it in front', (tester) async {
    await pump(tester);
    // Only its edge peeks in at the right.
    final sleeve = tester.getRect(find.bySemanticsLabel('Pioggia'));
    await tester.tapAt(Offset(380, sleeve.center.dy));
    await settle(tester);
    expect(find.text('9 BRANI · 27 MIN'), findsOneWidget);
  });

  testWidgets('beside the sleeves, the list opens on the song being played', (tester) async {
    final player = await pump(
      tester,
      size: const Size(1200, 700),
      queue: const QueueState<Song>().replace(long, startIndex: 300),
      playing: true,
    );
    expect(find.text('Brano 301').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Pausa'));
    expect(player.toggles, 1);
    await tester.tap(find.byTooltip('Playlist successiva'));
    await settle(tester);
    expect(find.text('Pioggia'), findsOneWidget);
    expect(player.toggles, 1);
  });

  testWidgets('an empty playlist says what to do', (tester) async {
    await pump(tester);
    await slide(tester, 2);
    expect(find.text('Da riempire'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Playlist vuota.'), 100, scrollable: songsList());
    expect(find.text('Playlist vuota.'), findsOneWidget);
  });

  testWidgets('the liked songs are the first playlist, without a menu', (tester) async {
    final player = await pump(
      tester,
      library: [
        _song(1, liked: DateTime(2026, 2)),
        _song(2, liked: DateTime(2026, 3)),
        _song(3),
      ],
    );
    expect(find.text(likedSongsTitle), findsOneWidget);
    expect(find.text('2 BRANI · 6 MIN'), findsOneWidget);
    expect(find.byType(PlaylistMenu), findsNothing);
    await tester.tap(find.text('Riproduci'));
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
      if (size.width >= 820) {
        // The songs are beside the sleeves, always.
        expect(find.text('Brano 1').hitTestable(), findsOneWidget);
      }
      await dragBar(tester, 0.7);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the page of one playlist has no sleeves to slide', (tester) async {
    await pump(tester, screen: const PlaylistDetailScreen(playlistId: 1));
    expect(find.text('Tutto quanto'), findsOneWidget);
    expect(find.byType(PageView), findsNothing);
    await dragBar(tester, 1);
    expect(find.text('Brano 512').hitTestable(), findsOneWidget);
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
