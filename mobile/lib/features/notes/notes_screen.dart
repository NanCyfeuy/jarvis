import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/note_item.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../finance/activity_widgets.dart' show confirmDelete;
import '../tasks/course_sheet.dart';
import '../tasks/task_labels.dart';
import 'note_colors.dart';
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
    this.onDeleted,
  });

  final NotesController controller;

  /// Opens a note, or without one a new note for the course.
  final void Function(NoteItem? note, {String? course}) onOpenNote;
  final VoidCallback onSearch;

  /// Notes that were deleted here, several at once.
  final ValueChanged<List<String>>? onDeleted;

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

  /// The notes that were picked by a long press.
  final Set<String> _selected = {};

  NotesController get _controller => widget.controller;

  @override
  void dispose() {
    // The next visit starts at the list, and nothing is told while closing.
    final controller = _controller;
    Future.microtask(() => controller.showsArchive = false);
    super.dispose();
  }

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

  void _showArchive(bool shows) {
    setState(() {
      _selected.clear();
      _filter = _all;
    });
    _controller.showsArchive = shows;
    _controller.load();
  }

  void _toggle(NoteItem note) => setState(() {
    if (!_selected.remove(note.id)) {
      _selected.add(note.id);
    }
  });

  void _say(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  /// Does [change] to each note, one after the other, and reads the list anew.
  /// Returns those it was done to.
  Future<List<String>> _apply(
    List<NoteItem> notes,
    Future<void> Function(NoteItem note) change,
  ) async {
    setState(_selected.clear);
    final done = <String>[];
    try {
      for (final note in notes) {
        await change(note);
        done.add(note.id);
      }
    } catch (error) {
      _say(describeError(error));
    }
    await _controller.load();
    return done;
  }

  Future<List<String>> _set(
    List<NoteItem> notes,
    Map<String, dynamic> fields,
  ) => _apply(notes, (note) => _controller.save(fields, id: note.id));

  Future<void> _archive(List<NoteItem> notes, {required bool archives}) async {
    final controller = _controller;
    final messenger = ScaffoldMessenger.of(context);
    final done = await _set(notes, {'is_archived': archives});
    if (!mounted || done.isEmpty) {
      return;
    }
    final count = done.length;
    showUndoBar(
      messenger,
      archives
          ? tr(
              count == 1 ? 'Note archived' : '$count notes archived',
              '$count catatan diarsipkan',
            )
          : tr(
              count == 1 ? 'Note brought back' : '$count notes brought back',
              '$count catatan dikembalikan',
            ),
      onUndo: () async {
        try {
          for (final id in done) {
            await controller.save({'is_archived': !archives}, id: id);
          }
        } catch (error) {
          messenger.showSnackBar(
            SnackBar(content: Text(describeError(error))),
          );
        }
        await controller.load();
      },
    );
  }

  Future<void> _delete(List<NoteItem> notes) async {
    final count = notes.length;
    final isSure = await confirmDelete(
      context,
      title: tr(
        count == 1 ? 'Delete 1 note?' : 'Delete $count notes?',
        'Hapus $count catatan?',
      ),
      message: tr(
        'Their photos and reminders go with them. This cannot be undone.',
        'Foto dan pengingatnya ikut terhapus dan tidak bisa dikembalikan.',
      ),
      confirmKey: const Key('confirm_delete_button'),
    );
    if (!isSure || !mounted) {
      return;
    }
    final done = await _apply(notes, (note) => _controller.remove(note.id));
    widget.onDeleted?.call(done);
  }

  Future<void> _color(List<NoteItem> notes) async {
    final picked = await pickNoteColor(context, null);
    if (picked != null && mounted) {
      await _set(notes, {'color': picked.isEmpty ? null : picked});
    }
  }

  Future<void> _move(List<NoteItem> notes) async {
    // A project of tasks can have the same name as having no course.
    final none = noteCourse(null);
    bool isNone(String course) => course.toLowerCase() == none.toLowerCase();
    final picked = await pickCourse(
      context,
      _controller.courses.where((course) => !isNone(course)).toList(),
      null,
      none: none,
    );
    if (picked != null && mounted) {
      await _set(notes, {
        'course': picked.isEmpty || isNone(picked) ? null : picked,
      });
    }
  }

  PreferredSizeWidget _buildSelectionBar(List<NoteItem> notes) {
    final isArchive = _controller.showsArchive;
    final allPinned = notes.every((note) => note.isPinned);
    return SubPageBar(
      title: '${notes.length}',
      actions: [
        IconButton(
          key: const Key('notes_pin'),
          tooltip: allPinned ? tr('Unpin', 'Lepas sematan') : tr('Pin', 'Sematkan'),
          onPressed: () => _set(notes, {'is_pinned': !allPinned}),
          icon: Icon(
            allPinned ? LucideIcons.pinOff : LucideIcons.pin,
            size: 22,
          ),
        ),
        IconButton(
          key: const Key('notes_shelve'),
          tooltip: isArchive
              ? tr('Bring back from archive', 'Keluarkan dari arsip')
              : tr('Archive', 'Arsipkan'),
          onPressed: () => _archive(notes, archives: !isArchive),
          icon: Icon(
            isArchive ? LucideIcons.archiveRestore : LucideIcons.archive,
            size: 22,
          ),
        ),
        PopupMenuButton<ValueChanged<List<NoteItem>>>(
          key: const Key('notes_menu'),
          tooltip: tr('More', 'Lainnya'),
          icon: const Icon(LucideIcons.ellipsisVertical, size: 22),
          onSelected: (action) => action(notes),
          itemBuilder: (context) => [
            PopupMenuItem(
              key: const Key('notes_color'),
              value: _color,
              child: Text(tr('Colour', 'Warna')),
            ),
            PopupMenuItem(
              key: const Key('notes_course'),
              value: _move,
              child: Text(tr('Change the category', 'Ganti kategori')),
            ),
            PopupMenuItem(
              key: const Key('notes_delete'),
              value: _delete,
              child: Text(tr('Delete', 'Hapus')),
            ),
          ],
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final isArchive = _controller.showsArchive;
      final all = isArchive ? _controller.archived : _controller.notes;
      final courses = distinctCourses(all.map((note) => note.course ?? ''));
      final filters = <_Filter>[
        _all,
        for (final course in courses) (isAll: false, course: course),
        if (courses.isNotEmpty && all.any((note) => note.course == null))
          (isAll: false, course: null),
      ];
      // The last note of a course may have gone.
      final filter = filters.contains(_filter) ? _filter : _all;
      final notes = [
        for (final note in all)
          if (_isShown(note, filter)) note,
      ];
      final selected = [
        for (final note in notes)
          if (_selected.contains(note.id)) note,
      ];
      return PopScope(
        canPop: selected.isEmpty && !isArchive,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) {
            return;
          }
          if (selected.isEmpty) {
            _showArchive(false);
          } else {
            setState(_selected.clear);
          }
        },
        child: AddButtonScope(
          page: filter,
          builder: (context, isShown) => Scaffold(
            appBar: selected.isNotEmpty
                ? _buildSelectionBar(selected)
                : SubPageBar(
                  title: isArchive
                      ? tr('Archive', 'Arsip')
                      : tr('Notes', 'Catatan'),
                  actions: [
                    if (!isArchive)
                      IconButton(
                        key: const Key('notes_archive'),
                        tooltip: tr('Archive', 'Arsip'),
                        onPressed: () => _showArchive(true),
                        icon: const Icon(LucideIcons.archive, size: 22),
                      ),
                    IconButton(
                      key: const Key('notes_search'),
                      tooltip: tr('Search notes', 'Cari catatan'),
                      onPressed: widget.onSearch,
                      icon: const Icon(LucideIcons.search, size: 22),
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
            floatingActionButton: isArchive || selected.isNotEmpty
                ? null
                : AddButton(
                    key: const Key('notes_add'),
                    isShown: isShown,
                    tooltip: tr('New note', 'Catatan baru'),
                    onPressed: () =>
                        widget.onOpenNote(null, course: filter.course),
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
                onTap: () => setState(() {
                  _filter = filter;
                  _selected.clear();
                }),
              ),
          ],
        ),
      );

  Widget _buildList(BuildContext context, List<NoteItem> notes) {
    final error = _controller.errorMessage;
    final isArchive = _controller.showsArchive;
    final hidden = isArchive
        ? 0
        : _controller.total - _controller.notes.length;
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
            selected: _selected,
            onOpen: (note) =>
                _selected.isEmpty ? widget.onOpenNote(note) : _toggle(note),
            onSelect: _toggle,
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
              isArchive
                  ? tr('The archive is empty.', 'Arsip masih kosong.')
                  : tr(
                'Nothing written yet. A note keeps text, lines to tick and '
                    'photos, in a category or for yourself. Add one with the '
                    'button below.',
                'Belum ada catatan. Catatan menyimpan teks, baris centang, '
                    'dan foto, untuk satu kategori atau untuk Anda sendiri. '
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
    required this.selected,
    required this.onOpen,
    required this.onSelect,
  });

  final NotesController controller;
  final List<NoteItem> notes;
  final int columns;
  final Set<String> selected;
  final ValueChanged<NoteItem> onOpen;
  final ValueChanged<NoteItem> onSelect;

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
                      isSelected: selected.contains(note.id),
                      onTap: () => onOpen(note),
                      onLongPress: () => onSelect(note),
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
    required this.isSelected,
    required this.onTap,
    required this.onLongPress,
  });

  final NotesController controller;
  final NoteItem note;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: isSelected,
      child: Material(
        color: noteTint(context, tokens.bgSurface, note.color),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(JarvisRadii.card),
          side: isSelected
              ? BorderSide(color: tokens.brandAccent, width: 2)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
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
