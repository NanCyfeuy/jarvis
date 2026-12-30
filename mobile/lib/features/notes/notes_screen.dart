import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/note_item.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'note_photo.dart';
import 'note_text.dart';
import 'notes_controller.dart';

/// All notes as cards, or those of one course.
class NotesScreen extends StatefulWidget {
  const NotesScreen({
    super.key,
    required this.controller,
    required this.onOpenNote,
    required this.onSearch,
  });

  final NotesController controller;

  /// Opens a note, or without one a new note for the course.
  final void Function(NoteItem? note, {String? course}) onOpenNote;
  final VoidCallback onSearch;

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

/// Which notes are shown.
typedef _Filter = ({bool isAll, String? course});

class _NotesScreenState extends State<NotesScreen> {
  static const _Filter _all = (isAll: true, course: null);

  /// Cards that are built at once while the page is scrolled.
  static const _chunk = 20;

  _Filter _filter = _all;

  NotesController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    if (!_controller.isLoading) {
      // Not while the page is built.
      Future.microtask(_controller.load);
    }
  }

  bool _isShown(NoteItem note, _Filter filter) =>
      filter.isAll ||
      note.course?.toLowerCase() == filter.course?.toLowerCase();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final courses = _controller.courses;
      final filters = <_Filter>[
        _all,
        for (final course in courses) (isAll: false, course: course),
        if (courses.isNotEmpty &&
            _controller.notes.any((note) => note.course == null))
          (isAll: false, course: null),
      ];
      // The last note of a course may have gone.
      final filter = filters.contains(_filter) ? _filter : _all;
      final notes = [
        for (final note in _controller.notes)
          if (_isShown(note, filter)) note,
      ];
      return AddButtonScope(
        page: filter,
        builder: (context, isShown) => Scaffold(
          appBar: SubPageBar(
            title: tr('Notes', 'Catatan'),
            actions: [
              IconButton(
                key: const Key('notes_search'),
                tooltip: tr('Search notes', 'Cari catatan'),
                onPressed: widget.onSearch,
                icon: const Icon(LucideIcons.search, size: 22),
              ),
              const SizedBox(width: 4),
            ],
          ),
          floatingActionButton: AddButton(
            key: const Key('notes_add'),
            isShown: isShown,
            tooltip: tr('New note', 'Catatan baru'),
            onPressed: () => widget.onOpenNote(null, course: filter.course),
          ),
          body: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (filters.length > 1) _buildFilters(filters, filter),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: _controller.load,
                    child: _buildList(context, notes),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _buildFilters(List<_Filter> filters, _Filter selected) =>
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Row(
          spacing: 8,
          children: [
            for (final filter in filters)
              ChoicePill(
                key: Key(
                  'notes_filter_${filter.isAll ? 'all' : filter.course}',
                ),
                label: filter.isAll
                    ? tr('All', 'Semua')
                    : noteCourse(filter.course),
                isSelected: filter == selected,
                onTap: () => setState(() => _filter = filter),
              ),
          ],
        ),
      );

  Widget _buildList(BuildContext context, List<NoteItem> notes) {
    final error = _controller.errorMessage;
    final hidden = _controller.total - _controller.notes.length;
    final columns = MediaQuery.textScalerOf(context).scale(10) > 14 ? 1 : 2;
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      itemCount: (notes.length / _chunk).ceil() + 1,
      itemBuilder: (context, index) {
        final start = index * _chunk;
        if (start < notes.length) {
          return _Cards(
            controller: _controller,
            notes: notes.skip(start).take(_chunk).toList(),
            columns: columns,
            onOpen: widget.onOpenNote,
          );
        }
        if (error != null) {
          return NoticeCard(
            icon: LucideIcons.circleAlert,
            hue: JarvisHue.red,
            title: tr('Something went wrong', 'Ada yang gagal'),
            subtitle: error,
            action: tr('Try again', 'Coba lagi'),
            actionKey: const Key('notes_retry'),
            onAction: _controller.load,
          );
        }
        if (!_controller.hasLoaded) {
          return const Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (notes.isEmpty) {
          return Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              tr(
                'Nothing written yet. A note keeps text, lines to tick and '
                    'photos, for a course or for yourself. Add one with the '
                    'button below.',
                'Belum ada catatan. Catatan menyimpan teks, baris centang, '
                    'dan foto, untuk satu mata kuliah atau untuk Anda sendiri. '
                    'Tambahkan dengan tombol di bawah.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          );
        }
        return hidden > 0
            ? EmptyText(
                tr(
                  '$hidden older notes are not listed. Search finds them.',
                  '$hidden catatan lama tidak ditampilkan. Pencarian '
                      'menemukannya.',
                ),
              )
            : const SizedBox.shrink();
      },
    );
  }
}

/// Cards side by side, each in the column that is shorter.
class _Cards extends StatelessWidget {
  const _Cards({
    required this.controller,
    required this.notes,
    required this.columns,
    required this.onOpen,
  });

  final NotesController controller;
  final List<NoteItem> notes;
  final int columns;
  final ValueChanged<NoteItem> onOpen;

  /// About how many lines a card takes.
  int _size(NoteItem note) {
    int lines(String text, int width) =>
        text.split('\n').fold(0, (sum, line) => sum + 1 + line.length ~/ width);
    return 3 +
        lines(noteName(note), 16).clamp(1, 2) +
        (note.preview.isEmpty ? 0 : lines(note.preview, 20).clamp(1, 5)) +
        (note.ticksTotal > 0 ? 1 : 0) +
        (note.photoIds.isEmpty ? 0 : 4);
  }

  @override
  Widget build(BuildContext context) {
    final lists = [for (var i = 0; i < columns; i++) <NoteItem>[]];
    final sizes = List.filled(columns, 0);
    for (final note in notes) {
      final shortest = columns > 1 && sizes[1] < sizes[0] ? 1 : 0;
      lists[shortest].add(note);
      sizes[shortest] += _size(note);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        for (final list in lists)
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final note in list)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _NoteCard(
                      key: Key('note_${note.id}'),
                      controller: controller,
                      note: note,
                      onTap: () => onOpen(note),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({
    super.key,
    required this.controller,
    required this.note,
    required this.onTap,
  });

  final NotesController controller;
  final NoteItem note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      child: Material(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: HueTag(
                          noteCourse(note.course),
                          noteHue(note.course),
                        ),
                      ),
                    ),
                    if (note.isPinned)
                      Icon(
                        LucideIcons.pin,
                        size: 16,
                        semanticLabel: tr('Pinned', 'Disematkan'),
                        color: tokens.brandAccent,
                      ),
                  ],
                ),
                Text(
                  noteName(note),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium,
                ),
                if (note.preview.isNotEmpty)
                  Text(
                    note.preview,
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall,
                  ),
                if (note.ticksTotal > 0)
                  Text(
                    tr(
                      '${note.ticksDone} of ${note.ticksTotal} done',
                      '${note.ticksDone} dari ${note.ticksTotal} selesai',
                    ),
                    style: textTheme.bodySmall,
                  ),
                if (note.photoIds.firstOrNull case final photoId?)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(JarvisRadii.input),
                      child: SizedBox(
                        height: 74,
                        child: NotePhoto(
                          controller: controller,
                          noteId: note.id,
                          photoId: photoId,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
