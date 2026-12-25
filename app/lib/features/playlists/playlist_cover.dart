import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/app_paths.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/lp_logo.dart';

/// The playlist picture. When none was chosen, the covers of its first four
/// albums (or the first one alone); the LivePlayer mark while it is empty.
class PlaylistCover extends ConsumerWidget {
  const PlaylistCover({super.key, required this.playlist, required this.size});

  final Playlist playlist;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mark = ColoredBox(
      color: LpColors.surfaceHigh,
      child: Center(child: LpLogo(size: size * 0.5)),
    );
    final pixels = MediaQuery.devicePixelRatioOf(context);
    // Decoded whole: a picture shrunk by its width first and then cut square
    // (a wide video frame) came out too short, and was blown up soft.
    Widget picture(String path, double side, {Widget? orElse}) => Image.file(
      File(ref.watch(appPathsProvider).absolute(path)),
      width: side,
      height: side,
      fit: BoxFit.cover,
      // Medium mixes in a smaller copy of the picture, and softens a large one.
      filterQuality: side * pixels >= 200 ? FilterQuality.high : FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => orElse ?? const ColoredBox(color: LpColors.surfaceHigh),
    );
    final cover = playlist.coverPath;
    final Widget child;
    if (cover != null) {
      child = picture(cover, size, orElse: mark);
    } else {
      final covers = ref.watch(playlistCoversProvider(playlist.id)).value ?? const [];
      child = switch (covers.length) {
        0 => mark,
        < 4 => picture(covers.first, size, orElse: mark),
        _ => Column(
          children: [
            for (final row in [covers.sublist(0, 2), covers.sublist(2, 4)])
              Expanded(
                child: Row(children: [for (final c in row) Expanded(child: picture(c, size / 2))]),
              ),
          ],
        ),
      };
    }
    return SizedBox.square(
      dimension: size,
      child: ClipRect(child: child),
    );
  }
}

/// Lets the user pick an image and makes it the playlist picture.
/// The image is copied into the app (the original can be deleted).
Future<void> pickPlaylistCover(BuildContext context, WidgetRef ref, Playlist playlist) async {
  final List<PlatformFile> files;
  try {
    files = await FilePicker.pickFiles(dialogTitle: 'Foto della playlist', type: FileType.image);
  } catch (e) {
    if (context.mounted) showSnack(context, 'Impossibile aprire le foto: $e');
    return;
  }
  final source = files.firstOrNull?.path;
  if (source == null) return;

  final paths = ref.read(appPathsProvider);
  final ext = p.extension(source).toLowerCase();
  // A new name every time: Flutter caches images by path.
  final name =
      'playlist_${playlist.id}_${DateTime.now().millisecondsSinceEpoch}'
      '${ext.isEmpty ? '.jpg' : ext}';
  final relative = AppPaths.relative(AppPaths.coversDir, name);
  try {
    await File(source).copy(paths.absolute(relative));
  } catch (e) {
    if (context.mounted) showSnack(context, 'Impossibile copiare la foto: $e');
    return;
  }
  await ref.read(playlistsRepositoryProvider).setCover(playlist.id, relative);
  deleteCoverFile(ref, playlist.coverPath);
}

Future<void> removePlaylistCover(WidgetRef ref, Playlist playlist) async {
  await ref.read(playlistsRepositoryProvider).setCover(playlist.id, null);
  deleteCoverFile(ref, playlist.coverPath);
}

/// Deletes a playlist picture file; errors are ignored (it is only space).
void deleteCoverFile(WidgetRef ref, String? relative) {
  if (relative == null) return;
  File(ref.read(appPathsProvider).absolute(relative)).delete().ignore();
}
