import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../widgets/dialogs.dart';
import '../downloads/download_manager.dart';
import '../settings/settings.dart';
import 'sync_engine.dart';

/// "5 min fa", "ieri", ...
String timeAgo(DateTime time, {DateTime? now}) {
  final diff = (now ?? DateTime.now()).difference(time);
  if (diff.inSeconds < 60) return 'adesso';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min fa';
  if (diff.inHours < 24) return diff.inHours == 1 ? "un'ora fa" : '${diff.inHours} ore fa';
  if (diff.inDays == 1) return 'ieri';
  return '${diff.inDays} giorni fa';
}

/// Settings section: sign in with a name, sync status, devices of the
/// account and when to download the songs added elsewhere.
class AccountSection extends ConsumerStatefulWidget {
  const AccountSection({super.key});

  @override
  ConsumerState<AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends ConsumerState<AccountSection> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    FocusScope.of(context).unfocus();
    await ref.read(settingsProvider.notifier).setAccount(name);
    _name.clear();
  }

  Future<void> _signOut() async {
    final ok = await showConfirmDialog(
      context,
      title: "Uscire dall'account?",
      message:
          'I brani e le playlist restano su questo dispositivo, ma non si '
          'sincronizzano più con gli altri.',
      confirmLabel: 'Esci',
    );
    if (ok) await ref.read(settingsProvider.notifier).setAccount('');
  }

  Future<void> _downloadNow() async {
    final count = await ref.read(syncEngineProvider.notifier).downloadMissing();
    if (!mounted) return;
    showSnack(context, count == 0 ? 'Niente da scaricare adesso.' : '$count brani in arrivo.');
  }

  Widget _missingRow(IconData icon, String text, {Widget? action}) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      children: [
        Icon(icon, color: LpColors.textSecondary),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
        ?action,
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    if (!settings.isSignedIn) return _signInForm(settings);

    final status = ref.watch(syncEngineProvider);
    final missing = MissingSongs.of(status.missingIds, ref.watch(downloadManagerProvider));
    final name = status.accountName.isNotEmpty ? status.accountName : settings.accountName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: LpColors.accent,
              foregroundColor: Colors.white,
              child: Text(
                name.characters.first.toUpperCase(),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  _StatusLine(status: status, serverConfigured: settings.isServerConfigured),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Sincronizza ora',
              onPressed: status.running
                  ? null
                  : () => ref.read(syncEngineProvider.notifier).syncNow(),
              icon: const Icon(Icons.sync_outlined),
            ),
          ],
        ),
        if (missing.toDownload.isNotEmpty)
          _missingRow(
            Icons.cloud_download_outlined,
            missing.toDownload.length == 1
                ? '1 brano degli altri dispositivi non è ancora qui.'
                : '${missing.toDownload.length} brani degli altri dispositivi non sono ancora qui.',
            action: TextButton(onPressed: _downloadNow, child: const Text('Scarica ora')),
          ),
        if (missing.downloading.isNotEmpty)
          _missingRow(
            Icons.downloading_outlined,
            missing.downloading.length == 1
                ? '1 brano degli altri dispositivi è in download.'
                : '${missing.downloading.length} brani degli altri dispositivi sono in download.',
          ),
        if (missing.unavailable.isNotEmpty)
          _missingRow(
            Icons.cloud_off_outlined,
            missing.unavailable.length == 1
                ? '1 brano degli altri dispositivi non è più disponibile su YouTube.'
                : '${missing.unavailable.length} brani degli altri dispositivi non sono più '
                      'disponibili su YouTube.',
          ),
        if (status.devices.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text(
            'Dispositivi',
            style: TextStyle(color: LpColors.textSecondary, fontWeight: FontWeight.w600),
          ),
          for (final d in status.devices)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(_deviceIcon(d.platform)),
              title: Text(d.id == settings.deviceId ? '${d.name} (questo)' : d.name),
              subtitle: d.lastSync == null ? null : Text('Ultimo sync ${timeAgo(d.lastSync!)}'),
            ),
        ],
        const SizedBox(height: 12),
        const Text(
          'Download automatici dei brani aggiunti sugli altri dispositivi:',
          style: TextStyle(color: LpColors.textSecondary),
        ),
        RadioGroup<AutoDownload>(
          groupValue: settings.autoDownload,
          onChanged: (v) {
            if (v != null) ref.read(settingsProvider.notifier).setAutoDownload(v);
          },
          child: const Column(
            children: [
              RadioListTile(
                contentPadding: EdgeInsets.zero,
                value: AutoDownload.always,
                title: Text('Sempre'),
              ),
              RadioListTile(
                contentPadding: EdgeInsets.zero,
                value: AutoDownload.wifi,
                title: Text('Solo in Wi-Fi'),
                subtitle: Text('Con i dati mobili usa "Scarica ora".'),
              ),
              RadioListTile(
                contentPadding: EdgeInsets.zero,
                value: AutoDownload.never,
                title: Text('Mai, scarico io con "Scarica ora"'),
              ),
            ],
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _signOut,
            icon: const Icon(Icons.logout_outlined),
            label: const Text("Esci dall'account"),
          ),
        ),
      ],
    );
  }

  Widget _signInForm(AppSettings settings) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Accedi con il tuo nome: tutti i dispositivi con lo stesso nome hanno la '
        'stessa libreria, le stesse playlist e le stesse ricerche, e scaricano da '
        'soli i brani che mancano. Serve il server collegato.',
        style: TextStyle(color: LpColors.textSecondary, height: 1.4),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              autocorrect: false,
              maxLength: 40,
              decoration: const InputDecoration(labelText: 'Il tuo nome', counterText: ''),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _signIn(),
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: _name.text.trim().isEmpty ? null : _signIn,
            icon: const Icon(Icons.login_outlined),
            label: const Text('Accedi'),
          ),
        ],
      ),
    ],
  );

  static IconData _deviceIcon(String platform) => switch (platform) {
    'ios' => Icons.phone_iphone_outlined,
    'android' => Icons.phone_android_outlined,
    'windows' || 'macos' || 'linux' => Icons.computer_outlined,
    _ => Icons.devices_outlined,
  };
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.status, required this.serverConfigured});
  final SyncStatus status;
  final bool serverConfigured;

  @override
  Widget build(BuildContext context) {
    const secondary = TextStyle(color: LpColors.textSecondary);
    if (!serverConfigured) {
      return const Text('Collega il server qui sotto per sincronizzare.', style: secondary);
    }
    if (status.running) return const Text('Sincronizzo…', style: secondary);
    final error = status.error;
    if (error != null) {
      return Text(error, style: const TextStyle(color: Colors.redAccent));
    }
    final last = status.lastSync;
    return Text(
      last == null ? 'In attesa del primo sync…' : 'Sincronizzato ${timeAgo(last)}',
      style: secondary,
    );
  }
}
