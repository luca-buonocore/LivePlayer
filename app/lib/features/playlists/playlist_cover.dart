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

/// The playlist picture, or the LivePlayer mark (red) when none was chosen.
class PlaylistCover extends ConsumerWidget {
  const PlaylistCover({
    super.key,
    required this.playlist,
    required this.size,
    this.radius = LpRadius.image,
  });

  final Playlist playlist;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final placeholder = Container(
      width: size,
      height: size,
      color: LpColors.surfaceHigh,
      alignment: Alignment.center,
      child: LpLogo(size: size * 0.5),
    );
    final cover = playlist.coverPath;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: cover == null
          ? placeholder
          : Image.file(
              File(ref.watch(appPathsProvider).absolute(cover)),
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
              errorBuilder: (_, _, _) => placeholder,
            ),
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
