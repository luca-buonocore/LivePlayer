import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/remote/remote_models.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/disk_cached_image.dart';
import 'releases.dart';

/// Asks about the new releases, one at a time, while the app is in front.
class ReleasePrompt extends ConsumerStatefulWidget {
  const ReleasePrompt({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ReleasePrompt> createState() => _ReleasePromptState();
}

class _ReleasePromptState extends ConsumerState<ReleasePrompt> {
  late final AppLifecycleListener _lifecycle;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_ask()));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    try {
      while (mounted) {
        final state = WidgetsBinding.instance.lifecycleState;
        if (state != null && state != AppLifecycleState.resumed) return;
        // Not over another page (the player, the Wrapped): asked when it
        // closes (see build).
        if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
        final release = ref.read(newReleasesProvider).firstOrNull;
        if (release == null) return;
        final answer = await showDialog<bool>(
          context: context,
          builder: (_) => _ReleaseDialog(release),
        );
        if (!mounted) return;
        final releases = ref.read(newReleasesProvider.notifier);
        switch (answer) {
          case null:
            releases.later(release);
          case false:
            unawaited(releases.refuse(release));
          case true:
            unawaited(_download(release));
        }
      }
    } finally {
      _asking = false;
    }
  }

  Future<void> _download(AlbumSummary release) async {
    showSnack(context, 'Ricerca di "${release.name}"…');
    final result = await ref.read(newReleasesProvider.notifier).download(release);
    if (!mounted) return;
    showSnack(context, switch (result) {
      ReleaseDownload.queued => '"${release.name}" in arrivo.',
      ReleaseDownload.notOnYouTube => '"${release.name}" non è ancora su YouTube.',
      ReleaseDownload.failed => '"${release.name}" non scaricato: server non raggiungibile.',
    });
  }

  @override
  Widget build(BuildContext context) {
    final inFront = ModalRoute.isCurrentOf(context) ?? true;
    if (inFront && ref.watch(newReleasesProvider).isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_ask()));
    }
    return widget.child;
  }
}

class _ReleaseDialog extends StatelessWidget {
  const _ReleaseDialog(this.release);

  final AlbumSummary release;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(switch (release.recordType) {
      'single' => 'Nuovo singolo',
      'ep' => 'Nuovo EP',
      _ => 'Nuovo album',
    }),
    content: Row(
      children: [
        if (release.artworkUrl != null) ...[
          Image(
            image: DiskCachedImage(release.artworkUrl!),
            width: 88,
            height: 88,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox.square(dimension: 88),
          ),
          const SizedBox(width: 16),
        ],
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                release.name,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  release.artist,
                  if (release.trackCount > 1) '${release.trackCount} brani',
                ].join(' · '),
                style: const TextStyle(color: LpColors.textSecondary),
              ),
            ],
          ),
        ),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('No')),
      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Scarica')),
    ],
  );
}
