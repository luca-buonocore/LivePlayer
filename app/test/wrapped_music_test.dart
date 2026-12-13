import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/features/player/audio_engine.dart';
import 'package:liveplayer/features/wrapped/wrapped_music.dart';

/// The music of the recap: its own engine, the app's player paused and back.
void main() {
  late Directory root;
  late FakeAudioEngine main;
  late List<FakeAudioEngine> made;
  late WrappedMusic music;

  Song song(int id, {bool file = true}) {
    if (file) File('${root.path}/$id.m4a').writeAsStringSync('x');
    return Song(
      id: id,
      title: 'Brano $id',
      artist: 'X',
      filePath: '$id.m4a',
      durationMs: 180000,
      creditsResolved: false,
      addedAt: DateTime(2026),
    );
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lp_wrapped_music');
    main = FakeAudioEngine();
    made = [];
    music = WrappedMusic(
      createEngine: () {
        made.add(FakeAudioEngine());
        return made.last;
      },
      main: main,
      absolute: (p) => '${root.path}/$p',
      fadeOut: Duration.zero,
      fadeIn: Duration.zero,
    );
  });

  tearDown(() async {
    await music.close();
    await root.delete(recursive: true);
  });

  test('each page plays its song, the same one does not start again', () async {
    final a = song(1), b = song(2);
    await music.show([a]);
    await music.show([a, b]);
    await music.show([b]);
    expect(made, hasLength(1));
    expect(made.single.opened, ['${root.path}/1.m4a', '${root.path}/2.m4a']);
    expect(made.single.playing, isTrue);
    expect(made.single.volume, 1);
    expect(made.single.position, const Duration(minutes: 1)); // past the intro
  });

  test('a song without its file is skipped; with none the music goes on', () async {
    await music.show([null, song(1, file: false), song(2)]);
    expect(made.single.opened, ['${root.path}/2.m4a']);
    await music.show(const []);
    expect(made.single.playing, isTrue);
    expect(made.single.opened, hasLength(1));
  });

  test('the app music is paused and goes on where it was', () async {
    await main.open('mine.m4a', start: const Duration(seconds: 42), play: true);
    await music.show([song(1)]);
    expect(main.playing, isFalse);
    await music.close();
    expect(main.playing, isTrue);
    expect(main.position, const Duration(seconds: 42));
    expect(main.opened, ['mine.m4a']);
  });

  test('music that was paused stays paused, and with no files nothing is touched', () async {
    await music.show([song(1)]);
    await music.close();
    expect(main.playing, isFalse);

    await main.play();
    final silent = WrappedMusic(
      createEngine: () => fail('no engine needed'),
      main: main,
      absolute: (p) => '${root.path}/$p',
    );
    await silent.show([song(9, file: false)]);
    expect(main.playing, isTrue);
    await silent.close();
  });

  test('the app music started again during the recap is not played over', () async {
    await main.open('mine.m4a', play: true);
    await music.show([song(1)]);
    await main.play(); // from the headphones
    await Future<void>.delayed(Duration.zero);
    expect(made.single.playing, isFalse);
    await music.show([song(2)]);
    expect(made.single.playing, isFalse);
    expect(main.playing, isTrue);
  });

  test('muted stays muted on the next page', () async {
    await music.show([song(1)]);
    music.toggleMute();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(made.single.volume, 0);
    await music.show([song(2)]);
    expect(made.single.volume, 0);
    expect(made.single.playing, isTrue);
  });
}
