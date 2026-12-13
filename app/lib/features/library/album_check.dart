import 'package:flutter/foundation.dart';

import '../../data/db/database.dart';
import '../../data/remote/remote_models.dart';
import '../search/search_logic.dart';
import 'library_logic.dart';

/// What can be wrong with a downloaded album.
enum AlbumIssueKind {
  /// A track of the tracklist is not in the library.
  missing,

  /// The same track twice in the album.
  duplicate,

  /// A song on the album that the tracklist does not have (often a song of
  /// another album with the same title, put here by mistake).
  notInTracklist,

  /// The song is the right one but with another track number.
  wrongNumber,

  /// Much longer or shorter than the track: probably another version
  /// (a video with an intro, a live, a remix).
  wrongLength,

  /// The audio file is gone.
  noAudio,

  /// The album has no cover on this device.
  noCover,
}

/// One thing to fix in an album.
@immutable
class AlbumIssue {
  const AlbumIssue(this.kind, {this.song, this.track, this.keep});

  final AlbumIssueKind kind;

  /// The song as it shows in this album (its album fields applied).
  final Song? song;

  /// The track of the tracklist it is about.
  final AlbumTrack? track;

  /// [AlbumIssueKind.duplicate]: the copy that stays.
  final Song? keep;

  /// Fixed by "Sistema tutto": what never loses anything of the user's.
  /// Taking a song out of the album or swapping its version is asked one
  /// by one.
  bool get safe => switch (kind) {
    AlbumIssueKind.missing ||
    AlbumIssueKind.duplicate ||
    AlbumIssueKind.wrongNumber ||
    AlbumIssueKind.noAudio ||
    AlbumIssueKind.noCover => true,
    AlbumIssueKind.notInTracklist || AlbumIssueKind.wrongLength => false,
  };
}

/// Songs this much longer or shorter than their track are another version.
const wrongLengthSec = sameSongDurationToleranceSec;

/// The problems of [album]. [catalog]: its tracklist (null for an album
/// that is not from the catalog: only what the library alone tells).
/// [hasAudio] and [hasCover] say whether the files are on the device;
/// [lengthMs] how long the audio file really is (the library keeps the
/// length of the track the song was downloaded for, not of the file).
List<AlbumIssue> findAlbumIssues(
  AlbumGroup album,
  AlbumInfo? catalog, {
  required bool Function(Song song) hasAudio,
  required bool Function(Song song) hasCover,
  int? Function(Song song)? lengthMs,
}) {
  int? seconds(Song s) {
    final ms = lengthMs?.call(s) ?? s.durationMs;
    return ms == null ? null : (ms / 1000).round();
  }

  final issues = <AlbumIssue>[];
  final songs = album.songs;

  if (catalog == null) {
    issues.addAll(_duplicatesByName(songs));
  } else {
    issues.addAll(_againstTracklist(songs, catalog, seconds));
  }

  for (final s in songs) {
    if (!hasAudio(s)) issues.add(AlbumIssue(AlbumIssueKind.noAudio, song: s));
  }
  if (songs.isNotEmpty && !songs.any(hasCover)) {
    issues.add(const AlbumIssue(AlbumIssueKind.noCover));
  }
  issues.sort((a, b) {
    final k = a.kind.index - b.kind.index;
    if (k != 0) return k;
    return (a.track?.trackNumber ?? a.song?.trackNumber ?? 0) -
        (b.track?.trackNumber ?? b.song?.trackNumber ?? 0);
  });
  return issues;
}

typedef _Seconds = int? Function(Song song);

bool _sameName(Song s, AlbumTrack t) =>
    (s.youtubeId != null && s.youtubeId == t.videoId) ||
    sameTrack(
      s.title,
      s.artist,
      t.title,
      t.artist,
      creditsKnown: t.creditsResolved && s.creditsResolved,
    );

List<AlbumIssue> _againstTracklist(List<Song> songs, AlbumInfo catalog, _Seconds seconds) {
  // How far a song is from a track in length (unknown: as if equal).
  int gap(Song s, AlbumTrack t) {
    final a = seconds(s), b = t.durationSec;
    return a == null || b == null ? 0 : (a - b).abs();
  }

  final tracks = catalog.tracks;
  final byTrack = <int, List<Song>>{for (var i = 0; i < tracks.length; i++) i: []};
  final unmatched = <Song>[];

  // Each song goes to its track: the one with its name and number first,
  // then the free one with its name nearest in length (an album can have
  // two "Interlude").
  final pending = <Song>[];
  for (final s in songs) {
    final exact = [
      for (var i = 0; i < tracks.length; i++)
        if (_sameName(s, tracks[i]) && tracks[i].trackNumber == s.trackNumber) i,
    ];
    if (exact.isNotEmpty) {
      byTrack[exact.first]!.add(s);
    } else {
      pending.add(s);
    }
  }
  for (final s in pending) {
    final named = [
      for (var i = 0; i < tracks.length; i++)
        if (_sameName(s, tracks[i])) i,
    ];
    if (named.isEmpty) {
      unmatched.add(s);
      continue;
    }
    named.sort((a, b) {
      final free = (byTrack[a]!.isEmpty ? 0 : 1) - (byTrack[b]!.isEmpty ? 0 : 1);
      return free != 0 ? free : gap(s, tracks[a]) - gap(s, tracks[b]);
    });
    byTrack[named.first]!.add(s);
  }

  final issues = <AlbumIssue>[];
  for (var i = 0; i < tracks.length; i++) {
    final t = tracks[i];
    final mine = byTrack[i]!;
    if (mine.isEmpty) {
      issues.add(AlbumIssue(AlbumIssueKind.missing, track: t));
      continue;
    }
    // The copy that stays: the right length, then the right number.
    final ranked = [...mine]
      ..sort((a, b) {
        final g = gap(a, t) - gap(b, t);
        if (g != 0) return g;
        return (a.trackNumber == t.trackNumber ? 0 : 1) - (b.trackNumber == t.trackNumber ? 0 : 1);
      });
    final keep = ranked.first;
    for (final extra in ranked.skip(1)) {
      issues.add(AlbumIssue(AlbumIssueKind.duplicate, song: extra, track: t, keep: keep));
    }
    if (gap(keep, t) > wrongLengthSec) {
      issues.add(AlbumIssue(AlbumIssueKind.wrongLength, song: keep, track: t));
    } else if (t.trackNumber != null && keep.trackNumber != t.trackNumber) {
      issues.add(AlbumIssue(AlbumIssueKind.wrongNumber, song: keep, track: t));
    }
  }
  for (final s in unmatched) {
    issues.add(AlbumIssue(AlbumIssueKind.notInTracklist, song: s));
  }
  return issues;
}

/// Without a tracklist: the same song twice (same title, artist and length).
List<AlbumIssue> _duplicatesByName(List<Song> songs) {
  final issues = <AlbumIssue>[];
  final kept = <Song>[];
  for (final s in songs) {
    final key = songKey(s);
    final first = kept.where((k) => songKey(k).sameSongAs(key)).firstOrNull;
    if (first == null) {
      kept.add(s);
    } else {
      issues.add(AlbumIssue(AlbumIssueKind.duplicate, song: s, keep: first));
    }
  }
  return issues;
}
