import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/features/library/back_cover.dart';
import 'package:liveplayer/features/settings/settings.dart';
import 'package:liveplayer/providers.dart';

import 'fake_api.dart';

void main() {
  late Directory root;
  late FakeLpApi api;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lp_back');
    api = FakeLpApi();
  });

  tearDown(() => root.delete(recursive: true));

  ProviderContainer container() => ProviderContainer(
    overrides: [
      appPathsProvider.overrideWithValue(AppPaths(root)),
      apiProvider.overrideWithValue(api),
    ],
  );

  const floyd = (artist: 'Pink Floyd', title: 'The Dark Side of the Moon');

  test('the photo of the back is downloaded once and kept', () async {
    api.backCovers['Pink Floyd|The Dark Side of the Moon'] = 'https://caa/back.jpg';
    final first = container();
    final file = await first.read(backCoverProvider(floyd).future);
    expect(file, isNotNull);
    expect(file!.existsSync(), isTrue);
    expect(api.imageCalls, 1);
    first.dispose();

    final again = container(); // the app opened again
    expect(await again.read(backCoverProvider(floyd).future), isNotNull);
    expect(api.imageCalls, 1);
    again.dispose();
  });

  test('no photo: null, and the server is not asked again at once', () async {
    final first = container();
    expect(await first.read(backCoverProvider(floyd).future), isNull);
    first.dispose();
    api.backCovers['Pink Floyd|The Dark Side of the Moon'] = 'https://caa/back.jpg';
    final again = container();
    expect(await again.read(backCoverProvider(floyd).future), isNull); // asked again in 14 days
    expect(api.imageCalls, 0);
    again.dispose();
  });

  test('server off: null, asked again next time', () async {
    api.imagesFail = true;
    api.backCovers['Pink Floyd|The Dark Side of the Moon'] = 'https://caa/back.jpg';
    final first = container();
    expect(await first.read(backCoverProvider(floyd).future), isNull);
    first.dispose();
    api.imagesFail = false;
    final again = container();
    expect(await again.read(backCoverProvider(floyd).future), isNotNull);
    again.dispose();
  });
}
