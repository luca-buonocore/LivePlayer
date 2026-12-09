import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/features/library/library_logic.dart';

Song song(
  int id,
  String title, {
  String artist = 'Sfera Ebbasta',
  String? album,
  String? albumId,
  int? year,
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
  year: year,
);

void main() {
  final library = [
    song(
      1,
      'CHIEF KEEF (feat. Sfera Ebbasta)',
      artist: 'Rvssian',
      album: 'CHIEF KEEF (feat. Sfera Ebbasta)',
      albumId: '1',
    ),
    song(
      2,
      "L'Anticristo",
      artist: 'Kid Yugi',
      album: 'I Nomi del Diavolo',
      albumId: '2',
      year: 2023,
      minute: 1,
    ),
    song(3, 'Digos', artist: 'SHIVA', minute: 2),
    song(4, 'Famoso', album: 'Famoso', albumId: '3', year: 2020, minute: 3),
    song(5, 'Bottiglie Privè', album: 'Famoso', albumId: '3', year: 2020, minute: 4),
    song(6, 'Moonlight (Official Audio)', album: 'Moonlight - Single', albumId: '4', minute: 5),
  ];

  test('singles: only the songs without an album', () {
    final parts = LibraryParts(library);
    expect([for (final s in parts.singles) s.id], [3]);
    // An album of one song is an album.
    expect(parts.albums.length, 4);
  });

  test('albums sorted by name, artist, year, recent', () {
    final albums = [
      for (final a in LibraryParts(library).albums)
        if (a.songs.length > 1 || a.name == 'I Nomi del Diavolo') a,
    ];
    List<String> names(AlbumSort s) => [for (final a in sortAlbums(albums, s)) a.name];
    expect(names(AlbumSort.name), ['Famoso', 'I Nomi del Diavolo']);
    expect(names(AlbumSort.artist), ['I Nomi del Diavolo', 'Famoso']);
    expect(names(AlbumSort.year), ['I Nomi del Diavolo', 'Famoso']);
    expect(names(AlbumSort.recent), ['Famoso', 'I Nomi del Diavolo']);
  });
}
