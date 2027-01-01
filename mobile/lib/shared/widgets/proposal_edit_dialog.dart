import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../features/finance/activity_widgets.dart' show categoryFor;
import '../../features/finance/finance_controller.dart';
import '../../features/finance/finance_ui.dart';
import '../../features/finance/wallet_choice.dart';
import '../../features/tasks/task_labels.dart';

/// Keys of a payload that can be corrected as they stand.
const List<String> _plainKeys = <String>[
  'to',
  'cc',
  'bcc',
  'subject',
  'body',
  'title',
  'summary',
  'content',
  'add_text',
  'deck',
  'course',
  'tx_type',
  'amount',
  'monthly_limit',
  'current_amount',
  'add_amount',
  'target_amount',
  'currency',
  'name',
  'person',
  'description',
  'wallet_id',
  'from_wallet_id',
  'to_wallet_id',
  'category',
  'priority',
  'frequency',
  'due_at',
  'remind_at',
  'recurrence_rule',
  'start',
  'end',
  'location',
  'note',
  'total',
  'promised_on',
  'next_due_on',
  'start_date',
  'end_date',
  'target_date',
  'text',
  'question',
  'answer',
  'average',
  'place',
  'notes',
  'start_time',
  'end_time',
  'remind_time',
  'occurred_at',
];

/// Actions whose `category` is a category of money.
const Set<String> _categoryActions = <String>{
  'record_transaction',
  'update_transaction',
  'create_recurring_transaction',
  'set_budget',
  'create_subscription',
  'update_subscription',
};

const Set<String> _walletKeys = <String>{
  'wallet_id',
  'from_wallet_id',
  'to_wallet_id',
};

const Set<String> _timeKeys = <String>{
  'due_at',
  'remind_at',
  'occurred_at',
  'start',
  'end',
  'start_time',
  'end_time',
  'remind_time',
  'promised_on',
  'next_due_on',
  'start_date',
  'end_date',
  'target_date',
};

const Set<String> _clearableTimeKeys = <String>{
  'due_at',
  'remind_at',
  'remind_time',
  'end_date',
  'promised_on',
  'target_date',
};

const Set<String> _numericKeys = <String>{
  'amount',
  'monthly_limit',
  'target_amount',
  'current_amount',
  'add_amount',
};

const Set<String> _emptyMeansNone = <String>{
  'cc',
  'bcc',
  'recurrence_rule',
  'location',
  'description',
  'notes',
};

bool _needsWalletAndCategory(String actionType) =>
    actionType == 'record_transaction' ||
    actionType == 'create_recurring_transaction';

/// The fields of the form for an action. Wallets and categories can only be
/// chosen when their lists can be read.
List<String> proposalEditKeys(
  String actionType,
  Map<String, dynamic> payload, {
  required bool hasFinance,
}) {
  // One that deletes has nothing to correct, only things that it names.
  if (actionType.startsWith('delete_')) {
    return const <String>[];
  }
  // What a goal counts is chosen in its form; only its name is a plain text.
  if (actionType.endsWith('_own_goal')) {
    return [if (payload['name'] is String) 'name'];
  }
  if (actionType == 'propose_task_breakdown') {
    final isNew = payload['parent_task_id'] == null;
    return [
      if (payload['tasks'] is List) ...[
        'project_title',
        if (isNew)
          for (final key in ['description', 'priority', 'due_at'])
            if (payload[key] != null) key,
        'tasks',
      ],
    ];
  }
  final hasWallet =
      payload.containsKey('wallet_id') || _needsWalletAndCategory(actionType);
  final always = <String>{
    if (_needsWalletAndCategory(actionType)) ...[
      'wallet_id',
      'category',
      'notes',
    ],
    if (actionType == 'record_transaction') ...['description', 'occurred_at'],
  };
  return [
    for (final key in _plainKeys)
      if ((payload.containsKey(key) || always.contains(key)) &&
          payload[key] is! Map &&
          payload[key] is! List &&
          (hasFinance || !_walletKeys.contains(key)) &&
          (key != 'category' ||
              (hasFinance && _categoryActions.contains(actionType))) &&
          // It follows from the wallet.
          (key != 'currency' ||
              !(hasWallet || actionType == 'update_transaction')))
        key,
  ];
}

String _label(String key, String actionType) => switch (key) {
  'to' => tr('To', 'Kepada'),
  'cc' => 'CC',
  'bcc' => 'BCC',
  'subject' => tr('Subject', 'Subjek'),
  'body' => tr('Body', 'Isi'),
  'title' => tr('Title', 'Judul'),
  'project_title' => tr('Main task', 'Tugas utama'),
  'summary' => tr('Summary', 'Ringkasan'),
  'content' => tr('Content', 'Isi'),
  'add_text' => tr('Text to add', 'Teks tambahan'),
  'deck' => tr('Deck', 'Dek'),
  // A class or a grade names its course; elsewhere it only sorts things.
  'course' when actionType == 'set_grade' || actionType.endsWith('_class') =>
    tr('Course', 'Mata pelajaran'),
  'course' => tr('Category', 'Kategori'),
  'start' => tr('Start', 'Mulai'),
  'end' => tr('End', 'Selesai'),
  'location' => tr('Location', 'Lokasi'),
  'description' => tr('Description', 'Keterangan'),
  'due_at' => tr('Deadline', 'Tenggat'),
  'remind_at' => tr('Remind at', 'Diingatkan'),
  'recurrence_rule' => tr('Repeat Rule', 'Aturan ulang'),
  'priority' => tr('Priority', 'Prioritas'),
  'frequency' => tr('Repeats', 'Berulang'),
  'category' => tr('Category', 'Kategori'),
  'wallet_id' => tr('Wallet', 'Dompet'),
  'from_wallet_id' => tr('From wallet', 'Dari dompet'),
  'to_wallet_id' => tr('To wallet', 'Ke dompet'),
  'tx_type' => tr('Type', 'Jenis'),
  'amount' => tr('Amount', 'Jumlah'),
  'monthly_limit' => tr('Monthly Limit', 'Batas per bulan'),
  'current_amount' => tr('Current Amount', 'Jumlah sekarang'),
  'add_amount' => tr('Add Amount', 'Tambahan'),
  'target_amount' => tr('Target Amount', 'Target'),
  'currency' => tr('Currency', 'Mata uang'),
  'name' => tr('Name', 'Nama'),
  'person' => tr('Who', 'Siapa'),
  'note' || 'notes' => tr('Note', 'Catatan'),
  'total' => tr('Whole bill', 'Seluruh tagihan'),
  'promised_on' => tr('Promised for', 'Janji kembali'),
  'next_due_on' => tr('Next date', 'Tanggal berikutnya'),
  'start_date' => tr('First date', 'Tanggal mulai'),
  'end_date' => tr('Last date', 'Tanggal akhir'),
  'target_date' => tr('Target date', 'Tanggal target'),
  'text' => tr('Text', 'Isi'),
  'question' => tr('Question', 'Pertanyaan'),
  'answer' => tr('Answer', 'Jawaban'),
  'average' => tr('Target average', 'Target IPK'),
  'place' => tr('Place', 'Tempat'),
  'start_time' => tr('Start', 'Mulai'),
  'end_time' => tr('End', 'Selesai'),
  'remind_time' => tr('Reminder', 'Pengingat'),
  'occurred_at' => tr('Time', 'Waktu'),
  _ => key,
};

/// What there is to choose from for a key with fixed values.
Map<String, String>? _choices(String key) => switch (key) {
  'tx_type' => {
    'expense': tr('Expense', 'Pengeluaran'),
    'income': tr('Income', 'Pemasukan'),
  },
  'priority' => {
    for (final value in ['low', 'medium', 'high', 'urgent'])
      value: taskPriorityLabel(value),
  },
  'frequency' => {
    'daily': tr('Daily', 'Harian'),
    'weekly': tr('Weekly', 'Mingguan'),
    'monthly': tr('Monthly', 'Bulanan'),
    'yearly': tr('Yearly', 'Tahunan'),
  },
  _ => null,
};

enum _Shape { date, clock, dateTime }

/// How a time is written, which is kept when it is changed.
_Shape _shapeOf(String key, Object? value) {
  final text = value?.toString() ?? '';
  if (RegExp(r'^\d{1,2}:\d{2}').hasMatch(text) ||
      (text.isEmpty && key.endsWith('_time'))) {
    return _Shape.clock;
  }
  if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text) ||
      (text.isEmpty && (key.endsWith('_on') || key.endsWith('_date')) &&
          key != 'target_date')) {
    return _Shape.date;
  }
  return _Shape.dateTime;
}

String _two(int number) => number.toString().padLeft(2, '0');

/// Buttons that open the pickers for a date, a time or both.
class _WhenField extends StatelessWidget {
  const _WhenField({
    super.key,
    required this.name,
    required this.label,
    required this.shape,
    required this.value,
    required this.onChanged,
    this.canClear = false,
    this.error,
  });

  /// The end of the keys of the buttons.
  final String name;
  final String label;
  final _Shape shape;
  final String? value;
  final ValueChanged<String?> onChanged;
  final bool canClear;
  final String? error;

  DateTime? get _moment {
    final text = value ?? '';
    if (shape != _Shape.clock) {
      return DateTime.tryParse(text)?.toLocal();
    }
    final parts = text.split(':');
    final hour = int.tryParse(parts.first);
    final minute = parts.length > 1 ? int.tryParse(parts[1]) : null;
    return hour == null || minute == null
        ? null
        : DateTime(2000, 1, 1, hour, minute);
  }

  String _written(DateTime moment) => switch (shape) {
    _Shape.date =>
      '${moment.year}-${_two(moment.month)}-${_two(moment.day)}',
    _Shape.clock => '${_two(moment.hour)}:${_two(moment.minute)}',
    _Shape.dateTime => moment.toUtc().toIso8601String(),
  };

  Future<void> _pickDate(BuildContext context) async {
    final old = _moment ?? DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: old,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (day != null) {
      onChanged(
        _written(
          DateTime(day.year, day.month, day.day, old.hour, old.minute),
        ),
      );
    }
  }

  Future<void> _pickTime(BuildContext context) async {
    final old = _moment ?? DateTime.now();
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(old),
    );
    if (time != null) {
      onChanged(
        _written(
          DateTime(old.year, old.month, old.day, time.hour, time.minute),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final moment = _moment;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          runSpacing: JarvisSpacing.buttonGap,
          children: [
            if (shape != _Shape.clock)
              OutlinedButton.icon(
                key: Key('action_edit_date_$name'),
                onPressed: () => _pickDate(context),
                icon: const Icon(LucideIcons.calendarDays, size: 16),
                label: Text(
                  moment == null
                      ? tr('Date', 'Tanggal')
                      : localizations.formatMediumDate(moment),
                ),
              ),
            if (shape != _Shape.date)
              OutlinedButton.icon(
                key: Key('action_edit_time_$name'),
                onPressed: () => _pickTime(context),
                icon: const Icon(LucideIcons.clock, size: 16),
                label: Text(
                  moment == null
                      ? tr('Time', 'Jam')
                      : localizations.formatTimeOfDay(
                          TimeOfDay.fromDateTime(moment),
                          alwaysUse24HourFormat:
                              MediaQuery.alwaysUse24HourFormatOf(context),
                        ),
                ),
              ),
            if (canClear && value != null)
              TextButton(
                key: Key('action_edit_clear_$name'),
                onPressed: () => onChanged(null),
                child: Text(tr('Clear', 'Kosongkan')),
              ),
          ],
        ),
        ErrorText(error, top: 4),
      ],
    );
  }
}

class _Step {
  _Step(Object? entry)
    : fields = entry is Map
          ? entry.map((key, value) => MapEntry(key.toString(), value))
          : <String, dynamic>{},
      title = TextEditingController(
        text: entry is Map
            ? entry['title']?.toString() ?? ''
            : entry?.toString() ?? '',
      );

  /// Everything the step holds, also what the form does not show.
  final Map<String, dynamic> fields;
  final TextEditingController title;
}

/// Corrects an action before it is approved. Pops the payload to approve.
class EditProposalDialog extends StatefulWidget {
  const EditProposalDialog({
    super.key,
    required this.proposalId,
    required this.actionType,
    required this.payload,
    this.newFinance,
  });

  final String proposalId;
  final String actionType;
  final Map<String, dynamic> payload;

  /// Reads the wallets and categories of the user.
  final FinanceController Function()? newFinance;

  @override
  State<EditProposalDialog> createState() => _EditProposalDialogState();
}

class _EditProposalDialogState extends State<EditProposalDialog> {
  late final List<String> _keys;
  final Map<String, TextEditingController> _texts = {};
  final Map<String, String> _initialTexts = {};

  /// Of the fields that are chosen and not typed.
  final Map<String, Object?> _chosen = {};
  final List<_Step> _steps = [];
  final List<_Step> _removed = [];
  final Map<String, String> _errors = {};
  FinanceController? _finance;

  String get _id => widget.proposalId;

  bool _isChosen(String key) =>
      _walletKeys.contains(key) ||
      key == 'category' ||
      _timeKeys.contains(key) ||
      _choices(key) != null;

  @override
  void initState() {
    super.initState();
    _keys = proposalEditKeys(
      widget.actionType,
      widget.payload,
      hasFinance: widget.newFinance != null,
    );
    for (final key in _keys) {
      final value = widget.payload[key];
      if (key == 'tasks') {
        _steps.addAll([for (final entry in value as List) _Step(entry)]);
      } else if (_isChosen(key)) {
        _chosen[key] = value;
      } else {
        final text = value is double && value == value.roundToDouble()
            ? value.toStringAsFixed(0)
            : value?.toString() ?? '';
        _initialTexts[key] = text;
        _texts[key] = TextEditingController(text: text);
      }
    }
    if (_keys.any((key) => _walletKeys.contains(key) || key == 'category')) {
      _finance = widget.newFinance?.call()?..load();
    }
  }

  @override
  void dispose() {
    for (final controller in _texts.values) {
      controller.dispose();
    }
    for (final step in [..._steps, ..._removed]) {
      step.title.dispose();
    }
    _finance?.dispose();
    super.dispose();
  }

  String get _txType =>
      widget.actionType == 'set_budget'
      ? 'expense'
      : (_chosen['tx_type'] ?? widget.payload['tx_type'])?.toString() ??
            'expense';

  void _choose(String key, Object? value) {
    setState(() {
      _chosen[key] = value;
      _errors.remove(key);
      final category = _chosen['category'];
      if (key == 'tx_type' && category != null) {
        final categories = _finance?.categories ?? const [];
        if (categories.any(
          (c) => c.key == category && !c.appliesTo(value.toString()),
        )) {
          _chosen['category'] = null;
        }
      }
    });
  }

  String? _check(String key) {
    final required = tr(
      '${_label(key, widget.actionType)} is required.',
      '${_label(key, widget.actionType)} wajib diisi.',
    );
    if (_isChosen(key)) {
      final value = _chosen[key];
      if (_needsWalletAndCategory(widget.actionType) &&
          (key == 'wallet_id' || key == 'category') &&
          value == null) {
        return required;
      }
      if (key == 'to_wallet_id' && value == _chosen['from_wallet_id']) {
        return tr(
          'Choose two different wallets.',
          'Pilih dua dompet yang berbeda.',
        );
      }
      if (_timeKeys.contains(key) &&
          value != null &&
          _shapeOf(key, value) == _Shape.dateTime &&
          DateTime.tryParse(value.toString()) == null) {
        return tr('Pick a date and time.', 'Pilih tanggal dan jam.');
      }
      return null;
    }
    final raw = _texts[key]!.text;
    final text = raw.trim();
    if (text.isEmpty &&
        (key == 'to' ||
            key == 'subject' ||
            key == 'project_title' ||
            (key == 'description' &&
                _needsWalletAndCategory(widget.actionType)))) {
      return required;
    }
    if (const {'to', 'cc', 'bcc', 'subject'}.contains(key) &&
        (raw.contains('\r') || raw.contains('\n'))) {
      return tr(
        'Must be a single line without line breaks.',
        'Harus satu baris saja.',
      );
    }
    if (_numericKeys.contains(key)) {
      final number = parseAmount(text);
      if (key == 'add_amount') {
        return number == null
            ? tr('Enter a valid number.', 'Isi angka yang benar.')
            : null;
      }
      if (key == 'current_amount') {
        return number == null || number < 0
            ? tr('Enter a number 0 or greater.', 'Isi angka 0 atau lebih.')
            : null;
      }
      return number == null || number <= 0
          ? tr('Enter a number greater than 0.', 'Isi angka lebih dari 0.')
          : null;
    }
    return null;
  }

  /// The payload with what was changed in the form.
  Map<String, dynamic> _edited() {
    final payload = Map<String, dynamic>.from(widget.payload);
    for (final MapEntry(key: key, value: controller) in _texts.entries) {
      if (controller.text == _initialTexts[key]) {
        continue;
      }
      final text = controller.text.trim();
      if (_numericKeys.contains(key)) {
        payload[key] = parseAmount(text);
      } else {
        payload[key] = text.isEmpty && _emptyMeansNone.contains(key)
            ? null
            : text;
      }
    }
    for (final MapEntry(:key, :value) in _chosen.entries) {
      if (value == widget.payload[key]) {
        continue;
      }
      payload[key] = value;
      if (_walletKeys.contains(key)) {
        final wallet = _finance?.wallets
            .where((item) => item.id == value)
            .firstOrNull;
        payload[key.replaceFirst('_id', '_name')] = wallet?.name;
        if (key == 'wallet_id' &&
            wallet != null &&
            payload.containsKey('currency')) {
          payload['currency'] = wallet.currency;
        }
      }
    }
    if (_keys.contains('tasks')) {
      payload['tasks'] = [
        for (final step in _steps)
          {...step.fields, 'title': step.title.text.trim()},
      ];
    }
    return payload;
  }

  void _confirm() {
    _errors.clear();
    for (final key in _keys) {
      if (key == 'tasks') {
        if (_steps.isEmpty) {
          _errors[key] = tr(
            'Keep at least one step.',
            'Sisakan minimal satu langkah.',
          );
        } else if (_steps.any((step) => step.title.text.trim().isEmpty)) {
          _errors[key] = tr(
            'Every step needs a title.',
            'Setiap langkah perlu judul.',
          );
        }
      } else if (_check(key) case final error?) {
        _errors[key] = error;
      }
    }
    if (_errors.isEmpty) {
      Navigator.of(context).pop(_edited());
    } else {
      setState(() {});
    }
  }

  Widget _textField(String key) {
    final isLong = key == 'body';
    final isMedium = key == 'content' || key == 'description';
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: TextField(
        key: Key('action_edit_field_${key}_$_id'),
        controller: _texts[key],
        keyboardType: _numericKeys.contains(key)
            ? const TextInputType.numberWithOptions(decimal: true)
            : null,
        minLines: isLong
            ? 4
            : isMedium
            ? 2
            : 1,
        maxLines: isLong
            ? 8
            : isMedium
            ? 4
            : 1,
        decoration: InputDecoration(
          labelText: _label(key, widget.actionType),
          hintText: switch (key) {
            'to' || 'cc' || 'bcc' => 'name@example.com',
            'recurrence_rule' => 'FREQ=DAILY, FREQ=WEEKLY, FREQ=MONTHLY',
            _ => null,
          },
          errorText: _errors[key],
          errorMaxLines: 3,
        ),
        onChanged: (_) {
          if (_errors.containsKey(key)) {
            setState(() => _errors.remove(key));
          }
        },
      ),
    );
  }

  Widget _section(String key, Widget child) => Column(
    key: Key('action_edit_field_${key}_$_id'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      FieldLabel(_label(key, widget.actionType)),
      child,
      ErrorText(_errors[key], top: 4),
    ],
  );

  Widget _missing(String message) => ErrorText(message, top: 4);

  Widget _walletField(String key) {
    final finance = _finance!;
    return _section(
      key,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          WalletChips(
            controller: finance,
            selectedId: _chosen[key]?.toString(),
            onSelected: (id) => _choose(key, id),
          ),
          if (_chosen[key] == null && _errors[key] == null)
            _missing(tr('No wallet chosen yet.', 'Dompet belum dipilih.')),
        ],
      ),
    );
  }

  Widget _categoryField() {
    final chosen = _chosen['category']?.toString();
    return _section(
      'category',
      ListenableBuilder(
        listenable: _finance!,
        builder: (context, _) {
          final all = _finance!.categories;
          final isBudget = widget.actionType == 'set_budget';
          final shown = [
            for (final category in all)
              if (category.appliesTo(_txType)) category,
          ];
          if (chosen != null &&
              chosen != 'overall' &&
              !shown.any((category) => category.key == chosen)) {
            shown.add(categoryFor(all, chosen, kind: _txType));
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: JarvisSpacing.buttonGap,
                children: [
                  if (isBudget)
                    OptionChip(
                      key: const Key('action_edit_category_overall'),
                      label: tr('All spending', 'Semua pengeluaran'),
                      selected: chosen == 'overall',
                      onSelected: () => _choose('category', 'overall'),
                    ),
                  for (final FinanceCategoryItem category in shown)
                    OptionChip(
                      key: Key('action_edit_category_${category.key}'),
                      label: category.name,
                      icon: categoryIconData(category.icon),
                      iconColor: apiInk(context, category.color),
                      selected: chosen == category.key,
                      onSelected: () => _choose('category', category.key),
                    ),
                ],
              ),
              if (chosen == null && _errors['category'] == null)
                _missing(
                  tr('No category chosen yet.', 'Kategori belum dipilih.'),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _field(String key) {
    if (key == 'tasks') {
      return _stepsField();
    }
    if (_walletKeys.contains(key)) {
      return _walletField(key);
    }
    if (key == 'category') {
      return _categoryField();
    }
    if (_choices(key) case final choices?) {
      return _section(
        key,
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (final choice in choices.entries)
              OptionChip(
                key: Key('action_edit_${key}_${choice.key}_$_id'),
                label: choice.value,
                selected: _chosen[key] == choice.key,
                onSelected: () => _choose(key, choice.key),
              ),
          ],
        ),
      );
    }
    if (_timeKeys.contains(key)) {
      return _WhenField(
        key: Key('action_edit_field_${key}_$_id'),
        name: '${key}_$_id',
        label: _label(key, widget.actionType),
        shape: _shapeOf(key, widget.payload[key]),
        value: _chosen[key]?.toString(),
        canClear: _clearableTimeKeys.contains(key),
        error: _errors[key],
        onChanged: (value) {
          if (mounted) {
            _choose(key, value);
          }
        },
      );
    }
    return _textField(key);
  }

  Widget _stepsField() {
    final tokens = context.jarvis;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (index, step) in _steps.indexed) ...[
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: Key('action_edit_step_title_${index}_$_id'),
                  controller: step.title,
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: tr(
                      'Step ${index + 1}',
                      'Langkah ${index + 1}',
                    ),
                  ),
                ),
              ),
              IconButton(
                key: Key('action_edit_step_remove_${index}_$_id'),
                tooltip: tr('Remove step', 'Hapus langkah'),
                onPressed: () => setState(() {
                  _removed.add(_steps.removeAt(index));
                  _errors.remove('tasks');
                }),
                color: tokens.semanticDanger,
                icon: const Icon(LucideIcons.trash2, size: 18),
              ),
            ],
          ),
          _WhenField(
            name: 'step${index}_$_id',
            label: _label('due_at', widget.actionType),
            shape: _shapeOf('due_at', step.fields['due_at']),
            value: step.fields['due_at']?.toString(),
            canClear: true,
            onChanged: (value) {
              if (mounted) {
                setState(() {
                  if (value == null) {
                    step.fields.remove('due_at');
                  } else {
                    step.fields['due_at'] = value;
                  }
                });
              }
            },
          ),
        ],
        const SizedBox(height: 8),
        TextButton.icon(
          key: Key('action_edit_step_add_$_id'),
          onPressed: () => setState(() {
            _steps.add(_Step(null));
            _errors.remove('tasks');
          }),
          icon: const Icon(LucideIcons.plus, size: 16),
          label: Text(tr('Add step', 'Tambah langkah')),
        ),
        if (_removed.any((step) => step.fields['task_id'] != null))
          Text(
            tr(
              'A task that exists already is not deleted, only left as it is.',
              'Tugas yang sudah ada tidak dihapus, hanya dibiarkan.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ErrorText(_errors['tasks'], top: 4),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final finance = _finance;

    return AlertDialog(
      backgroundColor: tokens.bgSurface,
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Edit before approving', 'Ubah sebelum disetujui'),
                style: textTheme.titleMedium,
              ),
              if (finance != null)
                ListenableBuilder(
                  listenable: finance,
                  builder: (context, _) => finance.errorMessage == null
                      ? const SizedBox.shrink()
                      : TextButton(
                          onPressed: finance.load,
                          child: Text(
                            tr('Reload wallets', 'Muat ulang dompet'),
                          ),
                        ),
                ),
              for (final key in _keys) _field(key),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel', 'Batal')),
        ),
        FilledButton(
          key: Key('action_edit_confirm_$_id'),
          onPressed: _confirm,
          child: Text(tr('Approve Edited', 'Setujui perubahan')),
        ),
      ],
    );
  }
}
