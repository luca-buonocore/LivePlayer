import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/remote/remote_models.dart';
import 'package:liveplayer/features/downloads/download_manager.dart';
import 'package:liveplayer/features/library/album_missing.dart';
import 'package:liveplayer/features/library/library_logic.dart';

Song _song(int id, String title, int track) => Song(
  id: id,
  title: title,
  artist: 'Artista',
  album: 'Disco',
  albumId: '500',
  trackNumber: track,
  durationMs: 200000,
  filePath: 'songs/$id.m4a',
  creditsResolved: false,
  addedAt: DateTime(2026),
);

AlbumTrack _track(int n, String title, {String? videoId}) =>
    AlbumTrack(title: title, artist: 'Artista', trackNumber: n, durationSec: 200, videoId: videoId);

AlbumInfo _album(List<AlbumTrack> tracks) =>
    AlbumInfo(albumId: '500', name: 'Disco', artist: 'Artista', tracks: tracks);

void main() {
  final songs = [_song(1, 'Uno', 1), _song(3, 'Tre', 3)];
  final album = groupAlbums(songs).single;
  final tracklist = _album([
    _track(1, 'Uno'),
    _track(2, 'Due'),
    _track(3, 'Tre'),
    _track(4, 'Quattro'),
  ]);

  String describe(List<MissingTrack> m) =>
      [for (final t in m) '${t.track.title}:${t.state.name}'].join(', ');

  test('without the YouTube lookup a missing track is only not downloaded', () {
    expect(describe(missingTracks(album, tracklist)), 'Due:notDownloaded, Quattro:notDownloaded');
  });

  test('a track YouTube does not have could not be recovered', () {
    final resolved = _album([
      _track(1, 'Uno', videoId: 'uno________'),
      _track(2, 'Due'), // not found
      _track(3, 'Tre', videoId: 'tre________'),
      _track(4, 'Quattro', videoId: 'quattro____'),
    ]);
    final missing = missingTracks(album, tracklist, resolved: resolved);
    expect(describe(missing), 'Due:unavailable, Quattro:notDownloaded');
    expect(missing.last.canDownload, isTrue);
  });

  test('a failed download could not be recovered; one on its way is coming', () {
    final resolved = _album([
      _track(1, 'Uno', videoId: 'uno________'),
      _track(2, 'Due', videoId: 'due________'),
      _track(3, 'Tre', videoId: 'tre________'),
      _track(4, 'Quattro', videoId: 'quattro____'),
    ]);
    final jobs = [
      DownloadJob(
        meta: TrackMetadata.fromAlbumTrack(resolved, resolved.tracks[1]),
        status: DownloadStatus.failed,
      ),
      DownloadJob(meta: TrackMetadata.fromAlbumTrack(resolved, resolved.tracks[3])),
    ];
    final missing = missingTracks(album, tracklist, resolved: resolved, jobs: jobs);
    expect(describe(missing), 'Due:unavailable, Quattro:coming');
    expect(missing.first.canDownload, isTrue); // "Riprova"
  });

  test('missing tracks go in their place among the songs', () {
    final missing = missingTracks(album, tracklist);
    final order = [
      for (final e in withMissingTracks(album.songs, missing))
        e is Song ? e.title : '(${(e as MissingTrack).track.title})',
    ];
    expect(order, ['Uno', '(Due)', 'Tre', '(Quattro)']);
  });
}
