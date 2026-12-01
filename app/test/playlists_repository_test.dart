import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/list_utils.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/repositories/playlists_repository.dart';
import 'package:liveplayer/data/repositories/songs_repository.dart';

void main() {
  late AppDatabase db;
  late PlaylistsRepository playlists;
  late SongsRepository songs;
  late List<int> songIds;
  late int playlistId;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    playlists = PlaylistsRepository(db);
    songs = SongsRepository(db, playlists);
    songIds = [
      for (final t in ['A', 'B', 'C', 'D'])
        (await songs.insert(SongsCompanion.insert(title: t, artist: 'X', filePath: 'songs/$t.m4a')))
            .id,
    ];
    playlistId = await playlists.create('  Mix  ');
    for (final id in songIds) {
      await playlists.addSong(playlistId, id);
    }
  });

  tearDown(() => db.close());

  test('playlist picture can be set and removed', () async {
    Future<String?> cover() async => (await playlists.watchPlaylist(playlistId).first)!.coverPath;
    expect(await cover(), null);
    await playlists.setCover(playlistId, 'covers/playlist_1.jpg');
    expect(await cover(), 'covers/playlist_1.jpg');
    await playlists.setCover(playlistId, null);
    expect(await cover(), null);
  });

  Future<List<String>> titles([int? id]) async => [
    for (final e in await playlists.getEntries(id ?? playlistId)) e.song.title,
  ];

  Future<void> expectContiguous([int? id]) async {
    final entries = await playlists.getEntries(id ?? playlistId);
    expect([for (final e in entries) e.position], List.generate(entries.length, (i) => i));
  }

  test('insert appends with contiguous positions', () async {
    expect(await titles(), ['A', 'B', 'C', 'D']);
    await expectContiguous();
  });

  test('names are trimmed and rename works', () async {
    final summaries = await playlists.watchPlaylists().first;
    expect(summaries.single.playlist.name, 'Mix');
    expect(summaries.single.songCount, 4);
    await playlists.rename(playlistId, ' Road trip ');
    expect((await playlists.watchPlaylist(playlistId).first)!.name, 'Road trip');
  });

  test('move down and up', () async {
    await playlists.moveEntry(playlistId, 0, 2);
    expect(await titles(), ['B', 'C', 'A', 'D']);
    await expectContiguous();

    await playlists.moveEntry(playlistId, 3, 0);
    expect(await titles(), ['D', 'B', 'C', 'A']);
    await expectContiguous();
  });

  test('move to the same position is a no-op', () async {
    await playlists.moveEntry(playlistId, 1, 1);
    expect(await titles(), ['A', 'B', 'C', 'D']);
  });

  test('remove closes the gap', () async {
    final entries = await playlists.getEntries(playlistId);
    await playlists.removeEntry(entries[1].entryId);
    expect(await titles(), ['A', 'C', 'D']);
    await expectContiguous();
  });

  test('same song can appear twice; removing one entry keeps the other', () async {
    await playlists.addSong(playlistId, songIds[0]);
    expect(await titles(), ['A', 'B', 'C', 'D', 'A']);
    final entries = await playlists.getEntries(playlistId);
    await playlists.removeEntry(entries.first.entryId);
    expect(await titles(), ['B', 'C', 'D', 'A']);
    await expectContiguous();
  });

  test('deleting a song removes it from every playlist and renumbers', () async {
    final other = await playlists.create('Other');
    await playlists.addSong(other, songIds[1]);
    await playlists.addSong(other, songIds[2]);
    await playlists.addSong(other, songIds[1]);

    await songs.delete(songIds[1]); // "B"

    expect(await titles(), ['A', 'C', 'D']);
    expect(await titles(other), ['C']);
    await expectContiguous();
    await expectContiguous(other);
    expect(await songs.getById(songIds[1]), isNull);
  });

  test('deleting a playlist keeps the songs', () async {
    await playlists.delete(playlistId);
    expect(await playlists.watchPlaylists().first, isEmpty);
    expect(await db.select(db.playlistSongs).get(), isEmpty);
    expect((await songs.watchAll().first).length, 4);
  });

  test('youtubeId is unique', () async {
    await songs.insert(
      SongsCompanion.insert(
        title: 'Y',
        artist: 'Z',
        filePath: 'songs/y.m4a',
        youtubeId: const Value('abc'),
      ),
    );
    expect(
      () => songs.insert(
        SongsCompanion.insert(
          title: 'Y2',
          artist: 'Z',
          filePath: 'songs/y2.m4a',
          youtubeId: const Value('abc'),
        ),
      ),
      throwsA(isA<SqliteException>()),
    );
    expect((await songs.findByYoutubeId('abc'))!.title, 'Y');
  });

  group('moveItem', () {
    test('moves forward and backward', () {
      expect(moveItem([1, 2, 3, 4], 0, 3), [2, 3, 4, 1]);
      expect(moveItem([1, 2, 3, 4], 3, 0), [4, 1, 2, 3]);
      expect(moveItem([1, 2, 3, 4], 1, 2), [1, 3, 2, 4]);
    });

    test('rejects invalid indices', () {
      expect(() => moveItem([1, 2], 0, 2), throwsRangeError);
    });
  });
}
