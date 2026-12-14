import 'package:flutter/foundation.dart';

import '../../data/db/database.dart';
import '../search/search_logic.dart';

/// A song in the recap: how many times and how long it was listened to.
@immutable
class WrappedSong {
  const WrappedSong({
    required this.title,
    required this.artist,
    required this.song,
    required this.plays,
    required this.ms,
  });

  final String title;
  final String artist;

  /// The song in the library, if still there (for the cover).
  final Song? song;
  final int plays;
  final int ms;
}

@immutable
class WrappedArtist {
  const WrappedArtist({required this.name, required this.ms, required this.plays, this.song});
  final String name;
  final int ms;
  final int plays;

  /// Their most listened song still in the library (for a cover).
  final Song? song;
}

@immutable
class WrappedAlbum {
  const WrappedAlbum({
    required this.name,
    required this.artist,
    required this.ms,
    required this.plays,
    this.song,
  });
  final String name;
  final String artist;
  final int ms;
  final int plays;

  /// One of its songs still in the library (for the cover).
  final Song? song;
}

/// Everything the yearly recap shows.
@immutable
class WrappedStats {
  const WrappedStats({
    required this.year,
    required this.totalMs,
    required this.plays,
    required this.topSongs,
    required this.topArtists,
    required this.topAlbums,
    required this.busiestMonth,
    required this.busiestMonthMs,
    this.monthMs = const [],
    this.hourMs = const [],
    required this.recordDay,
    required this.recordDayMs,
    required this.songCount,
    required this.artistCount,
    this.artistNames = const [],
    required this.discovered,
    this.newSongs = const [],
    required this.partial,
  });

  final int year;
  final int totalMs;
  final int plays;
  final List<WrappedSong> topSongs;
  final List<WrappedArtist> topArtists;
  final List<WrappedAlbum> topAlbums;

  /// 1 to 12.
  final int busiestMonth;
  final int busiestMonthMs;

  /// Time listened in each month, January first (12 values).
  final List<int> monthMs;

  /// Time listened in each hour of the day, midnight first (24 values).
  final List<int> hourMs;
  final DateTime recordDay;
  final int recordDayMs;

  /// Different songs and artists listened to.
  final int songCount;
  final int artistCount;

  /// The artists listened to, the most listened first (at most 150).
  final List<String> artistNames;

  /// Songs added to the library this year and listened to.
  final int discovered;

  /// The most played of them (for their covers).
  final List<WrappedSong> newSongs;

  /// The year is not over: the recap so far.
  final bool partial;

  int get minutes => totalMs ~/ 60000;
}

const _top = 5;

final _label = RegExp(
  r'^(?:warner music|sony music|universal music|emi)\b|\b(?:records|recordings)$',
  caseSensitive: false,
);

/// The main artist of a listen. Old songs put on YouTube by the label have
/// its name there, and the artist in the title ("883 - Come mai").
String _artistOf(Play p) {
  final main = mainArtistOf(p.artist);
  final dash = p.title.indexOf(' - ');
  return dash > 0 && _label.hasMatch(main) ? p.title.substring(0, dash).trim() : main;
}

/// The recap of [year] from its [plays]; null when nothing was listened to.
/// [library] gives covers and tells which songs are new this year. Songs are
/// ranked by how many times they were played, artists and albums by time.
WrappedStats? computeWrapped(
  List<Play> plays,
  int year, {
  required List<Song> library,
  DateTime? now,
}) {
  final ofYear = plays.where((p) => p.playedAt.year == year).toList();
  if (ofYear.isEmpty) return null;
  final byId = {for (final s in library) s.id: s};
  // When the played song is no longer in the library under that id (deleted
  // and downloaded again, moved to another edition), a song with the same
  // title and artist, or of the same album, still gives the cover.
  final byName = <String, Song>{};
  final byAlbum = <String, Song>{};
  for (final s in library) {
    byName.putIfAbsent(songIdentity(s.title, s.artist), () => s);
    if (s.album case final album? when album.isNotEmpty && s.coverPath != null) {
      byAlbum.putIfAbsent(normalizeForSearch(album), () => s);
    }
  }
  Song? songOf(Play p) => byId[p.songId] ?? byName[songIdentity(p.title, p.artist)];

  // Songs: by library id, or by title and artist once deleted.
  String songKey(Play p) => p.songId != null && byId.containsKey(p.songId)
      ? 'id:${p.songId}'
      : 'name:${songIdentity(p.title, p.artist)}';
  final songs = <String, ({Play first, int plays, int ms})>{};
  final artists = <String, ({String name, int plays, int ms})>{};
  final albums = <String, ({String name, String artist, int plays, int ms, Song? song})>{};
  final months = List.filled(13, 0);
  final hours = List.filled(24, 0);
  final days = <DateTime, int>{};
  var total = 0;

  for (final p in ofYear) {
    total += p.listenedMs;
    final k = songKey(p);
    final s = songs[k];
    songs[k] = (first: s?.first ?? p, plays: (s?.plays ?? 0) + 1, ms: (s?.ms ?? 0) + p.listenedMs);

    // By main artist: a featuring does not make another artist.
    final main = _artistOf(p);
    final ak = normalizeForSearch(main);
    final a = artists[ak];
    artists[ak] = (
      name: a?.name ?? main,
      plays: (a?.plays ?? 0) + 1,
      ms: (a?.ms ?? 0) + p.listenedMs,
    );

    if (p.album case final album? when album.isNotEmpty) {
      final lk = normalizeForSearch('$album $main');
      final l = albums[lk];
      albums[lk] = (
        name: l?.name ?? album,
        artist: l?.artist ?? main,
        plays: (l?.plays ?? 0) + 1,
        ms: (l?.ms ?? 0) + p.listenedMs,
        song: l?.song ?? songOf(p) ?? byAlbum[normalizeForSearch(album)],
      );
    }

    months[p.playedAt.month] += p.listenedMs;
    hours[p.playedAt.hour] += p.listenedMs;
    final day = DateTime(p.playedAt.year, p.playedAt.month, p.playedAt.day);
    days[day] = (days[day] ?? 0) + p.listenedMs;
  }

  final topSongs =
      songs.values
          .map(
            (s) => WrappedSong(
              title: s.first.title,
              artist: s.first.artist,
              song: songOf(s.first),
              plays: s.plays,
              ms: s.ms,
            ),
          )
          .toList()
        ..sort((a, b) => b.plays != a.plays ? b.plays - a.plays : b.ms - a.ms);

  Song? coverOf(String artistKey) => topSongs
      .where((s) => s.song != null && normalizeForSearch(mainArtistOf(s.artist)) == artistKey)
      .firstOrNull
      ?.song;
  final byTime =
      artists.entries
          .map(
            (e) => WrappedArtist(
              name: e.value.name,
              ms: e.value.ms,
              plays: e.value.plays,
              song: coverOf(e.key),
            ),
          )
          .toList()
        ..sort((a, b) => b.ms - a.ms);
  final topAlbums =
      albums.values
          .map(
            (a) => WrappedAlbum(
              name: a.name,
              artist: a.artist,
              ms: a.ms,
              plays: a.plays,
              song: a.song,
            ),
          )
          .toList()
        ..sort((a, b) => b.ms - a.ms);

  var busiest = 1;
  for (var m = 2; m <= 12; m++) {
    if (months[m] > months[busiest]) busiest = m;
  }
  final record = days.entries.reduce((a, b) => b.value > a.value ? b : a);

  final heard = {for (final p in ofYear) p.songId};
  final fresh = {
    for (final s in library)
      if (s.addedAt.year == year && heard.contains(s.id)) s.id,
  };
  final newSongs = [
    for (final s in topSongs)
      if (s.song != null && fresh.contains(s.song!.id)) s,
  ];
  final today = now ?? DateTime.now();

  return WrappedStats(
    year: year,
    totalMs: total,
    plays: ofYear.length,
    topSongs: topSongs.take(_top).toList(),
    topArtists: byTime.take(_top).toList(),
    topAlbums: topAlbums.take(_top).toList(),
    busiestMonth: busiest,
    busiestMonthMs: months[busiest],
    monthMs: months.sublist(1),
    hourMs: hours,
    recordDay: record.key,
    recordDayMs: record.value,
    songCount: songs.length,
    artistCount: artists.length,
    artistNames: [for (final a in byTime.take(150)) a.name],
    discovered: fresh.length,
    newSongs: newSongs.take(_top).toList(),
    partial: year >= today.year,
  );
}

/// Italian month names, for the recap.
const monthNames = [
  '',
  'gennaio',
  'febbraio',
  'marzo',
  'aprile',
  'maggio',
  'giugno',
  'luglio',
  'agosto',
  'settembre',
  'ottobre',
  'novembre',
  'dicembre',
];
