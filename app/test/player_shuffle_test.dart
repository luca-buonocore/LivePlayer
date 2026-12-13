import 'package:shared_preferences/shared_preferences.dart';

import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/features/player/audio_engine.dart';
import 'package:liveplayer/features/player/player_controller.dart';
import 'package:liveplayer/features/settings/settings.dart';
import 'package:liveplayer/providers.dart';

/// Shuffle lights up only when the user asks for it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  late Directory root;
  late AppDatabase db;
  late FakeAudioEngine engine;
  late ProviderContainer container;
  late List<Song> album;
  late List<Song> others;

  Future<void> start({QueueEnd queueEnd = QueueEnd.restart}) async {
    root = await Directory.systemTemp.createTemp('lp_player');
    db = AppDatabase(NativeDatabase.memory());
    engine = FakeAudioEngine();
    container = ProviderContainer(
      overrides: [
        appPathsProvider.overrideWithValue(AppPaths(root)),
        databaseProvider.overrideWithValue(db),
        audioPlayerProvider.overrideWithValue(engine),
        initialSettingsProvider.overrideWithValue(AppSettings(queueEnd: queueEnd)),
      ],
    );
    final repo = container.read(songsRepositoryProvider);
    Future<Song> song(String title, String albumName) async => repo.insert(
      SongsCompanion.insert(
        title: title,
        artist: 'X',
        album: Value(albumName),
        filePath: 'songs/$title.m4a',
      ),
    );
    album = [
      for (final t in ['a1', 'a2', 'a3']) await song(t, 'A'),
    ];
    others = [for (var i = 0; i < 12; i++) await song('b$i', 'B')];
  }

  tearDown(() async {
    container.dispose();
    await db.close();
    await root.delete(recursive: true);
  });

  PlayerController player() => container.read(playerControllerProvider.notifier);
  List<String> queue() => [
    for (final e in container.read(playerControllerProvider).entries) e.item.title,
  ];
  bool shuffleOn() => container.read(playerControllerProvider).shuffle;
  String? current() => container.read(playerControllerProvider).current?.item.title;

  Future<void> finishSong() async {
    engine.complete();
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('tapping a song plays the list in order, even after a shuffled one', () async {
    await start();
    await player().playSongs(others, shuffle: true);
    expect(shuffleOn(), isTrue);

    await player().playSongs(album, startIndex: 1);
    expect(shuffleOn(), isFalse);
    expect(queue(), ['a1', 'a2', 'a3']);
    expect(current(), 'a2');
  });

  test('the shuffle button still shuffles the list being played', () async {
    await start();
    await player().playSongs(album, startIndex: 1);
    player().toggleShuffle();
    expect(shuffleOn(), isTrue);
    expect(current(), 'a2');
  });

  test('after a single song the library plays in random order, shuffle stays off', () async {
    await start();
    await player().playSongs([album.first]);
    await finishSong();

    expect(shuffleOn(), isFalse);
    expect(queue().toSet(), {'a2', 'a3', for (final s in others) s.title});
    expect(queue(), isNot(contains('a1')));
  });

  test('restart setting: the album starts again, in order, shuffle off', () async {
    await start();
    await player().playSongs(album, startIndex: 2);
    await finishSong();

    expect(shuffleOn(), isFalse);
    expect(queue(), ['a1', 'a2', 'a3']);
    expect(current(), 'a1');
  });

  test('"continue in random order": the whole library, not the same album again', () async {
    await start(queueEnd: QueueEnd.shuffle);
    await player().playSongs(album, startIndex: 2);
    await finishSong();

    expect(shuffleOn(), isFalse);
    final next = queue();
    expect(next.toSet(), {'a1', 'a2', for (final s in others) s.title});
    expect(next, isNot(contains('a3')));
    expect(next.length, 14);
  });

  test('shuffle the user turned on stays on when the library goes on', () async {
    await start(queueEnd: QueueEnd.shuffle);
    await player().playSongs(album, shuffle: true);
    for (var i = 0; i < 3; i++) {
      await finishSong();
    }
    expect(shuffleOn(), isTrue);
    expect(queue().length, 14);
  });
}
