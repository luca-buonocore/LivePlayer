import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/features/player/audio_engine.dart';
import 'package:liveplayer/features/player/equalizer.dart';
import 'package:liveplayer/features/player/player_controller.dart';
import 'package:liveplayer/providers.dart';
import 'package:media_kit/media_kit.dart';

/// The real engine (libmpv) on this machine: it opens a file, plays it, and
/// takes the equalizer. Run with: flutter test integration_test -d windows
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  /// 4 seconds of a 440 Hz tone, as a WAV file.
  File toneFile() {
    const rate = 44100;
    const seconds = 4;
    final samples = Int16List(rate * seconds);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = (math.sin(2 * math.pi * 440 * i / rate) * 8000).round();
    }
    final data = samples.buffer.asUint8List();
    final header = ByteData(44)
      ..setUint32(0, 0x52494646) // RIFF
      ..setUint32(4, 36 + data.length, Endian.little)
      ..setUint32(8, 0x57415645) // WAVE
      ..setUint32(12, 0x666d7420) // fmt
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 1, Endian.little)
      ..setUint32(24, rate, Endian.little)
      ..setUint32(28, rate * 2, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little)
      ..setUint32(36, 0x64617461) // data
      ..setUint32(40, data.length, Endian.little);
    final file = File('${Directory.systemTemp.path}${Platform.pathSeparator}lp_tone.wav');
    file.writeAsBytesSync([...header.buffer.asUint8List(), ...data]);
    return file;
  }

  /// As in the app, but with nothing to hear.
  MediaKitEngine silentEngine() => MediaKitEngine()..setVolume(0);

  testWidgets('plays a file with the equalizer never touched', (tester) async {
    await tester.runAsync(() async {
      final engine = silentEngine();
      await engine.open(toneFile().path);
      await engine.play();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(engine.position.inMilliseconds, greaterThan(500));
      // What the app sends at the start: a filter the engine does not have
      // would stop the sound of everything.
      await engine.setEqualizer(const EqSettings());
      final before = engine.position;
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(engine.position, greaterThan(before));
      await engine.dispose();
    });
  });

  testWidgets('plays a file with the equalizer on, and reaches the end', (tester) async {
    await tester.runAsync(() async {
      final engine = silentEngine();
      final completed = engine.completedStream.first;
      await engine.setEqualizer(EqPreset.warm.settings);
      await engine.open(toneFile().path);
      final length = await engine.durationStream.firstWhere((d) => d != null);
      expect(length!.inMilliseconds, closeTo(4000, 200));

      await engine.play();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(engine.playing, isTrue);
      expect(engine.position.inMilliseconds, greaterThan(500));

      // Turning the knobs while it plays.
      await engine.setEqualizer(const EqSettings(bass: 8, mid: -4, treble: 2));
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(engine.playing, isTrue);

      await completed.timeout(const Duration(seconds: 8));
      await engine.dispose();
    });
  });

  testWidgets('a song tapped or skipped to plays by itself (one click)', (tester) async {
    await tester.runAsync(() async {
      final root = Directory.systemTemp.createTempSync('lp_play');
      Directory('${root.path}/songs').createSync();
      final tone = toneFile();
      for (var i = 0; i < 3; i++) {
        tone.copySync('${root.path}/songs/t$i.wav');
      }
      final songs = [
        for (var i = 0; i < 3; i++)
          Song(
            id: i + 1,
            title: 'Tono $i',
            artist: 'Test',
            durationMs: 4000,
            filePath: 'songs/t$i.wav',
            addedAt: DateTime(2026),
            creditsResolved: false,
          ),
      ];
      final engine = silentEngine();
      final container = ProviderContainer(
        overrides: [
          appPathsProvider.overrideWithValue(AppPaths(root)),
          audioPlayerProvider.overrideWithValue(engine),
        ],
      );
      final player = container.read(playerControllerProvider.notifier);

      Future<void> expectPlaying(String what, int songId) async {
        await Future<void>.delayed(const Duration(milliseconds: 900));
        expect(container.read(playerControllerProvider).current?.item.id, songId, reason: what);
        expect(engine.playing, isTrue, reason: '$what: not playing');
        expect(engine.position.inMilliseconds, greaterThan(200), reason: '$what: stuck at 0');
      }

      await player.playSongs(songs);
      await expectPlaying('first song', 1);
      await player.next();
      await expectPlaying('skip to next', 2);
      await player.playSongs(songs, startIndex: 2);
      await expectPlaying('new song tapped', 3);
      // Within the first 3 seconds, previous goes back a song.
      await player.previous();
      await expectPlaying('previous', 2);

      container.dispose();
      await engine.dispose();
    });
  });

  testWidgets('a song played to the end is in the history (for the Wrapped)', (tester) async {
    await tester.runAsync(() async {
      final root = Directory.systemTemp.createTempSync('lp_wrapped');
      Directory('${root.path}/songs').createSync();
      toneFile().copySync('${root.path}/songs/t.wav');
      final db = AppDatabase(NativeDatabase.memory());
      final engine = silentEngine();
      final container = ProviderContainer(
        overrides: [
          appPathsProvider.overrideWithValue(AppPaths(root)),
          audioPlayerProvider.overrideWithValue(engine),
          databaseProvider.overrideWithValue(db),
        ],
      );
      // A 4 s song counts after half of it.
      final tone = Song(
        id: 7,
        title: 'Tono',
        artist: 'Test',
        album: 'Prove',
        durationMs: 4000,
        filePath: 'songs/t.wav',
        addedAt: DateTime(2026),
        creditsResolved: false,
      );
      final completed = engine.completedStream.first;
      await container.read(playerControllerProvider.notifier).playSongs([tone]);
      await completed.timeout(const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 500));

      final plays = await container.read(playsRepositoryProvider).ofYear(DateTime.now().year);
      expect(plays, hasLength(1));
      expect(plays.single.songId, 7);
      expect(plays.single.album, 'Prove');
      expect(plays.single.listenedMs, greaterThan(2000));

      container.dispose();
      await engine.dispose();
      await db.close();
    });
  });

  testWidgets('a broken file is reported', (tester) async {
    await tester.runAsync(() async {
      final engine = silentEngine();
      final bad = File('${Directory.systemTemp.path}${Platform.pathSeparator}lp_bad.mp3')
        ..writeAsStringSync('not audio');
      final failed = engine.failedStream.first;
      await engine.open(bad.path);
      await failed.timeout(const Duration(seconds: 8));
      await engine.dispose();
    });
  });
}
