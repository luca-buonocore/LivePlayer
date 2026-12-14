import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/remote/lp_api.dart';
import 'package:liveplayer/features/downloads/audio_repair.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_api.dart';

Uint8List _box(String kind, List<int> body) {
  final b = BytesBuilder()
    ..add((ByteData(4)..setUint32(0, 8 + body.length)).buffer.asUint8List())
    ..add(kind.codeUnits)
    ..add(body);
  return b.toBytes();
}

/// Like YouTube's audio: brand "dash", then fragments.
final fragmented = Uint8List.fromList([
  ..._box('ftyp', [...'dash'.codeUnits, 0, 0, 0, 0, ...'iso6'.codeUnits]),
  ..._box('moov', _box('mvex', List.filled(8, 0))),
  ..._box('moof', List.filled(16, 0)),
  ..._box('mdat', List.filled(64, 1)),
]);

/// A plain m4a: one moov index, one mdat.
final plain = Uint8List.fromList([
  ..._box('ftyp', [...'M4A '.codeUnits, 0, 0, 0, 0, ...'isom'.codeUnits]),
  ..._box('moov', _box('trak', List.filled(8, 0))),
  ..._box('mdat', List.filled(64, 1)),
]);

class _Server extends FakeLpApi {
  Uint8List sends = plain;

  @override
  Future<DownloadedAudio> downloadAudio(
    String videoId,
    File target, {
    ProgressCallback? onProgress,
  }) async {
    downloadCalls.add(videoId);
    if (failingVideos.contains(videoId)) {
      throw const ApiException(ApiErrorKind.unreachable, 'offline');
    }
    await target.writeAsBytes(sends);
    return DownloadedAudio(extension: 'm4a', bytes: sends.length);
  }
}

void main() {
  late Directory root;
  late AppPaths paths;
  late _Server server;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lp_repair');
    paths = AppPaths(root);
    await Directory('${root.path}/songs').create();
    server = _Server();
  });
  tearDown(() => root.delete(recursive: true));

  Future<Song> song(int id, Uint8List bytes, {String? youtubeId}) async {
    final rel = 'songs/yt_$id.m4a';
    await File(paths.absolute(rel)).writeAsBytes(bytes);
    return Song(
      id: id,
      youtubeId: youtubeId ?? 'v$id',
      title: 'Brano $id',
      artist: 'Artista',
      filePath: rel,
      addedAt: DateTime(2026),
      creditsResolved: false,
    );
  }

  test('recognises fragmented and plain m4a files', () async {
    final a = File('${root.path}/a.m4a')..writeAsBytesSync(fragmented);
    final b = File('${root.path}/b.m4a')..writeAsBytesSync(plain);
    final c = File('${root.path}/c.m4a')..writeAsBytesSync([1, 2, 3]);
    expect(await isFragmentedMp4(a), isTrue);
    expect(await isFragmentedMp4(b), isFalse);
    expect(await isFragmentedMp4(c), isFalse);
  });

  test('only the fragmented songs are downloaded again, in place', () async {
    final broken = await song(1, fragmented);
    final fine = await song(2, plain);
    final playing = await song(3, fragmented);

    final left = await AudioRepair(
      api: server,
      paths: paths,
      skip: (s) => s.id == playing.id,
    ).run([broken, fine, playing]);

    expect(server.downloadCalls, ['v1']);
    expect(await File(paths.absolute(broken.filePath)).readAsBytes(), plain);
    expect(left, 1); // the one playing, next time
    expect(root.listSync(recursive: true).where((f) => f.path.endsWith('.repair')), isEmpty);
  });

  test('stops, keeping the old file, while the server is not updated', () async {
    server.sends = fragmented;
    final a = await song(1, fragmented);
    final b = await song(2, fragmented);

    final left = await AudioRepair(api: server, paths: paths).run([a, b]);

    expect(server.downloadCalls, ['v1']);
    expect(left, greaterThan(0));
    expect(await File(paths.absolute(a.filePath)).readAsBytes(), fragmented);
  });

  test('offline: keeps the file and tries again later', () async {
    server.failingVideos.add('v1');
    final a = await song(1, fragmented);

    final left = await AudioRepair(api: server, paths: paths).run([a]);

    expect(left, 1);
    expect(await File(paths.absolute(a.filePath)).readAsBytes(), fragmented);
  });

  test('a song whose file is gone is downloaded again, once', () async {
    final gone = await song(1, plain);
    await File(paths.absolute(gone.filePath)).delete();
    final missing = MissingAudio(api: () => server, paths: paths);

    expect(await missing.isMissing(gone), isTrue);
    final both = await Future.wait([missing.restore(gone), missing.restore(gone)]);
    expect(both, [true, true]);
    expect(server.downloadCalls, ['v1']);
    expect(await File(paths.absolute(gone.filePath)).readAsBytes(), plain);
  });

  test('the check at start brings back the missing files', () async {
    final gone = await song(1, plain);
    final fine = await song(2, plain);
    await File(paths.absolute(gone.filePath)).delete();

    final left = await AudioRepair(
      api: server,
      paths: paths,
      missing: MissingAudio(api: () => server, paths: paths),
    ).run([gone, fine], onlyMissing: true);

    expect(left, 0);
    expect(server.downloadCalls, ['v1']);
    expect(await File(paths.absolute(gone.filePath)).exists(), isTrue);
  });

  test('offline: a missing file stays missing, nothing left behind', () async {
    server.failingVideos.add('v1');
    final gone = await song(1, plain);
    await File(paths.absolute(gone.filePath)).delete();

    expect(await MissingAudio(api: () => server, paths: paths).restore(gone), isFalse);
    expect(root.listSync(recursive: true).whereType<File>(), isEmpty);
  });

  group('wrong versions', () {
    final clean = Uint8List.fromList([...plain, 9]);
    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      server.replacements = {'v1': 'full1', 'v2': 'full2', 'other': 'full3'};
    });

    AudioReplacer replacer({bool Function(Song)? skip}) =>
        AudioReplacer(api: server, paths: paths, prefs: prefs, skip: skip);
    Future<Uint8List> audio(Song s) => File(paths.absolute(s.filePath)).readAsBytes();

    test('only the listed songs are replaced, in place, once', () async {
      final songs = [await song(1, clean), await song(2, clean), await song(3, clean)];
      await replacer().run(songs);
      expect(server.downloadCalls, ['full1', 'full2']);
      expect(await audio(songs[0]), plain);
      expect(await audio(songs[2]), clean);

      await replacer().run(songs);
      expect(server.downloadCalls, hasLength(2));
    });

    test('the one playing waits for the next time', () async {
      final a = await song(1, clean);
      await replacer(skip: (_) => true).run([a]);
      expect(await audio(a), clean);
      await replacer().run([a]);
      expect(await audio(a), plain);
    });

    test('offline: the old audio stays, tried again later', () async {
      server.failingVideos.add('full1');
      final a = await song(1, clean);
      await replacer().run([a]);
      expect(await audio(a), clean);
      expect(root.listSync(recursive: true).where((f) => f.path.endsWith('.replace')), isEmpty);
      server.failingVideos.clear();
      await replacer().run([a]);
      expect(await audio(a), plain);
    });
  });
}
