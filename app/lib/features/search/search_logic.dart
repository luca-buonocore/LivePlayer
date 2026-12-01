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

/// Identity of a song for duplicate detection: same title and same artist,
/// ignoring case, accents and extra spaces.
String songIdentity(String title, String artist) =>
    '${normalizeForSearch(title)}|${normalizeForSearch(artist)}';

/// Songs already in the library (or on the way), to skip copies: a song is
/// the same as one we have if title and artist match and they are on the
/// same album, or one of the two has no album (a single). "Cupido" from
/// "SIRIO" is not "Cupido" from "SIRIO (Concertos)": another recording.
class SongIdentities {
  final _albums = <String, Set<String?>>{};

  void add(String title, String artist, String? album) => _albums
      .putIfAbsent(songIdentity(title, artist), () => {})
      .add(album == null ? null : normalizeForSearch(album));

  bool contains(String title, String artist, String? album) {
    final albums = _albums[songIdentity(title, artist)];
    if (albums == null) return false;
    return album == null || albums.contains(null) || albums.contains(normalizeForSearch(album));
  }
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
