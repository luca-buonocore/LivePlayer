import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

/// A network image that is also kept on disk, so artist pictures and online
/// covers seen once still show up offline.
///
/// Files live in [directory] (set once at startup); when it is null (tests)
/// this is a plain network image.
@immutable
class DiskCachedImage extends ImageProvider<DiskCachedImage> {
  const DiskCachedImage(this.url);

  final String url;

  static Directory? directory;

  /// Shared client, so connections are reused between images.
  static final http.Client _client = http.Client();

  /// File name for [url]: FNV-1a 64-bit hash, stable across runs.
  static String fileNameFor(String url) {
    var hash = 0xcbf29ce484222325;
    for (final unit in url.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    // Ints are signed 64-bit: print the two 32-bit halves.
    String half(int v) => (v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
    return '${half(hash >> 32)}${half(hash)}.img';
  }

  @override
  Future<DiskCachedImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(DiskCachedImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1, debugLabel: url);

  /// Where it is kept, once seen.
  File? get file {
    final dir = directory;
    return dir == null ? null : File('${dir.path}/${fileNameFor(url)}');
  }

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final file = this.file;
    if (file != null && await file.exists()) {
      try {
        final bytes = await file.readAsBytes();
        return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
      } catch (_) {
        await file.delete().catchError((Object _) => file); // corrupt: fetch again
      }
    }
    final response = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw http.ClientException('HTTP ${response.statusCode}', Uri.parse(url));
    }
    final bytes = response.bodyBytes;
    final codec = await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    if (file != null) {
      // Only valid images get here (decoded above). Written in the background.
      final tmp = File('${file.path}.tmp');
      unawaited(
        tmp
            .writeAsBytes(bytes, flush: true)
            .then((t) => t.rename(file.path))
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
    return codec;
  }

  /// Keeps the cache under [maxBytes] by deleting the least recently
  /// written files.
  static Future<void> trim({int maxBytes = 150 * 1024 * 1024}) async {
    final dir = directory;
    if (dir == null || !await dir.exists()) return;
    try {
      final files = [
        for (final e in await dir.list().toList())
          if (e is File) (e, await e.stat()),
      ]..sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
      var total = 0;
      for (final (file, stat) in files) {
        total += stat.size;
        if (total > maxBytes) await file.delete();
      }
    } catch (e) {
      debugPrint('Image cache not trimmed: $e');
    }
  }

  @override
  bool operator ==(Object other) => other is DiskCachedImage && other.url == url;

  @override
  int get hashCode => url.hashCode;

  @override
  String toString() => 'DiskCachedImage("$url")';
}
