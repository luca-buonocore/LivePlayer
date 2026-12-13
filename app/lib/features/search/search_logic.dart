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

/// [_diacritics] by character code, for [normalizeForSearch].
final _foldedCodes = {for (final e in _diacritics.entries) e.key.codeUnitAt(0): e.value};

/// Lowercase, accent-insensitive, single-spaced form used for matching.
///
/// Called for every song of the library each time a batch of downloads or
/// a sync decides what is already here: one pass over the characters, no
/// regular expression.
String normalizeForSearch(String input) {
  final buffer = StringBuffer();
  var pendingSpace = false;
  for (final rune in input.toLowerCase().runes) {
    // Unicode white space (as \s): ASCII, NBSP, the U+2000 block...
    if (rune == 0x20 ||
        (rune >= 0x09 && rune <= 0x0D) ||
        rune == 0xA0 ||
        rune == 0x1680 ||
        (rune >= 0x2000 && rune <= 0x200A) ||
        rune == 0x2028 ||
        rune == 0x2029 ||
        rune == 0x202F ||
        rune == 0x205F ||
        rune == 0x3000 ||
        rune == 0xFEFF) {
      pendingSpace = buffer.isNotEmpty;
      continue;
    }
    if (pendingSpace) {
      buffer.write(' ');
      pendingSpace = false;
    }
    final folded = _foldedCodes[rune];
    if (folded != null) {
      buffer.write(folded);
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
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

final _featInBrackets = RegExp(
  r'\s*[(\[]\s*(?:feat\.?|ft\.?|featuring)\s+([^)\]]*)[)\]]',
  caseSensitive: false,
);
final _featBare = RegExp(
  r'\s+(?:feat\.?|ft\.?|featuring)\s+(.*?)(?=\s*[(\[]|\s+[-–—]\s+|$)',
  caseSensitive: false,
);
final _guestSeparators = RegExp(r'\s*(?:,|&|\s+e\s+|\s+x\s+|\s+and\s+)\s*', caseSensitive: false);

/// [title] without its featuring, and the guests it names: YouTube uploads
/// and some catalog entries write "Bad Bad Bad feat. Geolier" or "Bad Bad
/// Bad (feat. Geolier)" for the track the album calls "Bad Bad Bad" by
/// "SHIVA, Geolier". Anything else in the title stays: "Cupido (feat.
/// Tedua) (RMX)" is "Cupido (RMX)".
({String title, List<String> guests}) splitFeaturing(String title) {
  final lower = title.toLowerCase();
  if (!lower.contains('feat') && !lower.contains('ft')) return (title: title, guests: const []);
  final guests = <String>[];
  void collect(Match m) {
    for (final name in (m.group(1) ?? '').split(_guestSeparators)) {
      if (name.trim().isNotEmpty) guests.add(name.trim());
    }
  }

  var rest = title.replaceAllMapped(_featInBrackets, (m) {
    collect(m);
    return '';
  });
  rest = rest.replaceAllMapped(_featBare, (m) {
    collect(m);
    return '';
  });
  rest = rest.trim();
  // Never down to nothing ("Feat. X" as a whole title).
  if (rest.isEmpty) return (title: title, guests: const []);
  return (title: rest, guests: guests);
}

/// Identity of a song for duplicate detection: exactly the same title and the
/// same main artist, ignoring case, accents, extra spaces and a featuring
/// written in the title ([splitFeaturing]). "Cupido" and "Cupido (RMX)" are
/// two songs.
String songIdentity(String title, String artist) =>
    '${normalizeForSearch(splitFeaturing(title).title)}|${normalizeForSearch(mainArtistOf(artist))}';

/// Song identity for downloads and sync is title + artist. Album edition
/// identity is handled separately by [albumKey].
/// The same artists credited, in any order.
bool sameCredits(String a, String b) {
  Set<String> of(String s) => {for (final n in creditedArtists(s)) normalizeForSearch(n)};
  final x = of(a), y = of(b);
  return x.length == y.length && x.containsAll(y);
}

/// How far apart (in seconds) the lengths of two tracks with the same title
/// by the same artist, on two different albums, may be and still be one
/// song. The server takes a YouTube upload for an album track only within
/// 15 seconds of the catalog's length, and the same recording on two
/// editions has the same length within a second or two.
const sameSongDurationToleranceSec = 20;

/// A track as the duplicate check sees it: computed once per song, so a
/// library can be compared with a whole album or account quickly.
class TrackKey {
  TrackKey({
    required String title,
    required String artist,
    this.creditsResolved = false,
    this.durationSec,
    Iterable<String?> albumIds = const [],
  }) : identity = songIdentity(title, artist),
       credits = {
         for (final n in creditedArtists(artist)) normalizeForSearch(n),
         for (final n in splitFeaturing(title).guests) normalizeForSearch(n),
       },
       albumIds = {
         for (final id in albumIds)
           if (id != null && id.isNotEmpty) id,
       };

  /// Title and main artist ([songIdentity]).
  final String identity;

  /// Every artist credited, normalized.
  final Set<String> credits;

  /// Whether the catalog gave every guest of the track.
  final bool creditsResolved;
  final int? durationSec;

  /// The catalog albums the track is on (all of them for a library song).
  final Set<String> albumIds;

  /// The same song, see [sameTrack].
  bool sameSongAs(TrackKey other) {
    if (identity != other.identity) return false;
    if (creditsResolved && other.creditsResolved) {
      if (credits.length != other.credits.length || !credits.containsAll(other.credits)) {
        return false;
      }
    }
    // "Intro" of one album and "Intro" of the next one by the same artist:
    // two songs, told apart by their length. On the same album (or with an
    // album unknown) the title is enough.
    final a = durationSec, b = other.durationSec;
    if (a != null &&
        b != null &&
        albumIds.isNotEmpty &&
        other.albumIds.isNotEmpty &&
        !albumIds.any(other.albumIds.contains) &&
        (a - b).abs() > sameSongDurationToleranceSec) {
      return false;
    }
    return true;
  }
}

/// The values of a list of tracks by [TrackKey.identity]: finding the same
/// song looks only at the tracks with the same title and artist.
class TrackIndex<T> {
  final _byIdentity = <String, List<(TrackKey, T)>>{};

  void add(TrackKey key, T value) =>
      _byIdentity.putIfAbsent(key.identity, () => []).add((key, value));

  /// The first value added whose track is the same song as [key].
  T? find(TrackKey key) {
    for (final (k, v) in _byIdentity[key.identity] ?? const <Never>[]) {
      if (k.sameSongAs(key)) return v;
    }
    return null;
  }
}

/// Whether two tracks are the same song. Title and main artist must match;
/// the featuring must match too only when the full credit list of both is
/// known ([creditsKnown]): the version with a guest is another recording,
/// but a track whose guests the catalog has not resolved is the same song
/// credited to fewer artists, not a second one. Two tracks on different
/// albums ([albumIdsA], [albumIdsB]) whose lengths are more than
/// [sameSongDurationToleranceSec] apart are two songs with the same title
/// ("Intro").
bool sameTrack(
  String titleA,
  String artistA,
  String titleB,
  String artistB, {
  bool creditsKnown = false,
  int? durationSecA,
  int? durationSecB,
  Iterable<String?> albumIdsA = const [],
  Iterable<String?> albumIdsB = const [],
}) =>
    TrackKey(
      title: titleA,
      artist: artistA,
      creditsResolved: creditsKnown,
      durationSec: durationSecA,
      albumIds: albumIdsA,
    ).sameSongAs(
      TrackKey(
        title: titleB,
        artist: artistB,
        creditsResolved: creditsKnown,
        durationSec: durationSecB,
        albumIds: albumIdsB,
      ),
    );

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
