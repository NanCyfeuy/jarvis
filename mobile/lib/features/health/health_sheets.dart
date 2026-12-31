import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/health_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../finance/finance_ui.dart';
import '../tasks/confirm_delete_dialog.dart';
import 'health_controller.dart';
import 'health_labels.dart';

/// The state that the sheets for a day share: the day, saving and deleting.
abstract class _EntryState<T extends StatefulWidget> extends State<T> {
  HealthController get controller;

  /// The day of the entry that is edited. Null for a new one.
  DateTime? get editedDay;

  late DateTime day = editedDay ?? controller.today;
  String? error;
  bool isSaving = false;

  Future<void> pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: day,
      firstDate: DateTime(2000),
      lastDate: controller.today,
    );
    if (picked != null && mounted) {
      setState(() => day = picked);
    }
  }

  /// Closes the sheet when [request] worked.
  Future<void> run(Future<bool> Function() request) async {
    if (isSaving) {
      return;
    }
    setState(() {
      isSaving = true;
      error = null;
    });
    final isDone = await request();
    if (!mounted) {
      return;
    }
    if (isDone) {
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        Navigator.of(context).pop();
      }
      return;
    }
    setState(() {
      isSaving = false;
      error =
          controller.errorMessage ??
          tr('That did not work. Try again.', 'Belum berhasil. Coba lagi.');
    });
  }

  Widget dayRow(String label) => ValueRow(
    key: const Key('health_day'),
    icon: LucideIcons.calendar,
    label: label,
    value: formatDay(day, now: controller.today),
    // The day of an entry is what it is known by.
    onTap: editedDay == null ? pickDay : null,
  );

  /// [kind] is what the entry is, such as a weight.
  Widget? deleteButton(String kind, Future<bool> Function() remove) =>
      editedDay == null
      ? null
      : IconButton(
          key: const Key('health_delete'),
          tooltip: tr('Delete', 'Hapus'),
          onPressed: isSaving
              ? null
              : () async {
                  final isSure = await confirmDelete(
                    context,
                    kind: kind,
                    name: formatDay(day, now: controller.today),
                  );
                  if (isSure && mounted) {
                    await run(remove);
                  }
                },
          icon: const Icon(LucideIcons.trash2, size: 22),
        );
}

/// From when until when the user slept.
class SleepSheet extends StatefulWidget {
  const SleepSheet({super.key, required this.controller, this.entry});

  final HealthController controller;
  final SleepEntry? entry;

  @override
  State<SleepSheet> createState() => _SleepSheetState();
}

class _SleepSheetState extends _EntryState<SleepSheet> {
  /// A new night starts with the times of the last one.
  late final SleepEntry? _model =
      widget.entry ?? controller.data?.sleep.firstOrNull;
  late TimeOfDay _start = parseClock(_model?.start ?? '22:00');
  late TimeOfDay _end = parseClock(_model?.end ?? '06:00');

  @override
  HealthController get controller => widget.controller;

  @override
  DateTime? get editedDay => widget.entry?.day;

  Future<void> _pick({required bool isStart}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? _start : _end,
    );
    if (picked != null && mounted) {
      setState(() => isStart ? _start = picked : _end = picked);
    }
  }

  Future<void> _save() async {
    if (_start == _end) {
      setState(
        () => error = tr(
          'The two times are the same.',
          'Jam tidur dan bangunnya sama.',
        ),
      );
      return;
    }
    await run(
      () => controller.saveSleep(day, clockText(_start), clockText(_end)),
    );
  }

  @override
  Widget build(BuildContext context) => SheetBody(
    title: tr('Sleep', 'Tidur'),
    action: deleteButton(
      tr('night', 'catatan tidur'),
      () => controller.removeSleep(day),
    ),
    error: error,
    button: SaveButton(
      key: const Key('health_save'),
      isSaving: isSaving,
      onPressed: _save,
    ),
    children: [
      AppCard(
        children: [
          dayRow(tr('Woke up on', 'Bangun pada')),
          ValueRow(
            key: const Key('sleep_start'),
            icon: LucideIcons.moon,
            label: tr('Asleep at', 'Tidur pukul'),
            value: formatClock(_start.hour, _start.minute),
            onTap: () => _pick(isStart: true),
          ),
          ValueRow(
            key: const Key('sleep_end'),
            icon: LucideIcons.sun,
            label: tr('Awake at', 'Bangun pukul'),
            value: formatClock(_end.hour, _end.minute),
            onTap: () => _pick(isStart: false),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Text(
        formatLength(minutesBetween(_start, _end)),
        key: const Key('sleep_length'),
        textAlign: TextAlign.center,
        style: Theme.of(
          context,
        ).textTheme.titleMedium?.copyWith(color: context.jarvis.textSecondary),
      ),
    ],
  );
}

class _KgField extends StatelessWidget {
  const _KgField({required this.controller, required this.onSubmitted});

  final TextEditingController controller;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) => TextField(
    key: const Key('health_kg'),
    controller: controller,
    autofocus: true,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [
      FilteringTextInputFormatter.allow(RegExp('[0-9.,]')),
      LengthLimitingTextInputFormatter(6),
    ],
    onSubmitted: (_) => onSubmitted(),
    decoration: sheetInput(
      context,
      tr('Kilograms', 'Kilogram'),
    ).copyWith(suffixText: 'kg'),
  );
}

String get _kgHint => tr(
  'Enter a weight from 20 to 500 kg, for example 64.2.',
  'Isi berat 20 sampai 500 kg, misalnya 64,2.',
);

class WeightSheet extends StatefulWidget {
  const WeightSheet({super.key, required this.controller, this.entry});

  final HealthController controller;
  final WeightEntry? entry;

  @override
  State<WeightSheet> createState() => _WeightSheetState();
}

class _WeightSheetState extends _EntryState<WeightSheet> {
  late final TextEditingController _kg = TextEditingController(
    text: widget.entry == null ? '' : formatKg(widget.entry!.kg),
  );

  @override
  HealthController get controller => widget.controller;

  @override
  DateTime? get editedDay => widget.entry?.day;

  @override
  void dispose() {
    _kg.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final kg = parseKg(_kg.text);
    if (kg == null) {
      setState(() => error = _kgHint);
      return;
    }
    await run(() => controller.saveWeight(day, kg));
  }

  @override
  Widget build(BuildContext context) => SheetBody(
    title: tr('Weight', 'Berat badan'),
    action: deleteButton(
      tr('weight', 'catatan berat'),
      () => controller.removeWeight(day),
    ),
    error: error,
    button: SaveButton(
      key: const Key('health_save'),
      isSaving: isSaving,
      onPressed: _save,
    ),
    children: [
      _KgField(controller: _kg, onSubmitted: _save),
      const SizedBox(height: 12),
      AppCard(children: [dayRow(tr('Date', 'Tanggal'))]),
    ],
  );
}

/// The target that the user chooses. The app proposes none.
class WeightTargetSheet extends StatefulWidget {
  const WeightTargetSheet({super.key, required this.controller});

  final HealthController controller;

  @override
  State<WeightTargetSheet> createState() => _WeightTargetSheetState();
}

class _WeightTargetSheetState extends _EntryState<WeightTargetSheet> {
  late final double? _target = controller.data?.weightTarget;
  late final TextEditingController _kg = TextEditingController(
    text: _target == null ? '' : formatKg(_target),
  );

  @override
  HealthController get controller => widget.controller;

  @override
  DateTime? get editedDay => null;

  @override
  void dispose() {
    _kg.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // An empty field takes the target away.
    final isEmpty = _kg.text.trim().isEmpty;
    final kg = parseKg(_kg.text);
    if (kg == null && !isEmpty) {
      setState(() => error = _kgHint);
      return;
    }
    await run(() => controller.saveWeightTarget(kg));
  }

  @override
  Widget build(BuildContext context) => SheetBody(
    title: tr('Target weight', 'Target berat badan'),
    error: error,
    button: SaveButton(
      key: const Key('health_save'),
      isSaving: isSaving,
      onPressed: _save,
    ),
    children: [
      _KgField(controller: _kg, onSubmitted: _save),
      const SizedBox(height: 8),
      Text(
        tr(
          'Optional. Leave it empty for no target.',
          'Boleh kosong bila tidak perlu target.',
        ),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}
