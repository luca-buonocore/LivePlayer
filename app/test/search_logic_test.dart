import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/features/search/search_logic.dart';

Song song(int id, String title, String artist) => Song(
  id: id,
  title: title,
  artist: artist,
  filePath: 'songs/$id.m4a',
  creditsResolved: false,
  addedAt: DateTime(2026),
);

void main() {
  final library = [
    song(1, 'Perché no', 'Lùcio Battisti'),
    song(2, 'Emozioni', 'Lucio Battisti'),
    song(3, 'Bohemian Rhapsody', 'Queen'),
    song(4, 'Another One Bites the Dust', 'Queen'),
    song(5, 'One', 'U2'),
  ];

  List<int> ids(String q) => [for (final s in searchLocal(library, q)) s.id];

  test('normalization strips accents, case and extra spaces', () {
    expect(normalizeForSearch('  PERCHÉ   Lùcio '), 'perche lucio');
  });

  test('empty query returns nothing', () {
    expect(ids('   '), isEmpty);
  });

  test('matches title or artist, accent-insensitive', () {
    expect(ids('perche'), [1]);
    expect(ids('battisti'), unorderedEquals([1, 2]));
    expect(ids('LUCIO'), unorderedEquals([1, 2]));
  });

  test('all words must match across title and artist', () {
    expect(ids('queen dust'), [4]);
    expect(ids('queen u2'), isEmpty);
  });

  test('title prefix matches rank first', () {
    expect(ids('one'), [5, 4]);
  });

  test('same song: exactly the same title and the same main artist', () {
    expect(songIdentity('Cupido', 'Sfera Ebbasta'), songIdentity('CUPIDO', 'Sfera Ebbasta, Shiva'));
    expect(
      songIdentity('Cupido', 'Sfera Ebbasta') == songIdentity('Cupido (RMX)', 'Sfera Ebbasta'),
      isFalse,
    );
    expect(songIdentity('Cupido', 'Sfera Ebbasta') == songIdentity('Cupido', 'Shiva'), isFalse);
  });

  test('a featuring written in the title is the same song as the album track', () {
    // Downloaded alone from YouTube, then found on the album.
    expect(
      songIdentity('Bad Bad Bad feat. Geolier', 'SHIVA'),
      songIdentity('Bad Bad Bad', 'SHIVA, Geolier'),
    );
    expect(
      songIdentity('Bad Bad Bad (feat. Geolier)', 'SHIVA'),
      songIdentity('Bad Bad Bad', 'SHIVA'),
    );
    expect(
      songIdentity('Bad Bad Bad [ft. Geolier]', 'SHIVA'),
      songIdentity('Bad Bad Bad', 'SHIVA'),
    );
    expect(
      sameTrack('Bad Bad Bad feat. Geolier', 'SHIVA', 'Bad Bad Bad', 'SHIVA, Geolier'),
      isTrue,
    );
    // The guests of the title count as credits when both are known.
    expect(
      sameTrack(
        'Bad Bad Bad feat. Geolier',
        'SHIVA',
        'Bad Bad Bad',
        'SHIVA, Geolier',
        creditsKnown: true,
      ),
      isTrue,
    );
    expect(
      sameTrack(
        'Bancomat feat. Tinie Tempah',
        'Sfera Ebbasta',
        'Bancomat',
        'Sfera Ebbasta',
        creditsKnown: true,
      ),
      isFalse,
    );
    // Only the featuring goes: a remix stays another song.
    expect(splitFeaturing('Cupido (feat. Tedua) (RMX)').title, 'Cupido (RMX)');
    expect(splitFeaturing('Cupido feat. Tedua (RMX)').title, 'Cupido (RMX)');
    expect(splitFeaturing('Cupido feat. Tedua & Shiva').guests, ['Tedua', 'Shiva']);
    expect(splitFeaturing('Left Behind').title, 'Left Behind');
    expect(splitFeaturing('Soft').title, 'Soft');
  });
}
