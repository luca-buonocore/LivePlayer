import '../../data/db/database.dart';

const _diacritics = {
  'à': 'a',
  'á': 'a',
  'â': 'a',
  'ä': 'a',
  'ã': 'a',
  'å': 'a',
  'è': 'e',
  'é': 'e',
  'ê': 'e',
  'ë': 'e',
  'ì': 'i',
  'í': 'i',
  'î': 'i',
  'ï': 'i',
  'ò': 'o',
  'ó': 'o',
  'ô': 'o',
  'ö': 'o',
  'õ': 'o',
  'ù': 'u',
  'ú': 'u',
  'û': 'u',
  'ü': 'u',
  'ñ': 'n',
  'ç': 'c',
  'ß': 'ss',
};

/// Lowercase, accent-insensitive, single-spaced form used for matching.
String normalizeForSearch(String input) {
  final buffer = StringBuffer();
  for (final rune in input.toLowerCase().runes) {
    final char = String.fromCharCode(rune);
    buffer.write(_diacritics[char] ?? char);
  }
  return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Every artist credited on a song: the catalog writes them as
/// "Lazza, Sfera Ebbasta" (the main artist first, then the featuring).
List<String> creditedArtists(String artist) => [
  for (final name in artist.split(','))
    if (name.trim().isNotEmpty) name.trim(),
];

/// The main artist of a song: the first one credited. "Lazza, Sfera Ebbasta"
/// is a song of Lazza, like "Lazza" before its featuring was known.
String mainArtistOf(String artist) => creditedArtists(artist).firstOrNull ?? artist.trim();

/// Identity of a song for duplicate detection: exactly the same title and the
/// same main artist, ignoring case, accents and extra spaces. "Cupido" and
/// "Cupido (RMX)" are two songs.
String songIdentity(String title, String artist) =>
    '${normalizeForSearch(title)}|${normalizeForSearch(mainArtistOf(artist))}';

/// Song identity for downloads and sync is title + artist. Album edition
/// identity is handled separately by [albumKey].
/// The same artists credited, in any order.
bool sameCredits(String a, String b) {
  Set<String> of(String s) => {for (final n in creditedArtists(s)) normalizeForSearch(n)};
  final x = of(a), y = of(b);
  return x.length == y.length && x.containsAll(y);
}

/// Whether two tracks are the same song. Title and main artist must match;
/// the featuring must match too only when the full credit list of both is
/// known ([creditsKnown]): the version with a guest is another recording,
/// but a track whose guests the catalog has not resolved is the same song
/// credited to fewer artists, not a second one.
bool sameTrack(
  String titleA,
  String artistA,
  String titleB,
  String artistB, {
  bool creditsKnown = false,
}) =>
    songIdentity(titleA, artistA) == songIdentity(titleB, artistB) &&
    (!creditsKnown || sameCredits(artistA, artistB));

class SongIdentities {
  final _songs = <String>{};

  void add(String title, String artist, String? _) => _songs.add(songIdentity(title, artist));

  bool contains(String title, String artist, String? _) =>
      _songs.contains(songIdentity(title, artist));
}

/// Instant offline search over the library. Every word of [query] must
/// appear in the title, artist, album or original YouTube title (so a
/// cleaned or edited title never hides a song). Title-prefix matches first.
List<Song> searchLocal(List<Song> songs, String query) {
  final q = normalizeForSearch(query);
  if (q.isEmpty) return const [];
  final words = q.split(' ');
  final scored = <(int, Song)>[];
  for (final song in songs) {
    final title = normalizeForSearch(song.title);
    final haystack = [
      title,
      normalizeForSearch(song.artist),
      if (song.album != null) normalizeForSearch(song.album!),
      if (song.sourceTitle != null) normalizeForSearch(song.sourceTitle!),
    ].join(' ');
    if (!words.every(haystack.contains)) continue;
    final score = title.startsWith(q) ? 0 : (title.contains(q) ? 1 : 2);
    scored.add((score, song));
  }
  scored.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, song) in scored) song];
}
