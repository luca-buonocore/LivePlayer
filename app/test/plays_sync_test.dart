import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/repositories/plays_repository.dart';

void main() {
  test('listens: sent once, again when they grow, merged from other devices', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final plays = PlaysRepository(db);
    final song = Song(
      id: 1,
      title: 'CENERE',
      artist: 'Lazza',
      filePath: 'songs/1.m4a',
      addedAt: DateTime(2026),
      creditsResolved: false,
    );

    final id = await plays.start(song, at: DateTime(2026, 5), listenedMs: 30000);
    var out = await plays.unsynced();
    expect(out.single.uid, isNotNull);
    await plays.markSynced(out.single);
    expect(await plays.unsynced(), isEmpty);

    // Still playing: it goes again with the new time.
    await plays.setListened(id, 60000);
    out = await plays.unsynced();
    expect(out.single.listenedMs, 60000);

    // From another device: added once, its time only grows.
    Future<void> remote(int ms) => plays.applyRemote(
      uid: 'other-device-play',
      songId: null,
      title: 'Moonlight',
      artist: 'Sfera Ebbasta',
      album: null,
      playedAt: DateTime(2026, 6),
      listenedMs: ms,
    );
    await remote(40000);
    await remote(90000);
    await remote(1000);
    final year = await plays.ofYear(2026);
    expect(year, hasLength(2));
    expect(year.last.listenedMs, 90000);
    // Not sent back: the server has it already.
    expect((await plays.unsynced()).map((p) => p.uid), isNot(contains('other-device-play')));
  });
}
