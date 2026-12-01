import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/strings.dart';
import '../core/theme.dart';
import '../data/db/database.dart';
import '../providers.dart';
import 'dialogs.dart';

/// Edits title, artist and album of a song. The original title (YouTube
/// title or file name) is shown and can be restored; it stays searchable
/// whatever the displayed title is.
Future<void> showEditSongDialog(BuildContext context, WidgetRef ref, Song song) async {
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => _EditSongDialog(song: song, ref: ref),
  );
  if (saved == true && context.mounted) showSnack(context, 'Info aggiornate');
}

class _EditSongDialog extends StatefulWidget {
  const _EditSongDialog({required this.song, required this.ref});
  final Song song;
  final WidgetRef ref;

  @override
  State<_EditSongDialog> createState() => _EditSongDialogState();
}

class _EditSongDialogState extends State<_EditSongDialog> {
  late final _title = TextEditingController(text: widget.song.title);
  late final _artist = TextEditingController(text: widget.song.artist);
  late final _album = TextEditingController(text: widget.song.album ?? '');
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    _album.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) return;
    setState(() => _saving = true);
    final artist = _artist.text.trim();
    final album = _album.text.trim();
    await widget.ref
        .read(songsRepositoryProvider)
        .updateInfo(
          widget.song.id,
          title: title,
          artist: artist.isEmpty ? LpStrings.unknownArtist : artist,
          album: album.isEmpty ? null : album,
        );
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final original = widget.song.sourceTitle;
    return AlertDialog(
      title: const Text('Modifica info'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Titolo'),
              onChanged: (_) => setState(() {}),
            ),
            if (original != null && original != _title.text) ...[
              const SizedBox(height: 8),
              Text(
                'Titolo originale: $original',
                style: const TextStyle(color: LpColors.textSecondary, fontSize: 13),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: () => setState(() => _title.text = original),
                  icon: const Icon(Icons.undo_outlined, size: 18),
                  label: const Text("Usa l'originale"),
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _artist,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Artista'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _album,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Album'),
            ),
            const SizedBox(height: 12),
            const Text(
              'Il brano resta comunque cercabile anche con il titolo originale.',
              style: TextStyle(color: LpColors.textSecondary, fontSize: 12),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annulla')),
        FilledButton(
          onPressed: _saving || _title.text.trim().isEmpty ? null : _save,
          child: const Text('Salva'),
        ),
      ],
    );
  }
}
