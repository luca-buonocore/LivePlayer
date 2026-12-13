import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../data/remote/lp_api.dart';
import '../../data/remote/remote_models.dart';
import '../../widgets/dialogs.dart';
import '../settings/settings.dart';
import 'download_manager.dart';
import '../../widgets/disk_cached_image.dart';

String apiErrorMessage(Object error) {
  if (error is! ApiException) return LpStrings.networkError;
  return switch (error.kind) {
    ApiErrorKind.notConfigured => LpStrings.serverNotConfigured,
    ApiErrorKind.unreachable => LpStrings.networkError,
    ApiErrorKind.unauthorized => LpStrings.wrongApiKey,
    ApiErrorKind.notFound => LpStrings.trackUnavailable,
    ApiErrorKind.server => LpStrings.serverError,
    ApiErrorKind.rateLimited => LpStrings.rateLimited,
  };
}

/// What queuing an album did, for a snack bar: the songs that will arrive
/// and the ones already in the library that are now on this album too
/// (nothing to download for those).
String albumEnqueuedMessage(String album, int queued, int linked) {
  if (queued == 0 && linked == 0) return 'Hai già tutto "$album".';
  final parts = [
    if (queued == 1) '1 brano di "$album" in arrivo.',
    if (queued > 1) '$queued brani di "$album" in arrivo.',
    if (linked == 1) '1 brano era già nella libreria: ora è anche in questo album.',
    if (linked > 1) '$linked brani erano già nella libreria: ora sono anche in questo album.',
  ];
  return parts.join(' ');
}

enum DownloadOutcome { queued, alreadyInLibrary, cancelled, failed }

/// Download chosen from the search results: resolves the metadata, blocks
/// songs already in the library (same title and artist), asks about the
/// album if needed (see [AlbumPrompt]) and queues the downloads.
Future<DownloadOutcome> downloadSearchResult(
  BuildContext context,
  WidgetRef ref,
  RemoteResult result,
) async {
  final api = ref.read(apiProvider);
  final manager = ref.read(downloadManagerProvider.notifier);

  final TrackMetadata meta;
  try {
    meta = await api.metadata(result.videoId);
  } catch (e) {
    if (context.mounted) showSnack(context, apiErrorMessage(e));
    return DownloadOutcome.failed;
  }
  if (!context.mounted) return DownloadOutcome.cancelled;

  final existing = await manager.findInLibrary(meta);
  if (existing != null) {
    if (context.mounted) {
      showSnack(context, 'Brano già scaricato: "${existing.title}" di ${existing.artist}.');
    }
    return DownloadOutcome.alreadyInLibrary;
  }
  if (!context.mounted) return DownloadOutcome.cancelled;

  var wholeAlbum = false;
  if (meta.hasAlbum) {
    final pref = ref.read(settingsProvider).albumPrompt;
    if (pref == AlbumPrompt.ask) {
      final answer = await _askAlbum(context, meta);
      if (answer == null) return DownloadOutcome.cancelled; // dismissed
      wholeAlbum = answer.wholeAlbum;
      if (answer.dontAskAgain) {
        await ref
            .read(settingsProvider.notifier)
            .setAlbumPrompt(wholeAlbum ? AlbumPrompt.album : AlbumPrompt.single);
      }
    } else {
      wholeAlbum = pref == AlbumPrompt.album;
    }
  }

  final added = await manager.enqueue(meta);
  if (!wholeAlbum) {
    if (context.mounted) {
      showSnack(context, added ? LpStrings.downloadPreparing : LpStrings.alreadyInLibrary);
    }
    return DownloadOutcome.queued;
  }

  if (context.mounted) showSnack(context, 'Cerco i brani di "${meta.album}"…');
  try {
    final album = await api.album(meta.albumId!);
    final tracks = [
      for (final t in album.tracks)
        if (t.videoId != null) TrackMetadata.fromAlbumTrack(album, t),
    ];
    final result = await manager.enqueueAll(tracks);
    // The song chosen is one of this album's: queued above, so the album
    // batch did not count it (its track was already coming).
    final chosen = added && meta.albumId == album.albumId ? 1 : 0;
    final missing = album.tracks.where((t) => t.videoId == null).length;
    if (!context.mounted) return DownloadOutcome.queued;
    final buffer = StringBuffer(
      albumEnqueuedMessage(album.name, result.queued + chosen, result.linked),
    );
    if (missing > 0) buffer.write(' $missing non trovati su YouTube.');
    showSnack(context, buffer.toString());
  } catch (e) {
    if (context.mounted) showSnack(context, apiErrorMessage(e));
  }
  return DownloadOutcome.queued;
}

typedef _AlbumAnswer = ({bool wholeAlbum, bool dontAskAgain});

Future<_AlbumAnswer?> _askAlbum(BuildContext context, TrackMetadata meta) {
  var dontAskAgain = false;
  return showDialog<_AlbumAnswer>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text("Scaricare tutto l'album?"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (meta.artworkUrl != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(LpRadius.image),
                    child: Image(
                      image: DiskCachedImage(meta.artworkUrl!),
                      width: 64,
                      height: 64,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.square(dimension: 64),
                    ),
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        meta.album!,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        [
                          meta.artist,
                          if (meta.year != null) '${meta.year}',
                          '${meta.trackCount} brani',
                        ].join(' · '),
                        style: const TextStyle(color: LpColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('"${meta.title}" fa parte di questo album.'),
            const SizedBox(height: 4),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: dontAskAgain,
              onChanged: (v) => setState(() => dontAskAgain = v ?? false),
              title: const Text('Non chiedere più'),
              subtitle: const Text('Puoi cambiarlo nelle Impostazioni.'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.pop(context, (wholeAlbum: false, dontAskAgain: dontAskAgain)),
            child: const Text('Solo il brano'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, (wholeAlbum: true, dontAskAgain: dontAskAgain)),
            child: const Text("Tutto l'album"),
          ),
        ],
      ),
    ),
  );
}
