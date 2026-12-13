import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/remote/lp_api.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/dialogs.dart';
import '../downloads/download_flow.dart' show apiErrorMessage;
import '../downloads/download_manager.dart';
import 'album_check.dart';
import 'album_check_controller.dart';
import 'album_screen.dart';

/// "Controlla album": every album of the library against its tracklist,
/// with what is wrong and a button to fix it. [only]: one album.
class AlbumCheckScreen extends ConsumerStatefulWidget {
  const AlbumCheckScreen({super.key, this.only});

  final String? only;

  @override
  ConsumerState<AlbumCheckScreen> createState() => _AlbumCheckScreenState();
}

class _AlbumCheckScreenState extends ConsumerState<AlbumCheckScreen> {
  @override
  void initState() {
    super.initState();
    // Not again if a check of the same albums is already there.
    final s = ref.read(albumCheckProvider);
    if (!s.running && !s.finished) unawaited(Future.microtask(_start));
  }

  Future<void> _start() async {
    if (mounted) await ref.read(albumCheckProvider.notifier).start(only: widget.only);
  }

  Future<void> _fixEverything(AlbumCheckState s) async {
    final albums = s.withIssues.where((r) => r.issues.any((i) => i.safe)).length;
    final ok = await showConfirmDialog(
      context,
      title: 'Sistemare tutto?',
      message:
          '${s.safeIssues} ${s.safeIssues == 1 ? 'problema' : 'problemi'} in '
          '${albums == 1 ? '1 album' : '$albums album'}: scarico i brani mancanti, tolgo i '
          'doppioni, correggo i numeri delle tracce, riscarico file audio e copertine.\n\n'
          'I brani che non sono dell\'album e le versioni sbagliate te li chiedo uno per uno.',
      confirmLabel: 'Sistema',
    );
    if (!ok || !mounted) return;
    final message = await ref.read(albumCheckProvider.notifier).fixEverything();
    if (mounted) showSnack(context, message);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(albumCheckProvider);
    final reports = s.withIssues;
    return Scaffold(
      appBar: AppBar(title: Text(widget.only == null ? 'Controlla album' : "Controlla l'album")),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _Summary(state: s, onRetry: _start, onFixEverything: () => _fixEverything(s)),
          for (final r in reports)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _ReportCard(key: ValueKey(r.key), report: r),
            ),
        ],
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.state, required this.onRetry, required this.onFixEverything});

  final AlbumCheckState state;
  final VoidCallback onRetry;
  final VoidCallback onFixEverything;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final bad = s.withIssues.length;
    final Widget child;
    if (s.error != null) {
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Controllo interrotto dopo ${s.done} di ${s.total} album.',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(apiErrorMessage(s.error!), style: const TextStyle(color: LpColors.textSecondary)),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_outlined),
            label: const Text('Riprova'),
          ),
        ],
      );
    } else if (s.running || !s.finished) {
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.total == 0 ? 'Preparo il controllo…' : 'Controllo gli album: ${s.done} di ${s.total}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: s.total == 0 ? null : s.done / s.total,
            minHeight: 4,
            borderRadius: BorderRadius.circular(LpRadius.small),
          ),
          if (bad > 0) ...[
            const SizedBox(height: 8),
            Text(
              bad == 1 ? 'Finora 1 album da sistemare.' : 'Finora $bad album da sistemare.',
              style: const TextStyle(color: LpColors.textSecondary),
            ),
          ],
        ],
      );
    } else if (s.total == 0) {
      child = const Text('Non hai ancora album nella libreria.');
    } else if (bad == 0) {
      child = Row(
        children: [
          const Icon(Icons.check_circle_outline, color: LpColors.success, size: 32),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              s.total == 1 ? "L'album è a posto." : 'Tutti i ${s.total} album sono a posto.',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
          ),
        ],
      );
    } else {
      final ok = s.total - bad;
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            bad == 1 ? '1 album da sistemare' : '$bad album da sistemare',
            style: const TextStyle(
              fontFamily: LpFonts.display,
              fontWeight: FontWeight.w700,
              fontSize: 20,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${[s.total == 1 ? '1 album controllato' : '${s.total} album controllati', if (ok > 0) ok == 1 ? '1 a posto' : '$ok a posto'].join(', ')}.',
            style: const TextStyle(color: LpColors.textSecondary),
          ),
          if (s.safeIssues > 0) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onFixEverything,
              icon: const Icon(Icons.auto_fix_high_outlined),
              label: const Text('Sistema tutto'),
            ),
          ],
        ],
      );
    }
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    );
  }
}

class _ReportCard extends ConsumerWidget {
  const _ReportCard({super.key, required this.report});

  final AlbumReport report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = report;
    final checker = ref.read(albumCheckProvider.notifier);
    final jobs = ref.watch(downloadManagerProvider);
    final count = r.issues.length;
    final safe = r.issues.where((i) => i.safe).length;

    Future<void> run(Future<String> Function() action) async {
      final message = await action();
      if (context.mounted) showSnack(context, message);
    }

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => AlbumScreen(albumKey: r.key))),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: Row(
                children: [
                  CoverArt(song: r.album.coverSong, size: 52),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.album.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                        ),
                        Text(
                          '${r.album.artist} · ${count == 1 ? '1 problema' : '$count problemi'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: LpColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: LpColors.textSecondary),
                ],
              ),
            ),
          ),
          if (r.catalogError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                r.catalogError == ApiErrorKind.notFound
                    ? 'Non è più nel catalogo: ho controllato solo file e doppioni.'
                    : 'Tracklist non disponibile ora: ho controllato solo file e doppioni.',
                style: const TextStyle(color: LpColors.textSecondary, fontSize: 13),
              ),
            ),
          for (final issue in r.issues)
            _IssueRow(
              issue: issue,
              album: r.album.name,
              busy: r.busy,
              coming:
                  issue.kind == AlbumIssueKind.missing || issue.kind == AlbumIssueKind.wrongLength
                  ? _coming(jobs, checker.videoOf(r.key, issue.track!))
                  : false,
              lengthMs: issue.song == null ? null : checker.lengthMs(issue.song!),
              canFix: issue.kind != AlbumIssueKind.noCover || r.catalog?.artworkUrl != null,
              onFix: () => run(() => checker.fix(r.key, issue)),
            ),
          if (r.busy)
            const LinearProgressIndicator(minHeight: 2)
          else if (safe >= 2)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                child: TextButton.icon(
                  onPressed: () => run(() => checker.fixAll(r.key)),
                  icon: const Icon(Icons.auto_fix_high_outlined, size: 18),
                  label: const Text('Sistema questo album'),
                ),
              ),
            )
          else
            const SizedBox(height: 6),
        ],
      ),
    );
  }

  static bool _coming(List<DownloadJob> jobs, String? videoId) =>
      videoId != null && (DownloadManager.jobCovering(jobs, videoId)?.isActive ?? false);
}

class _IssueRow extends StatelessWidget {
  const _IssueRow({
    required this.issue,
    required this.album,
    required this.busy,
    required this.coming,
    required this.lengthMs,
    required this.canFix,
    required this.onFix,
  });

  final AlbumIssue issue;
  final String album;
  final bool busy;

  /// Its download is in the queue.
  final bool coming;
  final int? lengthMs;
  final bool canFix;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) {
    final song = issue.song;
    final track = issue.track;
    final title = song?.title ?? track?.title ?? '';
    String n(int? number) => number == null ? '–' : '$number';
    final (IconData icon, Color color, String text, String action) = switch (issue.kind) {
      AlbumIssueKind.missing => (
        Icons.remove_circle_outline,
        LpColors.accentBright,
        'Manca la traccia ${n(track?.trackNumber)}: $title',
        'Scarica',
      ),
      AlbumIssueKind.duplicate => (
        Icons.copy_all_outlined,
        LpColors.accentBright,
        'Doppione: $title',
        'Togli',
      ),
      AlbumIssueKind.notInTracklist => (
        Icons.help_outline,
        Colors.amber,
        'Non è di questo album: $title',
        'Togli',
      ),
      AlbumIssueKind.wrongNumber => (
        Icons.format_list_numbered,
        Colors.amber,
        '$title è la traccia ${n(track?.trackNumber)}, non la ${n(song?.trackNumber)}',
        'Correggi',
      ),
      AlbumIssueKind.wrongLength => (
        Icons.timelapse_outlined,
        Colors.amber,
        '$title dura ${formatDurationMs(lengthMs)}, nell\'album '
            '${formatDuration(track?.durationSec == null ? null : Duration(seconds: track!.durationSec!))}: '
            'forse è un\'altra versione',
        'Sostituisci',
      ),
      AlbumIssueKind.noAudio => (
        Icons.music_off_outlined,
        LpColors.accentBright,
        'File audio mancante: $title',
        'Riscarica',
      ),
      AlbumIssueKind.noCover => (
        Icons.image_not_supported_outlined,
        Colors.amber,
        'Manca la copertina',
        'Scarica',
      ),
    };

    Future<void> confirmAndFix() async {
      final ask = switch (issue.kind) {
        AlbumIssueKind.notInTracklist => (
          'Togliere "$title" da "$album"?',
          'Non è nella tracklist dell\'album. Se non è in nessun altro album, viene '
              'eliminato dalla libreria e dalle playlist.',
          'Togli',
        ),
        AlbumIssueKind.wrongLength => (
          'Sostituire "$title"?',
          'Lo tolgo dall\'album e scarico la versione della tracklist. Se non è in nessun '
              'altro album, questa versione viene eliminata dalla libreria e dalle playlist.',
          'Sostituisci',
        ),
        _ => null,
      };
      if (ask != null) {
        final ok = await showConfirmDialog(
          context,
          title: ask.$1,
          message: ask.$2,
          confirmLabel: ask.$3,
        );
        if (!ok) return;
      }
      onFix();
    }

    final Widget trailing;
    if (coming) {
      trailing = const Padding(
        padding: EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 8),
            Text('In arrivo', style: TextStyle(color: LpColors.textSecondary)),
          ],
        ),
      );
    } else if (!canFix) {
      trailing = const SizedBox.shrink();
    } else {
      trailing = TextButton(onPressed: busy ? null : confirmAndFix, child: Text(action));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 14))),
          trailing,
        ],
      ),
    );
  }
}
