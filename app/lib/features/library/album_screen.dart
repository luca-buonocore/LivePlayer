import 'dart:io';

import '../../core/layout.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../providers.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/cover_color.dart';
import '../../widgets/cover_viewer.dart';
import '../../widgets/turnable_sleeve.dart';
import '../../widgets/song_actions.dart';
import '../../widgets/song_tile.dart';
import '../../data/db/database.dart';
import '../../data/remote/remote_models.dart';
import '../downloads/download_manager.dart';
import '../player/player_controller.dart';
import '../search/remote_album_screen.dart';
import '../../widgets/sleeve.dart';
import 'album_actions.dart';
import 'album_missing.dart';
import 'library_logic.dart';
import '../../widgets/lp_icons.dart';

/// One album of the library, songs in track order.
class AlbumScreen extends ConsumerWidget {
  const AlbumScreen({super.key, required this.albumKey});
  final String albumKey;

  /// The album each route shows (to avoid the same page twice in a row).
  static final shownIn = Expando<String>('album');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final route = ModalRoute.of(context);
    if (route != null) shownIn[route] = albumKey;
    final songs = ref.watch(songsProvider).value ?? const [];
    final album = findAlbum(songs, albumKey);
    if (album == null) {
      // Last song deleted or album renamed: nothing left to show.
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Album vuoto.')),
      );
    }
    final player = ref.read(playerControllerProvider.notifier);
    final list = album.songs;
    final currentId = ref.watch(playerControllerProvider.select((q) => q.current?.item.id));
    final albumPlaying =
        (ref.watch(playerStateProvider).value?.playing ?? false) &&
        list.any((s) => s.id == currentId);
    final minutes = (album.totalDurationMs / 60000).round();
    final coverPath = album.coverSong.coverPath;
    final tint = coverPath == null ? null : ref.watch(coverColorProvider(coverPath)).value;
    final missing = _missing(ref, album);
    final lost = missing.where((m) => m.state == MissingTrackState.unavailable).length;
    final entries = withMissingTracks(list, missing);

    // On a computer the album's menu sits with the play buttons, not in the
    // far corner of the window.
    final wide = isWideLayout(context);
    void openActions() => showAlbumActions(
      context,
      ref,
      album,
      onDeleted: () {
        if (context.mounted) Navigator.of(context).maybePop();
      },
    );

    return TintedBackground(
      color: tint,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          actions: [
            if (!wide)
              IconButton(
                tooltip: 'Altro',
                icon: const Icon(Icons.more_vert_outlined),
                onPressed: openActions,
              ),
          ],
        ),
        body: TwoPaneList(
          bigHeader: true,
          header: [
            Center(
              child: LayoutBuilder(
                builder: (context, c) {
                  if (album.isLoose) {
                    return CoverArt(
                      song: album.coverSong,
                      size: (c.maxWidth * 0.62).clamp(140.0, 420.0),
                      radius: 0,
                    );
                  }
                  // Sleeve with the record pulled out: the cover is smaller so
                  // that both fit.
                  final coverSize = ((c.maxWidth - 32) / (1 + SleeveWithRecord.pulledOut)).clamp(
                    120.0,
                    420.0,
                  );
                  final sleeve = SleeveWithRecord(
                    albumKey: albumKey,
                    song: album.coverSong,
                    coverSize: coverSize,
                    spinning: albumPlaying,
                    sleeve: GestureDetector(
                      onTap: () => openCoverViewer(
                        context,
                        heroTag: albumCoverTag(albumKey),
                        builder: (side) => CoverArt(song: album.coverSong, size: side, radius: 0),
                        back: album.isLoose
                            ? null
                            : SleeveBackInfo(
                                artist: album.artist,
                                title: album.name,
                                year: album.year,
                                tint: tint,
                                cover: coverPath == null
                                    ? null
                                    : FileImage(
                                        File(ref.read(appPathsProvider).absolute(coverPath)),
                                      ),
                                tracks: [
                                  for (final s in list)
                                    (
                                      title: s.title,
                                      seconds: s.durationMs == null ? null : s.durationMs! ~/ 1000,
                                    ),
                                ],
                              ),
                      ),
                      child: MouseRegion(
                        cursor: SystemMouseCursors.zoomIn,
                        child: AlbumCoverHero(
                          albumKey: albumKey,
                          song: album.coverSong,
                          spinning: albumPlaying,
                          child: CoverArt(song: album.coverSong, size: coverSize, radius: 0),
                        ),
                      ),
                    ),
                  );
                  // On a computer the record half out makes the pair look
                  // off to the left: a little to the right, it reads centred.
                  return isWideLayout(context)
                      ? Transform.translate(offset: Offset(coverSize * 0.06, 0), child: sleeve)
                      : sleeve;
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Column(
                children: [
                  Text(
                    album.name,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: LpFonts.display,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (!album.isLoose)
                    Text(
                      album.artist,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: LpColors.accentBright,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    [
                      if (album.year != null) '${album.year}',
                      list.length == 1 ? '1 brano' : '${list.length} brani',
                      if (minutes > 0) '$minutes min',
                      if (lost > 0) lost == 1 ? '1 non recuperabile' : '$lost non recuperabili',
                    ].join(' · '),
                    style: const TextStyle(color: LpColors.textSecondary),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 22, 16, 14),
              // All as tall as the tallest: the ... box is square with them.
              child: IntrinsicHeight(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      onPressed: () => player.playSongs(list, shuffle: false),
                      icon: const LpIcon(LpGlyph.play),
                      label: const Text('Riproduci'),
                    ),
                    const SizedBox(width: 14),
                    OutlinedButton.icon(
                      onPressed: () => player.playSongs(
                        list,
                        startIndex: DateTime.now().microsecond % list.length,
                        shuffle: true,
                      ),
                      icon: const LpIcon(LpGlyph.shuffle),
                      label: const Text('Casuale'),
                    ),
                    if (wide) ...[
                      const SizedBox(width: 14),
                      AspectRatio(
                        aspectRatio: 1,
                        child: IconButton.outlined(
                          tooltip: 'Altro',
                          style: IconButton.styleFrom(
                            side: const BorderSide(color: LpColors.divider),
                            shape: const RoundedRectangleBorder(),
                            padding: const EdgeInsets.all(14),
                          ),
                          icon: const Icon(Icons.more_horiz),
                          onPressed: openActions,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (catalogAlbumId(albumKey) case final albumId?)
              Center(
                child: TextButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => RemoteAlbumScreen(
                        summary: AlbumSummary(
                          albumId: albumId,
                          name: album.name,
                          artist: album.artist,
                          trackCount: 0, // known once loaded
                          year: album.year,
                        ),
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.cloud_download_outlined),
                  label: const Text('Album completo: scarica gli altri brani'),
                ),
              ),
          ],
          items: [
            for (final entry in entries)
              if (entry is MissingTrack)
                _MissingTrackTile(entry)
              else if (list.indexOf(entry as Song) case final i) ...[
                if (!album.isLoose && (i == 0 || vinylSideCode(i, list.length) == 'B1'))
                  _SideHeader(vinylSideCode(i, list.length).startsWith('A') ? 'Lato A' : 'Lato B'),
                SongTile(
                  song: list[i],
                  leading: SizedBox(
                    width: 32,
                    child: Text(
                      album.isLoose ? '${i + 1}' : vinylSideCode(i, list.length),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: LpColors.textSecondary, fontSize: 15),
                    ),
                  ),
                  subtitleText: album.isLoose ? null : formatDurationMs(list[i].durationMs),
                  onTap: () => player.playSongs(list, startIndex: i),
                  onMore: () => showSongActions(context, ref, list[i]),
                ),
              ],
          ],
        ),
      ),
    );
  }
}

/// The tracks of the album's tracklist missing from the library that could
/// not be found or downloaded, or are on their way. Tracks simply never
/// downloaded (a song taken alone from an album) are not shown.
List<MissingTrack> _missing(WidgetRef ref, AlbumGroup album) {
  final albumId = album.isLoose ? null : catalogAlbumId(album.key);
  if (albumId == null) return const [];
  final tracklist = ref.watch(albumTracklistProvider(albumId)).value;
  if (tracklist == null) return const [];
  // Rebuilt when a download starts, ends or fails, not at each progress.
  ref.watch(
    downloadManagerProvider.select(
      (jobs) => [for (final j in jobs) '${j.videoId}${j.status.index}'].join(),
    ),
  );
  final jobs = ref.read(downloadManagerProvider);
  var missing = missingTracks(album, tracklist, jobs: jobs);
  if (missing.isNotEmpty && !hasVideos(tracklist)) {
    // Which ones YouTube does not have: the album looked up there.
    final resolved = ref.watch(resolvedAlbumProvider(albumId)).value;
    if (resolved != null) missing = missingTracks(album, tracklist, resolved: resolved, jobs: jobs);
  }
  return [
    for (final m in missing)
      if (m.state != MissingTrackState.notDownloaded) m,
  ];
}

/// A track of the tracklist that is not in the library, in grey.
class _MissingTrackTile extends ConsumerWidget {
  const _MissingTrackTile(this.missing);
  final MissingTrack missing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = missing.track;
    final coming = missing.state == MissingTrackState.coming;
    final videoId = track.videoId;
    const grey = Color(0xFF6E6E6E);
    return ListTile(
      visualDensity: const VisualDensity(vertical: -4),
      minVerticalPadding: 4,
      leading: SizedBox(
        width: 32,
        child: Text(
          '${track.trackNumber ?? '–'}',
          textAlign: TextAlign.center,
          style: const TextStyle(color: grey, fontSize: 15),
        ),
      ),
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600, color: grey),
      ),
      subtitle: Text(
        coming ? 'In arrivo…' : 'Non è stato possibile recuperarla',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: grey, fontStyle: FontStyle.italic),
      ),
      trailing: !coming && videoId != null && missing.canDownload
          ? IconButton(
              tooltip: 'Riprova',
              icon: const Icon(Icons.refresh_outlined, color: grey),
              onPressed: () => ref.read(downloadManagerProvider.notifier).retry(videoId),
            )
          : null,
    );
  }
}

/// "LATO A" with a thin line, above the songs of each side of the record.
class _SideHeader extends StatelessWidget {
  const _SideHeader(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
    child: Row(
      children: [
        Text(
          text.toUpperCase(),
          style: const TextStyle(
            fontFamily: LpFonts.label,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 2,
            color: LpColors.textSecondary,
          ),
        ),
        const SizedBox(width: 12),
        const Expanded(child: Divider()),
      ],
    ),
  );
}
