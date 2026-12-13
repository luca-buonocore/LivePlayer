import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout.dart';
import '../../core/format.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../data/remote/remote_models.dart';
import '../../providers.dart';
import '../../widgets/cover_viewer.dart';
import '../../widgets/turnable_sleeve.dart';
import '../../widgets/dialogs.dart';
import '../downloads/download_flow.dart';
import '../downloads/download_manager.dart';
import '../downloads/downloads_screen.dart';
import '../player/player_controller.dart';
import '../settings/settings.dart';
import '../library/library_logic.dart';
import 'search_logic.dart';
import '../../widgets/disk_cached_image.dart';
import '../../widgets/lp_icons.dart';

/// An album found online: its tracklist (matched on YouTube by the server),
/// with "download all" and per-track download.
class RemoteAlbumScreen extends ConsumerStatefulWidget {
  const RemoteAlbumScreen({super.key, required this.summary});
  final AlbumSummary summary;

  @override
  ConsumerState<RemoteAlbumScreen> createState() => _RemoteAlbumScreenState();
}

class _RemoteAlbumScreenState extends ConsumerState<RemoteAlbumScreen> {
  AlbumInfo? _album;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final album = await ref.read(apiProvider).album(widget.summary.albumId);
      if (mounted) setState(() => _album = album);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _downloadAll(AlbumInfo album) async {
    final result = await ref.read(downloadManagerProvider.notifier).enqueueAll([
      for (final t in album.tracks)
        if (t.videoId != null) TrackMetadata.fromAlbumTrack(album, t),
    ]);
    if (!mounted) return;
    showSnack(context, albumEnqueuedMessage(album.name, result.queued, result.linked));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.summary;
    final album = _album;
    final songs = ref.watch(songsProvider).value ?? const <Song>[];
    // The songs of this album in the library (as their album, or as one of
    // their other albums), plus the singles.
    final mine = <Song>[
      ...?findAlbum(songs, 'id:${s.albumId}')?.songs,
      for (final song in songs)
        if (song.album == null) song,
    ];
    final byYoutubeId = {
      for (final song in mine)
        if (song.youtubeId != null) song.youtubeId!: song,
    };
    // Same video, or the same song from another upload, on this album or as
    // a single (not the song of another album with the same title, e.g. a
    // "Concertos" version). The guests must match only when the catalog
    // gave the full credits of both: "Bancomat" is not "Bancomat" feat.
    // Tinie Tempah, but a track whose credits it does not know is the song
    // already here. The download queue uses the same test, so the count on
    // the button is what it queues. A video that is only on another album
    // is not here yet: downloading it adds it to this album too (without
    // downloading it again).
    Song? inLibrary(AlbumTrack t) =>
        byYoutubeId[t.videoId] ??
        mine
            .where(
              (song) => sameTrack(
                song.title,
                song.artist,
                t.title,
                t.artist,
                creditsKnown: t.creditsResolved && song.creditsResolved,
              ),
            )
            .firstOrNull;
    final player = ref.read(playerControllerProvider.notifier);
    // Opened from the library the summary has no cover/count: the loaded
    // album fills them in.
    final artworkUrl = album?.artworkUrl ?? s.artworkUrl;
    final trackCount = album?.trackCount ?? s.trackCount;

    final header = <Widget>[
      Center(
        child: LayoutBuilder(
          builder: (context, c) {
            final size = (c.maxWidth * 0.62).clamp(140.0, 280.0);
            Widget image(double side) => SizedBox.square(
              dimension: side,
              child: artworkUrl == null
                  ? const ColoredBox(color: LpColors.surfaceHigh)
                  : Image(
                      image: DiskCachedImage(artworkUrl),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const ColoredBox(color: LpColors.surfaceHigh),
                    ),
            );
            final tag = 'remote-cover-${s.albumId}';
            return GestureDetector(
              onTap: artworkUrl == null
                  ? null
                  : () => openCoverViewer(
                      context,
                      heroTag: tag,
                      builder: image,
                      back: album == null
                          ? null
                          : SleeveBackInfo(
                              artist: album.artist,
                              title: album.name,
                              year: album.year,
                              cover: DiskCachedImage(artworkUrl),
                              tracks: [
                                for (final t in album.tracks)
                                  (title: t.title, seconds: t.durationSec),
                              ],
                            ),
                    ),
              child: MouseRegion(
                cursor: SystemMouseCursors.zoomIn,
                child: Hero(
                  tag: tag,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(LpRadius.card),
                    child: image(size),
                  ),
                ),
              ),
            );
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
        child: Column(
          children: [
            Text(
              s.name,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: LpFonts.display,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              s.artist,
              textAlign: TextAlign.center,
              style: const TextStyle(color: LpColors.accentBright, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              [
                s.kindLabel,
                if ((album?.year ?? s.year) != null) '${album?.year ?? s.year}',
                if (trackCount > 0) trackCount == 1 ? '1 brano' : '$trackCount brani',
              ].join(' · '),
              style: const TextStyle(color: LpColors.textSecondary),
            ),
          ],
        ),
      ),
    ];

    final List<Widget> body;
    if (_error != null) {
      body = [
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Text(apiErrorMessage(_error!), textAlign: TextAlign.center),
              const SizedBox(height: 8),
              TextButton(onPressed: _load, child: const Text('Riprova')),
            ],
          ),
        ),
      ];
    } else if (album == null) {
      body = const [
        Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 12),
              Text('Cerco i brani su YouTube…', style: TextStyle(color: LpColors.textSecondary)),
            ],
          ),
        ),
      ];
    } else {
      final owned = album.tracks.where((t) => inLibrary(t) != null).length;
      final available = album.tracks.where((t) => t.videoId != null).length;
      final missing = album.tracks.length - available;
      body = [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Center(
            child: owned >= available && available > 0
                ? FilledButton.icon(
                    onPressed: () => player.playSongs([
                      for (final t in album.tracks)
                        if (inLibrary(t) != null) inLibrary(t)!,
                    ]),
                    icon: const LpIcon(LpGlyph.play),
                    label: const Text('Riproduci'),
                  )
                : FilledButton.icon(
                    onPressed: available == 0 ? null : () => _downloadAll(album),
                    icon: const LpIcon(LpGlyph.download),
                    label: Text(
                      owned == 0 ? "Scarica l'album" : 'Scarica i ${available - owned} mancanti',
                    ),
                  ),
          ),
        ),
        if (missing > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              missing == 1
                  ? '1 brano non trovato su YouTube.'
                  : '$missing brani non trovati su YouTube.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: LpColors.textSecondary, fontSize: 13),
            ),
          ),
        for (final t in album.tracks)
          _TrackTile(
            album: album,
            track: t,
            librarySong: inLibrary(t),
            onPlay: (song) => player.playSongs([song]),
          ),
      ];
    }

    return Scaffold(
      appBar: AppBar(actions: const [DownloadsButton(), SizedBox(width: 4)]),
      body: TwoPaneList(header: header, items: body),
    );
  }
}

class _TrackTile extends ConsumerWidget {
  const _TrackTile({
    required this.album,
    required this.track,
    required this.librarySong,
    required this.onPlay,
  });

  final AlbumInfo album;
  final AlbumTrack track;
  final Song? librarySong;
  final ValueChanged<Song> onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final videoId = track.videoId;
    final job = videoId == null
        ? null
        : ref.watch(
            downloadManagerProvider.select((jobs) => DownloadManager.jobCovering(jobs, videoId)),
          );
    final song = librarySong;
    final duration = track.durationSec == null ? null : Duration(seconds: track.durationSec!);

    Widget? trailing;
    VoidCallback? onTap;
    if (song != null) {
      trailing = const Icon(Icons.offline_pin_outlined, color: LpColors.success);
      onTap = () => onPlay(song);
    } else if (videoId == null) {
      trailing = null; // said below the title
    } else if (job != null && job.isActive) {
      trailing = SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(strokeWidth: 2, value: job.progress),
      );
    } else {
      Future<void> download() async {
        final r = await ref.read(downloadManagerProvider.notifier).enqueueAll([
          TrackMetadata.fromAlbumTrack(album, track),
        ]);
        // Queued: the tile shows the progress. Otherwise the tile alone may
        // not change, so say why.
        if (!context.mounted || r.queued > 0) return;
        if (r.linked > 0) {
          showSnack(context, 'Brano già nella libreria: ora anche in "${album.name}".');
        } else {
          showSnack(context, LpStrings.alreadyInLibrary);
        }
      }

      trailing = IconButton(
        tooltip: 'Scarica',
        icon: Icon(
          job?.status == DownloadStatus.failed ? Icons.refresh_outlined : Icons.download_outlined,
        ),
        onPressed: download,
      );
      onTap = download;
    }

    // Not on YouTube, or its download failed: the name stays, in grey.
    final lost = song == null && (videoId == null || job?.status == DownloadStatus.failed);
    return ListTile(
      onTap: onTap,
      visualDensity: const VisualDensity(vertical: -4),
      minVerticalPadding: 4,
      leading: SizedBox(
        width: 32,
        child: Text(
          '${track.trackNumber ?? ''}',
          textAlign: TextAlign.center,
          style: const TextStyle(color: LpColors.textSecondary, fontSize: 15),
        ),
      ),
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: lost ? LpColors.textSecondary : LpColors.textPrimary,
        ),
      ),
      subtitle: Text(
        song != null
            ? LpStrings.downloadDone
            : lost
            ? 'Non è stato possibile recuperarla'
            : [
                if (track.artist != album.artist) track.artist,
                formatDuration(duration),
              ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: trailing,
    );
  }
}
