
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../core/vision/vision_image_picker.dart';
import 'chat_controller.dart';

/// The photos that go with the next message, each with a button to remove it.
class AttachedPhotos extends StatelessWidget {
  const AttachedPhotos({
    super.key,
    required this.photos,
    required this.onRemove,
  });

  final List<PickedVisionImage> photos;
  final ValueChanged<PickedVisionImage> onRemove;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 88,
    child: ListView.separated(
      key: const Key('chat_attached_photos'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      itemCount: photos.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (context, index) => SizedBox.square(
        dimension: 78,
        child: Stack(
          children: [
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.memory(
                  photos[index].bytes,
                  fit: BoxFit.cover,
                  semanticLabel: tr('Photo', 'Foto'),
                  errorBuilder: (_, _, _) => const _NoPhoto(),
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: IconButton(
                key: Key('chat_remove_photo_$index'),
                tooltip: tr('Remove the photo', 'Hapus foto'),
                onPressed: () => onRemove(photos[index]),
                padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
                constraints: const BoxConstraints.tightFor(
                  width: 44,
                  height: 44,
                ),
                icon: const DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(5),
                    child: Icon(LucideIcons.x, size: 16, color: Colors.white),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The photos of a message. A tap shows one over the whole screen.
class MessagePhotos extends StatelessWidget {
  const MessagePhotos({
    super.key,
    required this.controller,
    required this.conversationId,
    required this.ids,
  });

  final ChatController controller;
  final String conversationId;
  final List<String> ids;

  @override
  Widget build(BuildContext context) {
    final side = ids.length == 1 ? 200.0 : 112.0;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: WrapAlignment.end,
      children: [
        for (final (index, id) in ids.indexed)
          SizedBox.square(
            dimension: side,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Material(
                color: context.jarvis.bgSurfaceRaised,
                child: InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _PhotoScreen(
                        controller: controller,
                        conversationId: conversationId,
                        ids: ids,
                        first: index,
                      ),
                    ),
                  ),
                  child: _ChatPhoto(
                    // The server gives a photo another ID once it has it.
                    key: ValueKey(id),
                    controller: controller,
                    conversationId: conversationId,
                    id: id,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ChatPhoto extends StatefulWidget {
  const _ChatPhoto({
    super.key,
    required this.controller,
    required this.conversationId,
    required this.id,
    this.fit = BoxFit.cover,
  });

  final ChatController controller;
  final String conversationId;
  final String id;
  final BoxFit fit;

  @override
  State<_ChatPhoto> createState() => _ChatPhotoState();
}

class _ChatPhotoState extends State<_ChatPhoto> {
  late final Future<Uint8List> _bytes = switch (widget.controller.photoInMemory(
    widget.id,
  )) {
    final bytes? => SynchronousFuture(bytes),
    null => widget.controller.loadPhoto(widget.conversationId, widget.id),
  };

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _bytes,
    builder: (context, snapshot) => switch (snapshot.data) {
      final bytes? => Ink.image(
        image: MemoryImage(bytes),
        fit: widget.fit,
        onImageError: (_, _) {},
        child: Semantics(image: true, label: tr('Photo', 'Foto')),
      ),
      null => snapshot.hasError ? const _NoPhoto() : const SizedBox.expand(),
    },
  );
}

class _NoPhoto extends StatelessWidget {
  const _NoPhoto();

  @override
  Widget build(BuildContext context) => Center(
    child: Icon(
      LucideIcons.imageOff,
      semanticLabel: tr('Photo not shown', 'Foto tidak tampil'),
      color: context.jarvis.textMuted,
    ),
  );
}

class _PhotoScreen extends StatefulWidget {
  const _PhotoScreen({
    required this.controller,
    required this.conversationId,
    required this.ids,
    required this.first,
  });

  final ChatController controller;
  final String conversationId;
  final List<String> ids;
  final int first;

  @override
  State<_PhotoScreen> createState() => _PhotoScreenState();
}

class _PhotoScreenState extends State<_PhotoScreen> {
  late final _pages = PageController(initialPage: widget.first);
  late int _shown = widget.first;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Theme(
    // A photo is looked at in the dark.
    data: JarvisTheme.dark(),
    child: Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        leading: IconButton(
          tooltip: tr('Back', 'Kembali'),
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(LucideIcons.arrowLeft),
        ),
        title: widget.ids.length > 1
            ? Text('${_shown + 1}/${widget.ids.length}')
            : null,
      ),
      body: PageView.builder(
        controller: _pages,
        itemCount: widget.ids.length,
        onPageChanged: (page) => setState(() => _shown = page),
        itemBuilder: (_, index) => InteractiveViewer(
          maxScale: 5,
          child: Material(
            color: Colors.black,
            child: _ChatPhoto(
              controller: widget.controller,
              conversationId: widget.conversationId,
              id: widget.ids[index],
              fit: BoxFit.contain,
            ),
          ),
        ),
      ),
    ),
  );
}
