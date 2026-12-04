import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../widgets/dialogs.dart';
import '../settings/settings.dart';
import 'local_server.dart';

/// Settings of the server of this PC (Windows): its address for the phone,
/// a first key when there is no server yet, and the YouTube account of
/// whoever uses this PC.
class ThisPcSection extends ConsumerStatefulWidget {
  const ThisPcSection({super.key, required this.onKeyCreated});

  /// The settings now have a server and a key made here.
  final VoidCallback onKeyCreated;

  @override
  ConsumerState<ThisPcSection> createState() => _ThisPcSectionState();
}

class _ThisPcSectionState extends ConsumerState<ThisPcSection> {
  late final Future<String?> _address = LocalServer.tailscaleAddress();
  bool _hasAccount = LocalServer.cookies.existsSync();

  static const _muted = TextStyle(color: LpColors.textSecondary, height: 1.4);

  Future<void> _becomeServer() async {
    await ref.read(settingsProvider.notifier).setServer(LocalServer.address, LocalServer.newKey());
    widget.onKeyCreated();
    if (mounted) {
      showSnack(context, 'Fatto: metti indirizzo e chiave anche sul telefono');
    }
  }

  Future<void> _importAccount() async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'cookies.txt del tuo account YouTube',
      type: FileType.custom,
      allowedExtensions: const ['txt'],
    );
    final path = picked.firstOrNull?.path;
    if (path == null) return;
    final text = await File(path).readAsString().catchError((Object _) => '');
    if (!text.contains('youtube.com')) {
      if (mounted) showSnack(context, 'Non sembra un file di cookie di YouTube');
      return;
    }
    await LocalServer.importCookies(File(path));
    if (mounted) {
      setState(() => _hasAccount = true);
      showSnack(context, 'Account YouTube collegato');
    }
  }

  Future<void> _removeAccount() async {
    await LocalServer.removeCookies();
    if (mounted) setState(() => _hasAccount = false);
  }

  @override
  Widget build(BuildContext context) {
    final configured = ref.watch(settingsProvider.select((s) => s.apiKey.isNotEmpty));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Questo PC cerca e scarica la musica per il telefono e gli altri PC '
          'quando è acceso (anche con LivePlayer chiuso).',
          style: _muted,
        ),
        const SizedBox(height: 12),
        FutureBuilder<String?>(
          future: _address,
          builder: (context, snap) {
            final address = snap.data;
            if (address == null) {
              return const Text(
                'Indirizzo da mettere sul telefono: installa Tailscale per usarlo '
                'fuori casa.',
                style: _muted,
              );
            }
            return Row(
              children: [
                Expanded(
                  child: SelectableText(
                    'Indirizzo da mettere sul telefono: $address',
                    style: const TextStyle(height: 1.4),
                  ),
                ),
                IconButton(
                  tooltip: 'Copia',
                  icon: const Icon(Icons.copy_outlined, size: 18),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: address));
                    showSnack(context, 'Indirizzo copiato');
                  },
                ),
              ],
            );
          },
        ),
        if (!configured) ...[
          const SizedBox(height: 12),
          FilledButton(onPressed: _becomeServer, child: const Text('Usa questo PC come server')),
        ],
        const SizedBox(height: 20),
        const Text('Account YouTube', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(
          _hasAccount
              ? 'Collegato: questo PC usa il tuo account per i video che chiedono '
                    "l'accesso (es. limite di età)."
              : 'Nessuno. Per i video che chiedono l\'accesso: entra su youtube.com '
                    'nel browser, esporta i cookie con l\'estensione "Get cookies.txt '
                    'LOCALLY" e importa qui il file. Restano solo su questo PC.',
          style: _muted,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            OutlinedButton(
              onPressed: _importAccount,
              child: Text(_hasAccount ? 'Cambia account' : 'Importa cookies.txt'),
            ),
            if (_hasAccount) ...[
              const SizedBox(width: 12),
              TextButton(onPressed: _removeAccount, child: const Text('Scollega')),
            ],
          ],
        ),
      ],
    );
  }
}
