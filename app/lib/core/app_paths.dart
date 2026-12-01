import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Resolves the app's storage root and converts between the *relative* paths
/// stored in the database and absolute paths on disk.
///
/// Paths in the database are ALWAYS relative (posix style, e.g.
/// `songs/abc.m4a`): on iOS the absolute container path changes between
/// reinstalls/updates, so absolute paths would break.
class AppPaths {
  AppPaths(this.root);

  /// Root folder for the database, audio files and covers.
  final Directory root;

  static const songsDir = 'songs';
  static const coversDir = 'covers';

  /// iOS: the Documents folder (persisted and kept across re-signing).
  /// Elsewhere: the app-private support folder, so we do not clutter the
  /// user's Documents on Windows.
  static Future<Directory> resolveRootDirectory() async {
    if (Platform.isIOS) return getApplicationDocumentsDirectory();
    return getApplicationSupportDirectory();
  }

  static Future<AppPaths> init() async {
    final paths = AppPaths(await resolveRootDirectory());
    await Directory(p.join(paths.root.path, songsDir)).create(recursive: true);
    await Directory(p.join(paths.root.path, coversDir)).create(recursive: true);
    return paths;
  }

  /// Absolute path for a relative path stored in the database.
  String absolute(String relative) =>
      p.joinAll([root.path, ...p.posix.split(relative)]);

  /// Relative (database) path for a file name inside [folder].
  static String relative(String folder, String fileName) =>
      p.posix.join(folder, fileName);
}
