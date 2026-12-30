import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/card_item.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../tasks/course_sheet.dart';
import 'cards_controller.dart';

/// Adds a deck, or changes [deck]. Gives back the stored one.
class DeckFormScreen extends StatefulWidget {
  const DeckFormScreen({
    super.key,
    required this.controller,
    required this.courses,
    this.deck,
  });

  final CardsController controller;
  final List<String> Function() courses;
  final CardDeck? deck;

  @override
  State<DeckFormScreen> createState() => _DeckFormScreenState();
}

class _DeckFormScreenState extends State<DeckFormScreen> {
  late final TextEditingController _name = TextEditingController(
    text: widget.deck?.name,
  );
  late String? _course = widget.deck?.course;
  String? _problem;
  bool _isSaving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickCourse() async {
    final course = await pickCourse(
      context,
      widget.courses(),
      _course,
      none: tr('No course', 'Tanpa mata kuliah'),
    );
    if (course != null && mounted) {
      setState(() => _course = course.isEmpty ? null : course);
    }
  }

  Future<void> _save() async {
    // A deck of a course needs no name of its own.
    final name = _name.text.trim().isEmpty ? _course : _name.text.trim();
    if (name == null) {
      setState(
        () => _problem = tr('Give the deck a name.', 'Isi nama deknya.'),
      );
      return;
    }
    setState(() {
      _isSaving = true;
      _problem = null;
    });
    try {
      final deck = await widget.controller.saveDeck(
        name: name,
        course: _course,
        id: widget.deck?.id,
      );
      if (mounted) {
        Navigator.of(context).pop(deck);
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _problem = error.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SubPage(
    title: widget.deck == null
        ? tr('New deck', 'Dek baru')
        : tr('Edit deck', 'Ubah dek'),
    button: MainButton(
      key: const Key('deck_save'),
      label: tr('Save', 'Simpan'),
      isBusy: _isSaving,
      onPressed: _save,
    ),
    children: [
      AppCard(
        title: tr('Name', 'Nama'),
        children: [
          CardField(
            key: const Key('deck_name'),
            controller: _name,
            autofocus: widget.deck == null,
            maxLength: 100,
            fontSize: 18,
            hint: _course ?? tr('Statistics', 'Statistika'),
          ),
        ],
      ),
      AppCard(
        children: [
          ValueRow(
            key: const Key('deck_course'),
            icon: LucideIcons.graduationCap,
            label: tr('Course', 'Mata kuliah'),
            value: _course ?? tr('None', 'Tidak ada'),
            onTap: _pickCourse,
          ),
        ],
      ),
      if (_problem case final problem?)
        Text(
          problem,
          key: const Key('deck_problem'),
          style: TextStyle(color: context.jarvis.semanticDanger),
        ),
    ],
  );
}
