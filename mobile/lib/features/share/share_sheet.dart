import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/device/share_intake.dart';
import '../../core/l10n.dart';
import '../../core/models/note_item.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/theme.dart';
import '../../core/vision/vision_image_picker.dart';
import '../finance/add_entry_sheet.dart';
import '../finance/finance_ui.dart';
import '../notes/notes_controller.dart';

/// What the user chose to do with what was shared.
sealed class ShareChoice {
  const ShareChoice();
}

class AskAssistant extends ShareChoice {
  const AskAssistant();
}

class MakeTask extends ShareChoice {
  const MakeTask();
}

/// The note is stored already. [isComplete] is false when a photo is missing.
class SavedNote extends ShareChoice {
  const SavedNote(this.note, {required this.isComplete});

  final NoteItem note;
  final bool isComplete;
}

/// Read from the picture, and not recorded yet.
class RecordMoney extends ShareChoice {
  const RecordMoney(this.draft);

  final MoneyDraft draft;
}

/// The title of a task that is made of [content], and what else it says.
({String title, String? note}) taskOf(SharedContent content) {
  final first = content.title.isNotEmpty
      ? content.title
      : content.text.split('\n').first.trim();
  final title = first.length > 255 ? first.substring(0, 255) : first;
  return (
    title: title,
    note: content.text.isEmpty || content.text == title ? null : content.text,
  );
}

/// The words for the field of the chat.
String wordsOf(SharedContent content) => [
  if (content.title.isNotEmpty && !content.text.contains(content.title))
    content.title,
  if (content.text.isNotEmpty) content.text,
].join('\n');

Future<ShareChoice?> showShareSheet(
  BuildContext context, {
  required SharedContent content,
  required JarvisApiClient apiClient,
  required NotesController notes,
}) => showModalBottomSheet<ShareChoice>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  enableDrag: false,
  builder: (_) =>
      ShareSheet(content: content, apiClient: apiClient, notes: notes),
);

/// Shows what was shared and asks what to do. Nothing is stored before that.
class ShareSheet extends StatefulWidget {
  const ShareSheet({
    super.key,
    required this.content,
    required this.apiClient,
    required this.notes,
  });

  final SharedContent content;
  final JarvisApiClient apiClient;
  final NotesController notes;

  @override
  State<ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<ShareSheet> {
  bool _isBusy = false;
  String? _error;

  SharedContent get _content => widget.content;

  String? get _problem => switch (_content.problem) {
    'size' => tr(
      'Too large to take: at most 20 MB a picture, or 20,000 letters.',
      'Terlalu besar: paling banyak 20 MB per gambar, atau 20.000 huruf.',
    ),
    'type' => tr(
      'Only text, links and pictures can be shared here.',
      'Hanya teks, tautan, dan gambar yang bisa dibagikan ke sini.',
    ),
    'empty' => tr(
      'There was nothing to read in what was shared.',
      'Tidak ada yang bisa dibaca dari yang dibagikan.',
    ),
    _ => null,
  };

  Future<void> _run(Future<ShareChoice> Function() work) async {
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final choice = await work();
      if (mounted) {
        Navigator.of(context).pop(choice);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _error = describeError(error);
        });
      }
    }
  }

  Future<ShareChoice> _saveNote() async {
    final notes = widget.notes;
    var note = await notes.save({
      'title': _content.title,
      'body': _content.text,
      'course': null,
      'is_pinned': false,
    });
    var isComplete = true;
    // Once the note is there, a failed photo must not make a second note.
    for (final image in _content.images) {
      try {
        // As small as a photo that is added in a note.
        final small = await shrinkPicture(image, side: 1280, quality: 75);
        await notes.addPhoto(
          note.id,
          PickedVisionImage(
            bytes: small,
            mimeType: inferVisionMimeType(small) ?? 'image/jpeg',
            fileName: 'shared.jpg',
          ),
        );
      } catch (_) {
        isComplete = false;
      }
    }
    if (notes.hasLoaded) {
      await notes.load();
    }
    return SavedNote(note, isComplete: isComplete);
  }

  Future<ShareChoice> _readMoney() async {
    final image = _content.images.single;
    final decoded = await widget.apiClient.postJson(
      '/api/v1/vision/analyze',
      body: {
        'image_base64': base64Encode(image),
        'mime_type': inferVisionMimeType(image) ?? 'image/jpeg',
        'mode': 'receipt',
        'create_proposals': false,
      },
      timeout: widget.apiClient.startupTimeout,
    );
    final draft = MoneyDraft.fromAnalysis(decoded);
    if (draft == null) {
      throw VisionPickerException(
        tr(
          'No amount of money was found in this picture.',
          'Tidak ada jumlah uang yang terbaca di gambar ini.',
        ),
      );
    }
    return RecordMoney(draft);
  }

  Widget _choice(
    String key,
    IconData icon,
    String label,
    VoidCallback onTap,
  ) => ListTile(
    key: Key(key),
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon, size: 22),
    title: Text(label),
    enabled: !_isBusy,
    onTap: onTap,
  );

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final content = _content;
    final problem = _problem;
    return PopScope(
      canPop: !_isBusy,
      child: SheetBody(
        title: tr('Shared with $assistantName', 'Dibagikan ke $assistantName'),
        error: _error,
        children: [
          if (problem != null)
            Text(problem, key: const Key('share_problem')),
          if (content.isCut)
            Text(
              tr(
                'Only the first 5 pictures are taken.',
                'Hanya 5 gambar pertama yang diambil.',
              ),
            ),
          if (content.title.isNotEmpty)
            Text(
              content.title,
              style: textTheme.titleMedium,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          if (content.text.isNotEmpty)
            Text(content.text, maxLines: 6, overflow: TextOverflow.ellipsis),
          if (content.images.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (index, image) in content.images.indexed)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(JarvisRadii.input),
                    child: Image.memory(
                      image,
                      width: 96,
                      height: 96,
                      cacheWidth: 288,
                      fit: BoxFit.cover,
                      semanticLabel: tr(
                        'Shared picture ${index + 1}',
                        'Gambar yang dibagikan ${index + 1}',
                      ),
                      errorBuilder: (_, _, _) =>
                          const Icon(LucideIcons.image, size: 96),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          if (_isBusy) const LinearProgressIndicator(),
          if (!content.isEmpty) ...[
            _choice(
              'share_ask',
              LucideIcons.messageCircle,
              tr('Ask $assistantName', 'Tanya $assistantName'),
              () => Navigator.of(context).pop(const AskAssistant()),
            ),
            _choice(
              'share_note',
              LucideIcons.notebookPen,
              tr('Save as a note', 'Simpan sebagai catatan'),
              () => _run(_saveNote),
            ),
            if (content.images.isEmpty)
              _choice(
                'share_task',
                LucideIcons.listChecks,
                tr('Make it a task or to-do', 'Jadikan tugas atau to-do'),
                () => Navigator.of(context).pop(const MakeTask()),
              ),
            if (content.images.length == 1)
              _choice(
                'share_money',
                LucideIcons.wallet,
                tr('Record money from it', 'Catat uang dari gambar ini'),
                () => _run(_readMoney),
              ),
          ],
        ],
      ),
    );
  }
}
