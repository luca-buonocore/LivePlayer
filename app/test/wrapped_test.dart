import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/features/wrapped/listen_tracker.dart';
import 'package:liveplayer/features/wrapped/wrapped_stats.dart';

Song song(int id, String title, String artist, {String? album, int ms = 180000, DateTime? added}) =>
    Song(
      id: id,
      title: title,
      artist: artist,
      album: album,
      durationMs: ms,
      filePath: 'songs/$id.m4a',
      creditsResolved: false,
      addedAt: added ?? DateTime(2025),
    );

void main() {
  group('ListenTracker', () {
    late List<(int songId, int ms)> started;
    late Map<int, int> updated;
    late ListenTracker tracker;

    setUp(() {
      started = [];
      updated = {};
      tracker = ListenTracker(
        start: (s, at, ms) async {
          started.add((s.id, ms));
          return started.length;
        },
        update: (id, ms) async => updated[id] = ms,
        clock: () => DateTime(2026, 12, 2),
      );
    });

    /// Plays [seconds] of [entry] in 0.5 s steps from [from].
    void play(int entry, Song s, int seconds, {int from = 0, bool playing = true}) {
      for (var ms = from * 1000; ms <= (from + seconds) * 1000; ms += 500) {
        tracker.onPosition(
          entry: entry,
          song: s,
          position: Duration(milliseconds: ms),
          playing: playing,
        );
      }
    }

    test('a song skipped before 30 seconds is not a listen', () async {
      play(1, song(1, 'A', 'X'), 20);
      tracker.finish();
      await pumpEventQueue();
      expect(started, isEmpty);
    });

    test('after 30 seconds it is, and its time grows while it plays', () async {
      final a = song(1, 'A', 'X');
      play(1, a, 100);
      tracker.finish();
      await pumpEventQueue();
      expect(started, [(1, 30000)]);
      expect(updated[1], 100000);
    });

    test('a short song counts after half of it', () async {
      play(1, song(1, 'Interlude', 'X', ms: 40000), 25);
      await pumpEventQueue();
      expect(started, [(1, 20000)]);
    });

    test('paused time and seeks do not count', () async {
      final a = song(1, 'A', 'X');
      play(1, a, 20, playing: false);
      // A jump forward (seek) of 60 s.
      tracker.onPosition(entry: 1, song: a, position: const Duration(seconds: 80), playing: true);
      await pumpEventQueue();
      expect(started, isEmpty);
    });

    test('the same song again (new queue entry) is a new listen', () async {
      final a = song(1, 'A', 'X');
      play(1, a, 40);
      play(2, a, 40);
      tracker.finish();
      await pumpEventQueue();
      expect(started.length, 2);
    });
  });

  group('computeWrapped', () {
    Play p(int id, Song s, DateTime at, int minutes) => Play(
      synced: false,
      id: id,
      songId: s.id,
      title: s.title,
      artist: s.artist,
      album: s.album,
      playedAt: at,
      listenedMs: minutes * 60000,
    );

    final cenere = song(1, 'CENERE', 'Lazza', album: 'LOCURA', added: DateTime(2026, 3));
    final molotov = song(2, 'MOLOTOV', 'Lazza', album: 'LOCURA');
    final rich = song(3, 'Rich Flex', 'Drake', album: 'Her Loss');

    test('nothing listened that year: no recap', () {
      expect(computeWrapped([p(1, cenere, DateTime(2025, 5), 3)], 2026, library: [cenere]), isNull);
    });

    test('songs by plays, artists and albums by time, month and day records', () {
      final plays = [
        p(1, cenere, DateTime(2026, 3, 4, 10), 3),
        p(2, cenere, DateTime(2026, 3, 4, 11), 3),
        p(3, cenere, DateTime(2026, 5, 1), 3),
        p(4, rich, DateTime(2026, 5, 2), 4),
        p(5, rich, DateTime(2026, 5, 3), 4),
        p(6, molotov, DateTime(2026, 5, 3), 1),
        p(7, cenere, DateTime(2025, 12, 31), 30), // last year: not counted
      ];
      final w = computeWrapped(
        plays,
        2026,
        library: [cenere, molotov, rich],
        now: DateTime(2027, 1, 2),
      )!;
      expect(w.minutes, 18);
      expect(w.plays, 6);
      expect(w.topSongs.map((s) => s.title), ['CENERE', 'Rich Flex', 'MOLOTOV']);
      expect(w.topSongs.first.plays, 3);
      expect(w.topArtists.map((a) => a.name), ['Lazza', 'Drake']);
      expect(w.topArtists.first.ms, 10 * 60000);
      expect(w.topAlbums.first.name, 'LOCURA');
      expect(w.busiestMonth, 5);
      // Two listens of CENERE on March 4: 6 minutes, more than any other day.
      expect(w.recordDay, DateTime(2026, 3, 4));
      expect(w.recordDayMs, 6 * 60000);
      expect(w.songCount, 3);
      expect(w.artistCount, 2);
      expect(w.discovered, 1); // CENERE, added in 2026
      expect(w.newSongs.map((s) => s.title), ['CENERE']);
      // One groove a month on the record of the year: March 6 min, May 12.
      expect(w.monthMs, [0, 0, 6 * 60000, 0, 12 * 60000, 0, 0, 0, 0, 0, 0, 0]);
      expect(w.partial, isFalse);
    });

    test('the hours of the day, and the names of the artists', () {
      final old = song(4, '883 - Come mai', 'Warner Music Italy');
      final w = computeWrapped(
        [
          p(1, rich, DateTime(2026, 5, 2, 13, 10), 4),
          p(2, cenere, DateTime(2026, 5, 3, 13, 50), 3),
          p(3, old, DateTime(2026, 5, 3, 0, 5), 2),
        ],
        2026,
        library: [cenere, rich, old],
      )!;
      expect(w.hourMs, hasLength(24));
      expect(w.hourMs[13], 7 * 60000);
      expect(w.hourMs[0], 2 * 60000);
      // The label that uploaded the song is not its artist.
      expect(w.artistNames, ['Drake', 'Lazza', '883']);
    });

    test('a deleted song still counts, by its name', () {
      final gone = Play(
        synced: false,
        id: 1,
        songId: 99,
        title: 'Vecchia',
        artist: 'Qualcuno',
        playedAt: DateTime(2026, 2),
        listenedMs: 120000,
      );
      final w = computeWrapped([gone, gone], 2026, library: const [], now: DateTime(2026, 12))!;
      expect(w.topSongs.single.title, 'Vecchia');
      expect(w.topSongs.single.plays, 2);
      expect(w.topSongs.single.song, isNull);
      expect(w.partial, isTrue);
    });
  });
}
