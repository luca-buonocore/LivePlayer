import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/remote/lp_api.dart';
import 'package:liveplayer/data/remote/remote_models.dart';
import 'package:liveplayer/data/repositories/playlists_repository.dart';
import 'package:liveplayer/data/repositories/songs_repository.dart';
import 'package:liveplayer/features/search/search_logic.dart';
import 'package:liveplayer/features/settings/settings.dart';

const _v1Songs = '''
CREATE TABLE songs (
  id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
  youtube_id TEXT NULL UNIQUE,
  title TEXT NOT NULL,
  artist TEXT NOT NULL,
  duration_ms INTEGER NULL,
  file_path TEXT NOT NULL,
  cover_path TEXT NULL,
  added_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER))
)''';

void main() {
  test('metadata JSON from the server', () {
    final m = TrackMetadata.fromJson({
      'videoId': 'tEC8iVRpO_k',
      'title': 'Moonlight',
      'artist': 'Sfera Ebbasta',
      'rawTitle': 'Sfera Ebbasta - Moonlight (Official Audio)',
      'durationSec': 193,
      'album': 'PUROSANGUE',
      'albumId': '1151206241',
      'trackNumber': 7,
      'trackCount': 11,
      'year': 2026,
      'artworkUrl': 'https://cdn/x.jpg',
      'matched': true,
    });
    expect(m.title, 'Moonlight');
    expect(m.hasAlbum, isTrue);
    expect(m.trackNumber, 7);

    final single = TrackMetadata.fromJson({
      'videoId': 'x',
      'title': 'T',
      'artist': 'A',
      'rawTitle': 'T',
      'durationSec': null,
      'albumId': '1',
      'trackCount': 1,
    });
    expect(single.hasAlbum, isFalse);
  });

  test('album JSON keeps unmatched tracks', () {
    final album = AlbumInfo.fromJson({
      'albumId': '1',
      'name': 'Disco',
      'artist': 'A',
      'year': 2026,
      'artworkUrl': null,
      'trackCount': 2,
      'tracks': [
        {
          'trackNumber': 1,
          'title': 'Uno',
          'artist': 'A',
          'durationSec': 100,
          'videoId': 'aaaaaaaaaaa',
          'youtubeTitle': 'A - Uno (Audio)',
        },
        {'trackNumber': 2, 'title': 'Due', 'artist': 'A', 'durationSec': 90, 'videoId': null},
      ],
    });
    expect(album.trackCount, 2);
    final m = TrackMetadata.fromAlbumTrack(album, album.tracks.first);
    expect((m.album, m.trackNumber, m.rawTitle), ('Disco', 1, 'A - Uno (Audio)'));
    expect(album.tracks.last.videoId, isNull);
  });

  test('server URL normalization and settings parsing', () {
    expect(HttpLpApi.normalizeBaseUrl(' 100.1.2.3:8787/ '), 'http://100.1.2.3:8787');
    expect(HttpLpApi.normalizeBaseUrl('https://pc.tail.ts.net'), 'https://pc.tail.ts.net');
    expect(AlbumPrompt.parse('album'), AlbumPrompt.album);
    expect(AlbumPrompt.parse('nonsense'), AlbumPrompt.ask);
  });

  test('an edited song is still found by its original title', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final songs = SongsRepository(db, PlaylistsRepository(db));
    final s = await songs.insert(
      SongsCompanion.insert(
        title: 'Moonlight',
        artist: 'Sfera Ebbasta',
        filePath: 'songs/a.m4a',
        album: const Value('PUROSANGUE'),
        sourceTitle: const Value('Sfera Ebbasta - Moonlight (Official Audio)'),
      ),
    );
    expect(searchLocal(await songs.watchAll().first, 'purosangue'), hasLength(1));

    await songs.updateInfo(s.id, title: 'Luna', artist: 'Sfera', album: null);
    final all = await songs.watchAll().first;
    expect(all.single.title, 'Luna');
    expect(all.single.sourceTitle, 'Sfera Ebbasta - Moonlight (Official Audio)');
    expect(searchLocal(all, 'luna'), hasLength(1));
    expect(searchLocal(all, 'moonlight'), hasLength(1));
    expect(searchLocal(all, 'official audio'), hasLength(1));
    await db.close();
  });

  test('renaming the album back puts the song in its album again', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final songs = SongsRepository(db, PlaylistsRepository(db));
    SongsCompanion track(String title, String file) => SongsCompanion.insert(
      title: title,
      artist: 'Sfera Ebbasta',
      filePath: file,
      album: const Value('Rockstar'),
      albumId: const Value('54852172'),
      albumArtist: const Value('Sfera Ebbasta'),
      coverPath: const Value('covers/rockstar.jpg'),
    );
    final a = await songs.insert(track('XNX', 'songs/a.m4a'));
    await songs.insert(track('Bancomat', 'songs/b.m4a'));

    await songs.updateInfo(a.id, title: 'XNX', artist: 'Sfera Ebbasta', album: 'Altro');
    var s = (await songs.getById(a.id))!;
    expect(s.albumId, isNull);

    await songs.updateInfo(a.id, title: 'XNX', artist: 'Sfera Ebbasta', album: 'rockstar');
    s = (await songs.getById(a.id))!;
    expect(s.albumId, '54852172');
    expect(s.albumArtist, 'Sfera Ebbasta');
    expect(s.coverPath, 'covers/rockstar.jpg');
    await db.close();
  });

  test('the version with a guest is another song', () {
    expect(
      sameTrack('Tran Tran', 'Sfera Ebbasta', 'Tran Tran', 'Sfera Ebbasta, Lary Over'),
      isTrue,
    );
    expect(
      sameTrack(
        'Tran Tran',
        'Sfera Ebbasta',
        'Tran Tran',
        'Sfera Ebbasta, Lary Over',
        creditsKnown: true,
      ),
      isFalse,
    );
    expect(
      sameTrack(
        'Cupido',
        'Sfera Ebbasta, Quavo, DrefGold',
        'cupido',
        'Sfera Ebbasta, DrefGold, Quavo',
        creditsKnown: true,
      ),
      isTrue,
    );
  });

  test('migration v1 → v4 keeps songs and playlists and adds the new columns', () async {
    final db = AppDatabase(
      NativeDatabase.memory(
        setup: (raw) {
          raw.execute(_v1Songs);
          raw.execute(
            'CREATE TABLE playlists (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
            'name TEXT NOT NULL, created_at INTEGER NOT NULL DEFAULT 0, '
            'updated_at INTEGER NOT NULL DEFAULT 0)',
          );
          raw.execute("INSERT INTO playlists (name) VALUES ('Mix')");
          raw.execute(
            "INSERT INTO songs (title, artist, file_path) VALUES ('Vecchio', 'A', 'songs/v.m4a')",
          );
          raw.userVersion = 1;
        },
      ),
    );
    final song = (await db.select(db.songs).get()).single;
    expect(song.title, 'Vecchio');
    expect(song.album, isNull);
    expect(song.sourceTitle, isNull);
    final playlist = (await db.select(db.playlists).get()).single;
    expect(playlist.name, 'Mix');
    expect(playlist.coverPath, isNull);
    expect(playlist.uid, hasLength(20));
    expect(song.updatedAt, isNull);
    expect(song.creditsResolved, isFalse);
    expect(await db.select(db.syncTombstones).get(), isEmpty);
    await db.close();
  });

  test('a song already credited to a guest keeps its credits known', () async {
    // Songs downloaded before the flag existed: one artist means the
    // guests may simply be unknown, several means the catalog gave them.
    final db = AppDatabase(
      NativeDatabase.memory(
        setup: (raw) {
          raw.execute(_v1Songs);
          raw.execute(
            'CREATE TABLE playlists (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
            'name TEXT NOT NULL, created_at INTEGER NOT NULL DEFAULT 0, '
            'updated_at INTEGER NOT NULL DEFAULT 0)',
          );
          raw.execute(
            'INSERT INTO songs (title, artist, file_path) VALUES '
            "('Bancomat', 'Sfera Ebbasta, Tinie Tempah', 'songs/a.m4a'), "
            "('Tran Tran', 'Sfera Ebbasta', 'songs/b.m4a')",
          );
          raw.userVersion = 1;
        },
      ),
    );
    expect(
      {for (final s in await db.select(db.songs).get()) s.title: s.creditsResolved},
      {'Bancomat': true, 'Tran Tran': false},
    );
    await db.close();
  });
}
