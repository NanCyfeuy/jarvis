import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../tasks/tasks_format.dart';
import 'notes_controller.dart';

/// Shows the main points of a note once [summarize] has them. Gives them back
/// when the user wants them in the note.
Future<String?> showNoteSummary(
  BuildContext context, {
  required Future<String> Function() summarize,
  required VoidCallback onOpenAiSettings,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _NoteSummarySheet(
    summarize: summarize,
    onOpenAiSettings: onOpenAiSettings,
  ),
);

class _NoteSummarySheet extends StatefulWidget {
  const _NoteSummarySheet({
    required this.summarize,
    required this.onOpenAiSettings,
  });

  final Future<String> Function() summarize;
  final VoidCallback onOpenAiSettings;

  @override
  State<_NoteSummarySheet> createState() => _NoteSummarySheetState();
}

class _NoteSummarySheetState extends State<_NoteSummarySheet> {
  late Future<String> _summary = widget.summarize();

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _summary,
    builder: (context, snapshot) {
      final isDone = snapshot.connectionState == ConnectionState.done;
      final summary = isDone ? snapshot.data : null;
      final error = isDone ? snapshot.error : null;
      return TasksSheetBody(
        footer: _buildButton(summary, error),
        children: [
          Text(
            tr('Summary', 'Ringkasan'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          if (error != null)
            Text(
              describeError(error),
              key: const Key('summary_error'),
              style: TextStyle(color: context.jarvis.semanticDanger),
            )
          else if (summary != null) ...[
            SelectableText(
              summary,
              key: const Key('summary_text'),
              style: Theme.of(
                context,
              ).textTheme.bodyLarge?.copyWith(height: 1.6),
            ),
            const SizedBox(height: 8),
            Text(
              tr(
                'Written by your AI model. Photos were not read.',
                'Ditulis oleh model AI Anda. Foto tidak ikut dibaca.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ] else
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      );
    },
  );

  Widget? _buildButton(String? summary, Object? error) {
    if (summary == null && error == null) {
      return null;
    }
    final needsModel =
        error is ApiException && error.code == 'LLM_NOT_CONFIGURED';
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: MainButton(
        key: const Key('summary_button'),
        label: summary != null
            ? tr('Add to the note', 'Tambahkan ke catatan')
            : needsModel
            ? tr('Set up an AI model', 'Atur model AI')
            : tr('Try again', 'Coba lagi'),
        onPressed: () {
          if (summary != null || needsModel) {
            Navigator.of(context).pop(summary);
            if (needsModel) {
              widget.onOpenAiSettings();
            }
          } else {
            setState(() {
              _summary = widget.summarize();
            });
          }
        },
      ),
    );
  }
}
