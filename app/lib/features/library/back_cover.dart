import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import '../search/search_logic.dart' show normalizeForSearch;
import '../settings/settings.dart' show apiProvider;

/// An album, to find the back of its sleeve.
typedef BackCoverKey = ({String artist, String title});

/// A back not found: asked again after this long (someone may scan it).
const _retryMissing = Duration(days: 2);

/// The picture of the back of a vinyl edition of the album (from the
/// server, kept in covers/), or null: no such picture, or no server. The
/// sleeve then gets a back drawn by the app ([GeneratedSleeveBack]).
final backCoverProvider = FutureProvider.family<File?, BackCoverKey>((ref, key) async {
  final paths = ref.read(appPathsProvider);
  final id = sha1
      // v4: not the photos of Discogs (blurred) that v3 kept.
      .convert(utf8.encode('v4|${normalizeForSearch(key.artist)}|${normalizeForSearch(key.title)}'))
      .toString()
      .substring(0, 16);
  final picture = File(paths.absolute('covers/back_$id.jpg'));
  final missing = File(paths.absolute('covers/back_$id.none'));
  if (await picture.exists() && await picture.length() > 0) return picture;
  if (await missing.exists() &&
      DateTime.now().difference(await missing.lastModified()) < _retryMissing) {
    return null;
  }
  try {
    final api = ref.read(apiProvider);
    final url = await api.backCover(key.artist, key.title);
    if (url == null) {
      await missing.create(recursive: true);
      await missing.setLastModified(DateTime.now());
      return null;
    }
    final part = File('${picture.path}.part');
    await part.parent.create(recursive: true);
    await api.downloadImage(url, part);
    await part.rename(picture.path);
    return picture;
  } on Exception {
    return null; // offline: the drawn back for now, the picture next time
  }
});
