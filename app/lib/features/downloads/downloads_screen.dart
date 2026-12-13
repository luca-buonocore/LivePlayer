import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../widgets/empty_state.dart';
import 'download_flow.dart';
import 'download_manager.dart';
import '../../widgets/disk_cached_image.dart';
import '../../widgets/lp_icons.dart';

/// App bar button that opens the downloads, with the number of active ones.
class DownloadsButton extends ConsumerWidget {
  const DownloadsButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(
      downloadManagerProvider.select((jobs) => jobs.where((j) => j.isActive).length),
    );
    final failed = ref.watch(
      downloadManagerProvider.select((jobs) => jobs.any((j) => j.status == DownloadStatus.failed)),
    );
    return IconButton(
      tooltip: 'Download',
      onPressed: () =>
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => const DownloadsScreen())),
      icon: Badge(
        isLabelVisible: active > 0 || failed,
        backgroundColor: active > 0 ? LpColors.accent : Colors.redAccent,
        label: active > 0 ? Text('$active') : null,
        child: const LpIcon(LpGlyph.download),
      ),
    );
  }
}

class DownloadsScreen extends ConsumerWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(downloadManagerProvider);
    final manager = ref.read(downloadManagerProvider.notifier);
    final anyDone = jobs.any(
      (j) => j.status == DownloadStatus.done || j.status == DownloadStatus.duplicate,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Download'),
        actions: [
          if (anyDone) TextButton(onPressed: manager.clearFinished, child: const Text('Pulisci')),
          const SizedBox(width: 4),
        ],
      ),
      body: ReadableWidth(
        child: jobs.isEmpty
            ? const EmptyState(icon: Icons.download_outlined, title: LpStrings.emptyDownloads)
            : ListView.builder(
                itemCount: jobs.length,
                itemBuilder: (context, i) => _JobTile(job: jobs[i], manager: manager),
              ),
      ),
    );
  }
}

class _JobTile extends StatelessWidget {
  const _JobTile({required this.job, required this.manager});
  final DownloadJob job;
  final DownloadManager manager;

  @override
  Widget build(BuildContext context) {
    final meta = job.meta;
    return ListTile(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(LpRadius.image),
        child: SizedBox.square(
          dimension: 48,
          child: meta.artworkUrl == null
              ? const ColoredBox(color: LpColors.surfaceHigh)
              : Image(
                  image: DiskCachedImage(meta.artworkUrl!),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const ColoredBox(color: LpColors.surfaceHigh),
                ),
        ),
      ),
      title: Text(meta.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _statusText(job),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: switch (job.status) {
                DownloadStatus.done => LpColors.success,
                DownloadStatus.duplicate => LpColors.textSecondary,
                DownloadStatus.failed => Colors.redAccent,
                _ => LpColors.textSecondary,
              },
            ),
          ),
          if (job.status == DownloadStatus.downloading || job.status == DownloadStatus.saving)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: LinearProgressIndicator(
                value: job.status == DownloadStatus.saving ? null : job.progress,
                minHeight: 3,
                borderRadius: BorderRadius.circular(LpRadius.small),
              ),
            ),
        ],
      ),
      trailing: switch (job.status) {
        DownloadStatus.failed => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Riprova',
              icon: const Icon(Icons.refresh_outlined),
              onPressed: () => manager.retry(job.videoId),
            ),
            IconButton(
              tooltip: 'Rimuovi',
              icon: const Icon(Icons.close_outlined),
              onPressed: () => manager.remove(job.videoId),
            ),
          ],
        ),
        DownloadStatus.queued || DownloadStatus.downloading || DownloadStatus.saving => IconButton(
          tooltip: 'Annulla',
          icon: const Icon(Icons.close_outlined),
          onPressed: () => manager.remove(job.videoId),
        ),
        DownloadStatus.done => const Icon(Icons.check_circle_outlined, color: LpColors.success),
        DownloadStatus.duplicate => const Icon(Icons.lock_outline),
      },
    );
  }

  static String _statusText(DownloadJob job) {
    final artist = job.meta.artist;
    return switch (job.status) {
      // Waiting to be tried again: say why.
      DownloadStatus.queued when job.error != null => '$artist · ${apiErrorMessage(job.error!)}',
      DownloadStatus.queued => '$artist · In attesa',
      DownloadStatus.downloading when job.received == 0 => LpStrings.downloadPreparing,
      DownloadStatus.downloading => [
        '${(job.received / 1048576).toStringAsFixed(1)} MB',
        if (job.progress != null) '${(job.progress! * 100).round()}%',
      ].join(' · '),
      DownloadStatus.saving => 'Salvataggio…',
      DownloadStatus.done => LpStrings.downloadDone,
      DownloadStatus.duplicate => 'Brano già scaricato',
      DownloadStatus.failed => apiErrorMessage(job.error ?? Object()),
    };
  }
}
