import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/settings.dart';
import 'usage.dart';

/// Asks once for the usage statistics, and counts the openings of the app.
class UsageConsent extends ConsumerStatefulWidget {
  const UsageConsent({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<UsageConsent> createState() => _UsageConsentState();
}

class _UsageConsentState extends ConsumerState<UsageConsent> {
  /// Back after less than this, it is still the same visit.
  static const _visit = Duration(minutes: 30);

  late final AppLifecycleListener _lifecycle;
  bool _asking = false;
  bool _counted = false;
  DateTime? _left;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () => _left = DateTime.now(),
      onResume: () {
        final left = _left;
        if (left != null && DateTime.now().difference(left) > _visit) _counted = false;
        _count();
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _count() {
    if (_counted || ref.read(settingsProvider).usageStats != true) return;
    _counted = true;
    ref.read(usageProvider).appOpened();
  }

  Future<void> _next() async {
    if (!mounted) return;
    if (ref.read(settingsProvider).usageStats != null) return _count();
    if (_asking || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    _asking = true;
    final answer = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ConsentDialog(),
    );
    _asking = false;
    if (mounted && answer != null) {
      await ref.read(settingsProvider.notifier).setUsageStats(answer);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(usageSinkProvider) != null) {
      ref.watch(settingsProvider.select((s) => s.usageStats));
      ref.watch(usageProvider); // alive, so that a no in the settings stops it at once
      // Not over another page: asked when it closes.
      if (ModalRoute.isCurrentOf(context) ?? true) {
        WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_next()));
      }
    }
    return widget.child;
  }
}

class _ConsentDialog extends StatefulWidget {
  const _ConsentDialog();

  @override
  State<_ConsentDialog> createState() => _ConsentDialogState();
}

class _ConsentDialogState extends State<_ConsentDialog> {
  bool _yes = false; // never ticked for the user

  @override
  Widget build(BuildContext context) => AlertDialog(
    content: UsageTick(value: _yes, onChanged: (v) => setState(() => _yes = v)),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, _yes), child: const Text('Continua')),
    ],
  );
}

/// The tick for the statistics: at the first start and in the settings.
class UsageTick extends StatelessWidget {
  const UsageTick({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text("Condividi statistiche sull'uso"),
        value: value,
        onChanged: (v) => onChanged(v ?? false),
      ),
      TextButton(
        onPressed: () => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            content: const SingleChildScrollView(child: Text(_details)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Chiudi')),
            ],
          ),
        ),
        child: const Text('Cosa viene inviato'),
      ),
    ],
  );
}

const _details =
    "Con la spunta vengono inviati dati su come usi l'app: quando la apri e quando cerchi, da dove "
    'apri gli album, se giri la copertina, se ti sposti nel brano con il disco o con la barra, '
    'quanti brani ascolti di fila e se sei senza rete, quali errori danno i download.\n\n'
    'Arrivano con un codice casuale, il modello del dispositivo e la versione del sistema. '
    'Mai il tuo account, i titoli che ascolti o quello che cerchi.\n\n'
    'Li conserva PostHog, su server in Europa. Puoi cambiare idea nelle Impostazioni.';
