import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_version.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/remote/failover_api.dart';
import '../../data/remote/lp_api.dart';
import '../downloads/download_flow.dart';
import '../server/local_server.dart';
import '../server/this_pc_section.dart';
import '../sync/account_section.dart';
import '../usage/usage.dart';
import '../usage/usage_consent.dart';
import '../library/album_check_screen.dart';
import 'settings.dart';
import '../releases/favorite_artists_screen.dart';
import '../../widgets/lp_icons.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

enum _Check { idle, running, ok, failed }

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController _url;
  late final TextEditingController _key;

  /// The other PCs with the server (the first address keeps the library).
  late final TextEditingController _others;
  bool _showKey = false;
  _Check _check = _Check.idle;
  String _checkMessage = '';

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider);
    _url = TextEditingController();
    _others = TextEditingController();
    _showServers(s.serverUrl);
    _key = TextEditingController(text: s.apiKey);
  }

  @override
  void dispose() {
    _url.dispose();
    _others.dispose();
    _key.dispose();
    super.dispose();
  }

  void _showServers(String saved) {
    final list = serverList(saved);
    _url.text = list.firstOrNull ?? '';
    _others.text = list.skip(1).join('\n');
  }

  String get _servers => '${_url.text} ${_others.text}';

  bool get _dirty {
    final s = ref.read(settingsProvider);
    return serverList(_servers).join(', ') != s.serverUrl || _key.text.trim() != s.apiKey;
  }

  Future<void> _saveAndTest() async {
    FocusScope.of(context).unfocus();
    await ref.read(settingsProvider.notifier).setServer(_servers, _key.text);
    _showServers(ref.read(settingsProvider).serverUrl);
    setState(() => _check = _Check.running);
    try {
      await ref.read(apiProvider).checkConnection();
      if (mounted) {
        setState(() {
          _check = _Check.ok;
          _checkMessage = 'Server collegato.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _check = _Check.failed;
          _checkMessage = e is ApiException && e.kind == ApiErrorKind.unreachable
              ? 'Server non raggiungibile. È acceso? Indirizzo e porta sono giusti?'
              : apiErrorMessage(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final albumPrompt = ref.watch(settingsProvider.select((s) => s.albumPrompt));
    final queueEnd = ref.watch(settingsProvider.select((s) => s.queueEnd));
    return Scaffold(
      appBar: AppBar(title: const Text('Impostazioni')),
      body: ReadableWidth(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            const _Header('Account'),
            const AccountSection(),
            const SizedBox(height: 28),
            const _Header('Server'),
            const Text(
              'Il server di casa cerca e scarica la musica. Indirizzo di esempio: '
              'http://100.101.102.103:8787 (Tailscale) oppure 10.0.2.2:8787 '
              "dall'emulatore Android.",
              style: TextStyle(color: LpColors.textSecondary, height: 1.4),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Indirizzo del server'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _others,
              keyboardType: TextInputType.url,
              autocorrect: false,
              minLines: 1,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Altri PC con LivePlayer (facoltativo)',
                helperText:
                    'Uno per riga. Se il primo è spento, ricerca e download passano da '
                    'uno di questi. La libreria e le playlist dell\'account restano sul '
                    'primo: su ogni dispositivo il primo indirizzo deve puntare allo '
                    'stesso PC, altrimenti ogni dispositivo si sincronizza per conto suo.',
                helperMaxLines: 5,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _key,
              obscureText: !_showKey,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Chiave API',
                suffixIcon: IconButton(
                  icon: Icon(_showKey ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                  onPressed: () => setState(() => _showKey = !_showKey),
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                FilledButton(
                  onPressed:
                      _check == _Check.running ||
                          _url.text.trim().isEmpty ||
                          _key.text.trim().isEmpty
                      ? null
                      : _saveAndTest,
                  child: Text(_dirty ? 'Salva e prova' : 'Prova connessione'),
                ),
                const SizedBox(width: 16),
                Expanded(child: _CheckResult(_check, _checkMessage)),
              ],
            ),
            if (LocalServer.installed) ...[
              const SizedBox(height: 28),
              const _Header('Questo PC'),
              ThisPcSection(
                onKeyCreated: () {
                  final s = ref.read(settingsProvider);
                  setState(() {
                    _showServers(s.serverUrl);
                    _key.text = s.apiKey;
                    _showKey = true;
                  });
                },
              ),
            ],
            const SizedBox(height: 28),
            const _Header('Riproduzione'),
            const Text(
              'Quando finisce un album o una playlist:',
              style: TextStyle(color: LpColors.textSecondary),
            ),
            RadioGroup<QueueEnd>(
              groupValue: queueEnd,
              onChanged: (v) {
                if (v != null) ref.read(settingsProvider.notifier).setQueueEnd(v);
              },
              child: const Column(
                children: [
                  RadioListTile(
                    contentPadding: EdgeInsets.zero,
                    value: QueueEnd.restart,
                    title: Text('Ricomincia da capo'),
                  ),
                  RadioListTile(
                    contentPadding: EdgeInsets.zero,
                    value: QueueEnd.shuffle,
                    title: Text('Continua con tutta la libreria, in ordine casuale'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 28),
            const _Header('Album'),
            const Text(
              'Quando scarichi un brano che fa parte di un album:',
              style: TextStyle(color: LpColors.textSecondary),
            ),
            RadioGroup<AlbumPrompt>(
              groupValue: albumPrompt,
              onChanged: (v) {
                if (v != null) ref.read(settingsProvider.notifier).setAlbumPrompt(v);
              },
              child: const Column(
                children: [
                  RadioListTile(
                    contentPadding: EdgeInsets.zero,
                    value: AlbumPrompt.ask,
                    title: Text('Chiedi ogni volta'),
                  ),
                  RadioListTile(
                    contentPadding: EdgeInsets.zero,
                    value: AlbumPrompt.single,
                    title: Text('Scarica solo il brano'),
                  ),
                  RadioListTile(
                    contentPadding: EdgeInsets.zero,
                    value: AlbumPrompt.album,
                    title: Text("Scarica tutto l'album"),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 28),
            const _Header('Libreria'),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const LpIcon(LpGlyph.liked),
              title: const Text('Artisti preferiti'),
              subtitle: const Text('Avvisi quando esce un singolo o un album'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () =>
                  Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => const FavoriteArtistsScreen())),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.fact_check_outlined),
              title: const Text('Controlla album'),
              subtitle: const Text(
                'Brani mancanti, doppioni, numeri e versioni sbagliate, file e copertine',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () =>
                  Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => const AlbumCheckScreen())),
            ),
            if (ref.watch(usageSinkProvider) != null) ...[
              const SizedBox(height: 28),
              const _Header('Statistiche'),
              UsageTick(
                value: ref.watch(settingsProvider.select((s) => s.usageStats ?? false)),
                onChanged: ref.read(settingsProvider.notifier).setUsageStats,
              ),
            ],
            const SizedBox(height: 28),
            const _Header('Versione'),
            SelectableText(ref.watch(appVersionProvider).value ?? ''),
          ],
        ),
      ),
    );
  }
}

class _CheckResult extends StatelessWidget {
  const _CheckResult(this.check, this.message);
  final _Check check;
  final String message;

  @override
  Widget build(BuildContext context) => switch (check) {
    _Check.idle => const SizedBox.shrink(),
    _Check.running => const Align(
      alignment: Alignment.centerLeft,
      child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
    ),
    _Check.ok => Row(
      children: [
        const Icon(Icons.check_circle_outlined, color: LpColors.success, size: 20),
        const SizedBox(width: 6),
        Flexible(child: Text(message)),
      ],
    ),
    _Check.failed => Row(
      children: [
        const Icon(Icons.error_outline_outlined, color: Colors.redAccent, size: 20),
        const SizedBox(width: 6),
        Flexible(child: Text(message)),
      ],
    ),
  };
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(
        fontFamily: LpFonts.label,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.2,
        color: LpColors.textSecondary,
      ),
    ),
  );
}
