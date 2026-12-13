import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/remote/remote_models.dart';
import 'package:liveplayer/features/library/album_check.dart';
import 'package:liveplayer/features/library/audio_length.dart';
import 'package:liveplayer/features/library/library_logic.dart';

Song _song(int id, String title, {int? track, int sec = 200, String? coverPath = 'covers/a.jpg'}) =>
    Song(
      id: id,
      title: title,
      artist: 'Artista',
      album: 'Disco',
      albumId: '500',
      trackNumber: track,
      durationMs: sec * 1000,
      filePath: 'songs/$id.m4a',
      coverPath: coverPath,
      creditsResolved: false,
      addedAt: DateTime(2026),
    );

AlbumTrack _track(int n, String title, {int sec = 200}) =>
    AlbumTrack(title: title, artist: 'Artista', trackNumber: n, durationSec: sec);

AlbumInfo _album(List<AlbumTrack> tracks) =>
    AlbumInfo(albumId: '500', name: 'Disco', artist: 'Artista', tracks: tracks);

List<AlbumIssue> _check(
  List<Song> songs,
  AlbumInfo? catalog, {
  Set<int> noAudio = const {},
  Map<int, int> lengths = const {},
}) => findAlbumIssues(
  groupAlbums(songs).single,
  catalog,
  hasAudio: (s) => !noAudio.contains(s.id),
  hasCover: (s) => s.coverPath != null,
  lengthMs: (s) => lengths[s.id],
);

String _describe(AlbumIssue i) => '${i.kind.name}:${i.song?.title ?? i.track?.title ?? ''}';

void main() {
  final tracks = _album([_track(1, 'Uno'), _track(2, 'Due'), _track(3, 'Tre')]);

  test('a complete album has nothing to fix', () {
    final songs = [_song(1, 'Uno', track: 1), _song(2, 'Due', track: 2), _song(3, 'Tre', track: 3)];
    expect(_check(songs, tracks), isEmpty);
  });

  test('missing tracks, duplicates, numbers, songs of another album', () {
    final songs = [
      _song(1, 'Uno', track: 1),
      _song(2, 'Uno', track: 1), // the same track twice
      _song(3, 'Tre', track: 2), // track 3, numbered 2
      _song(4, 'Altro', track: 4), // not on the album
    ];
    expect(_check(songs, tracks).map(_describe), [
      'missing:Due',
      'duplicate:Uno',
      'notInTracklist:Altro',
      'wrongNumber:Tre',
    ]);
  });

  test('the copy that stays is the one of the right length', () {
    final songs = [_song(1, 'Uno', track: 1, sec: 300), _song(2, 'Uno', track: 1)];
    final issues = _check(songs, _album([_track(1, 'Uno')]));
    expect(issues.single.kind, AlbumIssueKind.duplicate);
    expect(issues.single.song!.id, 1);
    expect(issues.single.keep!.id, 2);
  });

  test('another version: the file is much longer than the track', () {
    // The library keeps the track's length; the file says the truth.
    final songs = [_song(1, 'Uno', track: 1)];
    final album = _album([_track(1, 'Uno')]);
    expect(_check(songs, album, lengths: {1: 215000}), isEmpty); // 15 s more: fine
    final issues = _check(songs, album, lengths: {1: 260000});
    expect(issues.single.kind, AlbumIssueKind.wrongLength);
    expect(issues.single.safe, isFalse);
  });

  test('two tracks with the same title go to the track of their length', () {
    final album = _album([
      _track(1, 'Interlude', sec: 60),
      _track(2, 'Canzone'),
      _track(3, 'Interlude', sec: 95),
    ]);
    final songs = [
      _song(1, 'Interlude', track: 3, sec: 95),
      _song(2, 'Canzone', track: 2),
      _song(3, 'Interlude', sec: 60),
    ];
    // The one without a number takes the free Interlude: track 1.
    expect(_check(songs, album).map(_describe), ['wrongNumber:Interlude']);
  });

  test('files and cover', () {
    final songs = [
      _song(1, 'Uno', track: 1, coverPath: null),
      _song(2, 'Due', track: 2, coverPath: null),
      _song(3, 'Tre', track: 3, coverPath: null),
    ];
    expect(_check(songs, tracks, noAudio: {2}).map(_describe), ['noAudio:Due', 'noCover:']);
  });

  test('without a tracklist: only duplicates and files', () {
    final songs = [_song(1, 'Uno', track: 1), _song(2, 'Uno', track: 2), _song(3, 'Due', track: 3)];
    expect(_check(songs, null).map(_describe), ['duplicate:Uno']);
  });

  group('m4a length', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('lp_m4a'));
    tearDown(() => dir.delete(recursive: true));

    Uint8List box(String kind, List<int> body) {
      final b = BytesBuilder()
        ..add((ByteData(4)..setUint32(0, body.length + 8)).buffer.asUint8List())
        ..add(kind.codeUnits)
        ..add(body);
      return b.toBytes();
    }

    List<int> mvhd({required int version, required int timescale, required int duration}) {
      final d = ByteData(version == 1 ? 32 : 20);
      d.setUint8(0, version);
      if (version == 1) {
        d.setUint32(20, timescale);
        d.setUint64(24, duration);
      } else {
        d.setUint32(12, timescale);
        d.setUint32(16, duration);
      }
      return d.buffer.asUint8List();
    }

    Future<int?> lengthOf(List<int> bytes) async {
      final f = File('${dir.path}/a.m4a');
      await f.writeAsBytes(bytes);
      return m4aDurationMs(f);
    }

    test('reads the header, not the audio', () async {
      final file = [
        ...box('ftyp', 'M4A isomiso2'.codeUnits),
        ...box('free', List.filled(10, 0)),
        ...box('moov', [
          ...box('mvhd', mvhd(version: 0, timescale: 44100, duration: 44100 * 213)),
          ...box('trak', List.filled(20, 0)),
        ]),
        ...box('mdat', List.filled(100, 7)),
      ];
      expect(await lengthOf(file), 213000);
      final v1 = [
        ...box('ftyp', 'M4A '.codeUnits),
        ...box('moov', box('mvhd', mvhd(version: 1, timescale: 1000, duration: 95500))),
      ];
      expect(await lengthOf(v1), 95500);
    });

    test('not an m4a, or no length: unknown', () async {
      expect(await lengthOf(List.filled(64, 1)), isNull);
      expect(
        await lengthOf([
          ...box('ftyp', 'dash'.codeUnits),
          ...box('moov', box('mvhd', mvhd(version: 0, timescale: 1000, duration: 0))),
        ]),
        isNull,
      );
    });
  });
}
