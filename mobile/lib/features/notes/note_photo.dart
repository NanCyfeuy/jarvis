import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../tasks/confirm_delete_dialog.dart';
import 'notes_controller.dart';

/// A photo of a note, which fills its place.
class NotePhoto extends StatefulWidget {
  const NotePhoto({
    super.key,
    required this.controller,
    required this.noteId,
    required this.photoId,
    this.fit = BoxFit.cover,
  });

  final NotesController controller;
  final String noteId;
  final String photoId;
  final BoxFit fit;

  @override
  State<NotePhoto> createState() => _NotePhotoState();
}

class _NotePhotoState extends State<NotePhoto> {
  late Future<Uint8List> _bytes = _read();

  Future<Uint8List> _read() =>
      widget.controller.photo(widget.noteId, widget.photoId);

  @override
  void didUpdateWidget(covariant NotePhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photoId != widget.photoId) {
      _bytes = _read();
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes != null) {
          return Image.memory(
            bytes,
            fit: widget.fit,
            width: double.infinity,
            // No sharper than it is shown.
            cacheWidth: widget.fit == BoxFit.cover
                ? (constraints.maxWidth *
                          MediaQuery.devicePixelRatioOf(context))
                      .round()
                : null,
            gaplessPlayback: true,
            errorBuilder: (context, _, _) => _failure(context),
          );
        }
        return snapshot.hasError
            ? _failure(context)
            : ColoredBox(color: context.jarvis.bgSurfaceRaised);
      },
    ),
  );

  Widget _failure(BuildContext context) => ColoredBox(
    color: context.jarvis.bgSurfaceRaised,
    child: Center(
      child: Icon(
        LucideIcons.imageOff,
        semanticLabel: tr('Photo not shown', 'Foto tidak tampil'),
        color: context.jarvis.textMuted,
      ),
    ),
  );
}

/// A photo over the whole screen, to look at closely. Closes with true when the
/// photo was deleted.
class NotePhotoScreen extends StatelessWidget {
  const NotePhotoScreen({
    super.key,
    required this.controller,
    required this.noteId,
    required this.photoId,
  });

  final NotesController controller;
  final String noteId;
  final String photoId;

  Future<void> _delete(BuildContext context) async {
    final isSure = await confirmDelete(
      context,
      kind: tr('photo', 'foto'),
      name: tr('This photo', 'Foto ini'),
    );
    if (!isSure) {
      return;
    }
    try {
      await controller.removePhoto(noteId, photoId);
      if (context.mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(describeError(error))));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    // A photo is looked at in the dark.
    data: JarvisTheme.dark(),
    child: Builder(
      builder: (context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          leading: IconButton(
            tooltip: tr('Back', 'Kembali'),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(LucideIcons.arrowLeft),
          ),
          actions: [
            IconButton(
              key: const Key('photo_delete'),
              tooltip: tr('Delete', 'Hapus'),
              onPressed: () => _delete(context),
              icon: const Icon(LucideIcons.trash2, size: 22),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: InteractiveViewer(
          maxScale: 5,
          child: Center(
            child: Semantics(
              image: true,
              label: tr('Photo of the note', 'Foto catatan'),
              child: NotePhoto(
                controller: controller,
                noteId: noteId,
                photoId: photoId,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
