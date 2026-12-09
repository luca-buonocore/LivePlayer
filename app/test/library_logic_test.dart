import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/repositories/playlists_repository.dart';
import 'package:liveplayer/data/repositories/songs_repository.dart';
import 'package:liveplayer/features/library/library_logic.dart';

/// [minute] = when it was added. Album downloads arrive one track at a time,
/// so the last track is the newest.
Song song(
  int id,
  String title, {
  String artist = 'Sfera Ebbasta',
  String? album,
  String? albumId,
  int? track,
  int minute = 0,
}) => Song(
  id: id,
  title: title,
  artist: artist,
  filePath: 'songs/$id.m4a',
  addedAt: DateTime(2026, 12, 1, 10, minute),
  creditsResolved: false,
  album: album,
  albumId: albumId,
  trackNumber: track,
);

void main() {
  final library = [
    song(1, 'Vecchia', artist: 'Queen', minute: 0),
    song(2, 'Purosangue', album: 'PUROSANGUE', albumId: '9', track: 1, minute: 1),
    song(3, '800 cv', album: 'PUROSANGUE', albumId: '9', track: 2, minute: 2),
    song(4, 'Moonlight', album: 'PUROSANGUE', albumId: '9', track: 7, minute: 3),
    song(5, 'Singola', artist: 'Anna', minute: 4),
  ];
  List<String> titles(List<Song> s) => [for (final x in s) x.title];

  test('recent: newest first, albums kept together in track order', () {
    expect(titles(sortSongs(library, SongSort.recent)), [
      'Singola',
      'Purosangue',
      '800 cv',
      'Moonlight',
      'Vecchia',
    ]);
  });

  test('title and artist sorting', () {
    expect(titles(sortSongs(library, SongSort.title)).first, '800 cv');
    expect(titles(sortSongs(library, SongSort.artist)), [
      'Singola', // Anna
      'Vecchia', // Queen
      'Purosangue',
      '800 cv',
      'Moonlight',
    ]);
  });

  test('albums are grouped by id, or by name and artist', () {
    final albums = groupAlbums([
      ...library,
      song(6, 'B', album: 'Mio disco', track: 2, minute: 5),
      song(7, 'A', album: 'mio  DISCO', minute: 6), // no track number: last
      song(8, 'C', album: 'Mio disco', artist: 'Altro', minute: 7),
    ]);
    expect(
      [for (final a in albums) '${a.name}/${a.artist}'],
      [
        'Mio disco/Altro', // same name, other artist: separate album
        'Mio disco/Sfera Ebbasta', // name from its first track
        'PUROSANGUE/Sfera Ebbasta',
      ],
    );
    expect(titles(albums[1].songs), ['B', 'A']);
    expect(titles(albums.last.songs), ['Purosangue', '800 cv', 'Moonlight']);
  });

  test('renaming the album detaches the song from the catalog album', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = SongsRepository(db, PlaylistsRepository(db));
    final s = await repo.insert(
      SongsCompanion.insert(
        title: 'X',
        artist: 'A',
        filePath: 'songs/x.m4a',
        album: const Value('Disco'),
        albumId: const Value('9'),
      ),
    );
    await repo.updateInfo(s.id, title: 'Y', artist: 'A', album: 'Disco');
    expect((await repo.getById(s.id))!.albumId, '9');
    await repo.updateInfo(s.id, title: 'Y', artist: 'A', album: 'Altro');
    expect((await repo.getById(s.id))!.albumId, isNull);
    await db.close();
  });

  test('songs without album are grouped as loose songs', () {
    final loose = looseSongs(library)!;
    expect(loose.isLoose, isTrue);
    expect(loose.name, 'Brani singoli');
    expect(titles(loose.songs), ['Singola', 'Vecchia']);
    expect(findAlbum(library, looseSongsKey)!.songs.length, 2);
    expect(findAlbum(library, 'id:9|name:purosangue')!.name, 'PUROSANGUE');
    expect(looseSongs(library.where((s) => s.album != null).toList()), isNull);
  });

  test('local album and artist search, exact album name first', () {
    final songs = [
      ...library,
      song(10, 'Equilibrio', album: 'Sfera Ebbasta', albumId: '1', track: 1),
    ];
    expect(
      [for (final a in searchLocalAlbums(songs, 'sfera ebbasta')) a.name],
      ['Sfera Ebbasta', 'PUROSANGUE'],
    );
    expect([for (final a in searchLocalAlbums(songs, 'puro')) a.name], ['PUROSANGUE']);
    expect([for (final a in searchLocalArtists(songs, 'sfera')) a.name], ['Sfera Ebbasta']);
    expect(searchLocalArtists(songs, 'sfera').single.songs.length, 4);
    expect([for (final a in groupArtists(songs)) a.name], ['Anna', 'Queen', 'Sfera Ebbasta']);
  });

  test('tracks are split into side A and side B like a record', () {
    expect([for (var i = 0; i < 5; i++) vinylSideCode(i, 5)], ['A1', 'A2', 'A3', 'B1', 'B2']);
    expect([for (var i = 0; i < 4; i++) vinylSideCode(i, 4)], ['A1', 'A2', 'B1', 'B2']);
    expect([for (var i = 0; i < 2; i++) vinylSideCode(i, 2)], ['A1', 'B1']);
    expect(vinylSideCode(0, 1), 'A1');
  });

  test('editions with another name are other albums', () {
    final albums = groupAlbums([
      song(1, 'A', album: 'Rockstar (International Version)', albumId: '1', track: 1),
      song(2, 'B', album: 'Rockstar', albumId: '1', track: 1, minute: 9),
      song(3, 'C', album: 'Rockstar (Popstar Edition)', albumId: '3', track: 1),
      song(4, 'D', artist: 'Lazza', album: 'SIRIO', albumId: '4', track: 1),
      song(5, 'D', artist: 'Lazza', album: 'SIRIO (Concertos)', albumId: '5', track: 1),
    ]);
    expect(albums, hasLength(5));
  });

  test('a song on two albums shows in both, with each album track number', () {
    final s = song(1, 'Brano 4', album: 'Rockstar (International Version)', albumId: '1', track: 5);
    final links = addAlbumLink(
      s,
      const AlbumLink(album: 'Rockstar', albumId: '1', trackNumber: 4),
    )!;
    final linked = s.copyWith(otherAlbums: Value(encodeAlbumLinks(links)));
    final albums = groupAlbums([
      linked,
      song(2, 'Brano 1', album: 'Rockstar', albumId: '1', track: 1),
    ]);
    expect(albums, hasLength(2));
    final rockstar = albums.firstWhere((a) => a.key == 'id:1|name:rockstar');
    expect([for (final s in rockstar.songs) s.trackNumber], [1, 4]);
    expect(
      albums
          .firstWhere((a) => a.key == 'id:1|name:rockstar (international version)')
          .songs
          .single
          .trackNumber,
      5,
    );
    // Already there: nothing to add.
    expect(addAlbumLink(linked, const AlbumLink(album: 'Rockstar', albumId: '1')), isNull);
    expect(addAlbumLink(linked, const AlbumLink(album: 'X', albumId: '1')), isNotNull);
  });

  test('a song played from its other album keeps that album when the library changes', () {
    final s = song(
      1,
      'Cupido',
      album: 'SIRIO',
      albumId: '7',
    ).copyWith(coverPath: const Value('a.jpg'));
    final linked = s.copyWith(
      otherAlbums: Value(
        encodeAlbumLinks([
          const AlbumLink(album: 'SIRIO (Concertos)', albumId: '8', coverPath: 'b.jpg'),
        ]),
      ),
    );
    final played = otherAlbumsOf(linked).single.applyTo(linked);
    final fresh = linked.copyWith(durationMs: const Value(1000));
    final kept = sameEdition(played, fresh);
    expect(kept.album, 'SIRIO (Concertos)');
    expect(kept.coverPath, 'b.jpg');
    expect(kept.durationMs, 1000);
    expect(sameEdition(linked, fresh).coverPath, 'a.jpg');
  });

  test('a featuring puts the song under each artist, never under the pair', () {
    final artists = groupArtists([
      song(1, 'A', artist: 'Lazza'),
      song(2, 'B', artist: 'Lazza, Sfera Ebbasta'),
    ]);
    expect([for (final a in artists) a.name], ['Lazza', 'Sfera Ebbasta']);
    expect(artists.first.songs, hasLength(2));
  });

  test('album artist: one name, never the featuring of the intro', () {
    AlbumGroup album(List<Song> songs) => groupAlbums(songs).single;
    expect(
      album([
        song(
          1,
          'Intro',
          artist: 'tha Supreme, Mara Sattei',
          album: '23 6451',
          albumId: '1',
          track: 1,
        ),
        song(2, 'B', artist: 'tha Supreme', album: '23 6451', albumId: '1', track: 2),
      ]).artist,
      'tha Supreme',
    );
    // A tie: the artist of the first track, alone.
    expect(
      album([
        song(1, 'A', artist: 'Drake, 21 Savage', album: 'Her Loss', albumId: '2', track: 1),
        song(2, 'B', artist: '21 Savage', album: 'Her Loss', albumId: '2', track: 2),
      ]).artist,
      'Drake',
    );
    // The catalog album artist most songs carry wins over a stray one.
    expect(
      album([
        song(
          1,
          'A',
          artist: 'Jul',
          album: 'R',
          albumId: '3',
          track: 1,
        ).copyWith(albumArtist: const Value('LJK')),
        song(
          2,
          'B',
          artist: 'Jul',
          album: 'R',
          albumId: '3',
          track: 2,
        ).copyWith(albumArtist: const Value('Jul')),
        song(
          3,
          'C',
          artist: 'Jul',
          album: 'R',
          albumId: '3',
          track: 3,
        ).copyWith(albumArtist: const Value('Jul')),
      ]).artist,
      'Jul',
    );
  });
}
