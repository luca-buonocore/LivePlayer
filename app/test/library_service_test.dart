import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/library_service.dart';
import 'package:liveplayer/data/repositories/playlists_repository.dart';
import 'package:liveplayer/data/repositories/songs_repository.dart';

void main() {
  late Directory root;
  late AppDatabase db;
  late PlaylistsRepository playlists;
  late SongsRepository songs;
  late LibraryService service;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lp_library');
    final paths = AppPaths(root);
    await Directory('${root.path}/songs').create();
    await Directory('${root.path}/covers').create();
    db = AppDatabase(NativeDatabase.memory());
    playlists = PlaylistsRepository(db);
    songs = SongsRepository(db, playlists);
    service = LibraryService(paths, songs);
  });

  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });

  Future<Song> add(String title, String album, {String cover = 'covers/album_1.jpg'}) async {
    await File('${root.path}/songs/$title.m4a').writeAsBytes([1, 2, 3]);
    await File('${root.path}/$cover').writeAsBytes([4, 5, 6]);
    return songs.insert(
      SongsCompanion.insert(
        title: title,
        artist: 'Lazza',
        filePath: 'songs/$title.m4a',
        coverPath: Value(cover),
        album: Value(album),
        albumId: const Value('1'),
      ),
    );
  }

  test('a whole album is deleted in one go: songs, files, shared cover, playlists', () async {
    final a = await add('CENERE', 'SIRIO');
    final b = await add('MOLOTOV', 'SIRIO');
    final other = await add('ZONDA', 'J', cover: 'covers/album_2.jpg');
    final playlist = await playlists.create('Mix');
    await playlists.addSong(playlist, a.id);
    await playlists.addSong(playlist, other.id);

    await service.deleteSongs([a, b]);

    expect([for (final s in await songs.getAll()) s.title], ['ZONDA']);
    expect(File('${root.path}/songs/CENERE.m4a').existsSync(), isFalse);
    expect(File('${root.path}/songs/MOLOTOV.m4a').existsSync(), isFalse);
    expect(File('${root.path}/covers/album_1.jpg').existsSync(), isFalse);
    expect(File('${root.path}/covers/album_2.jpg').existsSync(), isTrue);
    expect([for (final e in await playlists.getEntries(playlist)) e.song.title], ['ZONDA']);
  });
}
