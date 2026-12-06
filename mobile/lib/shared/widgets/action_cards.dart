import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/theme.dart';

class ApprovalActionCard extends StatelessWidget {
  const ApprovalActionCard({
    super.key,
    required this.proposalId,
    required this.actionType,
    required this.title,
    required this.riskLevel,
    required this.payload,
    required this.status,
    this.timestampLabel,
    this.isBusy = false,
    required this.onApprove,
    required this.onEditApprove,
    required this.onReject,
  });

  final String proposalId;
  final String actionType;
  final String title;
  final String riskLevel;
  final Map<String, dynamic> payload;
  final String status;
  final String? timestampLabel;
  final bool isBusy;
  final Future<void> Function() onApprove;
  final Future<void> Function(Map<String, dynamic> overridePayload)
      onEditApprove;
  final Future<void> Function() onReject;

  static const List<String> _structuredEditKeys = <String>[
    'title',
    'content',
    'due_at',
    'remind_at',
    'priority',
    'category',
  ];

  bool get _isDestructive => actionType.startsWith('delete_');
  bool get _isBatchProposal => actionType == 'propose_task_breakdown';

  String _structuredFieldLabel(String key) {
    return switch (key) {
      'title' => 'Title',
      'content' => 'Content',
      'due_at' => 'Due At (ISO-8601)',
      'remind_at' => 'Remind At (ISO-8601)',
      'priority' => 'Priority',
      'category' => 'Category',
      _ => key,
    };
  }

  String? _structuredFieldHint(String key) {
    return switch (key) {
      'due_at' || 'remind_at' => 'YYYY-MM-DDTHH:MM:SSZ',
      'priority' => 'low, medium, high, urgent',
      _ => null,
    };
  }

  List<String> _extractTaskTitles() {
    final rawTasks = payload['tasks'];
    if (rawTasks is! List) {
      return const <String>[];
    }
    final titles = <String>[];
    for (final entry in rawTasks) {
      if (entry is Map) {
        final itemTitle = entry['title']?.toString().trim();
        if (itemTitle != null && itemTitle.isNotEmpty) {
          titles.add(itemTitle);
        }
      } else {
        final text = entry?.toString().trim();
        if (text != null && text.isNotEmpty) {
          titles.add(text);
        }
      }
    }
    return titles;
  }

  String? _extractReason() {
    final raw = payload['reason']?.toString().trim();
    if (raw == null || raw.isEmpty) {
      return null;
    }
    return raw;
  }

  String? _extractMemoryContent() {
    if (actionType != 'save_memory') {
      return null;
    }
    final raw = payload['content']?.toString().trim();
    if (raw == null || raw.isEmpty || raw == title.trim()) {
      return null;
    }
    return raw;
  }

  Future<void> _openEditDialog(BuildContext context) async {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final encoder = const JsonEncoder.withIndent('  ');
    var workingPayload = Map<String, dynamic>.from(payload);
    var editableKeys = _structuredEditKeys
        .where(workingPayload.containsKey)
        .toList();
    final hasStructuredFields = editableKeys.isNotEmpty;
    var isJsonMode = !hasStructuredFields;

    final fieldControllers = <String, TextEditingController>{
      for (final key in editableKeys)
        key: TextEditingController(text: workingPayload[key]?.toString() ?? ''),
    };
    final jsonController = TextEditingController(
      text: encoder.convert(workingPayload),
    );
    String? parseError;
    final fieldErrors = <String, String>{};

    Map<String, dynamic> mergeFieldEdits(Map<String, dynamic> base) {
      final merged = Map<String, dynamic>.from(base);
      for (final key in editableKeys) {
        final trimmed = fieldControllers[key]?.text.trim() ?? '';
        if ((key == 'due_at' || key == 'remind_at') && trimmed.isEmpty) {
          merged[key] = null;
        } else {
          merged[key] = trimmed;
        }
      }
      return merged;
    }

    bool validateStructuredFields() {
      fieldErrors.clear();
      for (final key in editableKeys) {
        if (key == 'due_at' || key == 'remind_at') {
          final trimmed = fieldControllers[key]?.text.trim() ?? '';
          if (trimmed.isNotEmpty && DateTime.tryParse(trimmed) == null) {
            fieldErrors[key] = 'Enter a valid ISO-8601 date/time.';
          }
        }
      }
      return fieldErrors.isEmpty;
    }

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final extraKeys = workingPayload.keys
                .where((k) => !editableKeys.contains(k))
                .toList();

            return AlertDialog(
              backgroundColor: tokens.bgSurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(JarvisRadii.card),
                side: BorderSide(color: tokens.borderSubtle),
              ),
              title: Text(
                'Edit Proposal Payload',
                style: textTheme.titleMedium,
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (hasStructuredFields) ...[
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ChoiceChip(
                              key: Key('action_edit_mode_fields_$proposalId'),
                              label: const Text('Fields'),
                              selected: !isJsonMode,
                              onSelected: (_) {
                                if (!isJsonMode) {
                                  return;
                                }
                                try {
                                  final decoded = jsonDecode(
                                    jsonController.text,
                                  );
                                  if (decoded is! Map) {
                                    setDialogState(() {
                                      parseError =
                                          'Payload must be a JSON object.';
                                    });
                                    return;
                                  }
                                  final nextPayload = decoded.map(
                                    (k, v) => MapEntry(k.toString(), v),
                                  );
                                  final nextEditableKeys = _structuredEditKeys
                                      .where(nextPayload.containsKey)
                                      .toList();
                                  if (nextEditableKeys.isEmpty) {
                                    setDialogState(() {
                                      parseError =
                                          'JSON payload has no structured fields.';
                                    });
                                    return;
                                  }
                                  for (final key in nextEditableKeys) {
                                    final valueText =
                                        nextPayload[key]?.toString() ?? '';
                                    final existing = fieldControllers[key];
                                    if (existing != null) {
                                      existing.text = valueText;
                                    } else {
                                      fieldControllers[key] =
                                          TextEditingController(
                                            text: valueText,
                                          );
                                    }
                                  }
                                  setDialogState(() {
                                    workingPayload = nextPayload;
                                    editableKeys = nextEditableKeys;
                                    parseError = null;
                                    fieldErrors.clear();
                                    isJsonMode = false;
                                  });
                                } on FormatException catch (e) {
                                  setDialogState(() {
                                    parseError = 'Invalid JSON: ${e.message}';
                                  });
                                }
                              },
                            ),
                            ChoiceChip(
                              key: Key('action_edit_mode_json_$proposalId'),
                              label: const Text('JSON'),
                              selected: isJsonMode,
                              onSelected: (_) {
                                if (isJsonMode) {
                                  return;
                                }
                                final merged = mergeFieldEdits(workingPayload);
                                setDialogState(() {
                                  workingPayload = merged;
                                  jsonController.text = encoder.convert(merged);
                                  parseError = null;
                                  fieldErrors.clear();
                                  isJsonMode = true;
                                });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                      ],
                      if (!isJsonMode) ...[
                        Text(
                          'Adjust the proposal fields before approving.',
                          style: textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        for (var i = 0; i < editableKeys.length; i++) ...[
                          TextField(
                            key: Key(
                              'action_edit_field_${editableKeys[i]}_$proposalId',
                            ),
                            controller: fieldControllers[editableKeys[i]],
                            minLines: editableKeys[i] == 'content' ? 2 : 1,
                            maxLines: editableKeys[i] == 'content' ? 4 : 1,
                            style: textTheme.bodyMedium?.copyWith(
                              color: tokens.textPrimary,
                            ),
                            decoration: InputDecoration(
                              labelText: _structuredFieldLabel(editableKeys[i]),
                              hintText: _structuredFieldHint(editableKeys[i]),
                              errorText: fieldErrors[editableKeys[i]],
                            ),
                            onChanged: (_) {
                              if (fieldErrors.containsKey(editableKeys[i])) {
                                setDialogState(() {
                                  fieldErrors.remove(editableKeys[i]);
                                });
                              }
                            },
                          ),
                          if (i != editableKeys.length - 1)
                            const SizedBox(height: 10),
                        ],
                        if (extraKeys.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            'Preserved keys: ${extraKeys.join(', ')}',
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.textMuted,
                            ),
                          ),
                        ],
                      ] else ...[
                        Text(
                          'Adjust the JSON fields before approving.',
                          style: textTheme.bodySmall,
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: Key('action_edit_payload_field_$proposalId'),
                          controller: jsonController,
                          minLines: 4,
                          maxLines: 10,
                          style: textTheme.bodySmall?.copyWith(
                            color: tokens.textPrimary,
                            fontFamily: 'monospace',
                          ),
                          decoration: InputDecoration(
                            errorText: parseError,
                            hintText: '{"title": "..."}',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  key: Key('action_edit_confirm_$proposalId'),
                  onPressed: () {
                    if (!isJsonMode) {
                      if (!validateStructuredFields()) {
                        setDialogState(() {});
                        return;
                      }
                      final merged = mergeFieldEdits(workingPayload);
                      Navigator.of(dialogContext).pop(merged);
                      return;
                    }
                    try {
                      final decoded = jsonDecode(jsonController.text);
                      if (decoded is! Map) {
                        setDialogState(() {
                          parseError = 'Payload must be a JSON object.';
                        });
                        return;
                      }
                      final map = decoded.map(
                        (k, v) => MapEntry(k.toString(), v),
                      );
                      Navigator.of(dialogContext).pop(map);
                    } on FormatException catch (e) {
                      setDialogState(() {
                        parseError = 'Invalid JSON: ${e.message}';
                      });
                    }
                  },
                  child: const Text('Approve Edited'),
                ),
              ],
            );
          },
        );
      },
    );

    jsonController.dispose();
    for (final controller in fieldControllers.values) {
      controller.dispose();
    }
    if (result != null) {
      await onEditApprove(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final taskTitles = _extractTaskTitles();
    final reason = _extractReason();
    final memoryContent = _extractMemoryContent();

    final borderColor = _isDestructive
        ? tokens.semanticDanger
        : tokens.semanticWarningBorder;
    final pillSurface = _isDestructive
        ? tokens.semanticDangerSurface
        : tokens.semanticWarningSurface;
    final pillBorder = _isDestructive
        ? tokens.semanticDangerBorder
        : tokens.semanticWarningBorder;
    final pillText = _isDestructive
        ? tokens.semanticDanger
        : tokens.semanticWarning;
    final pillLabel = _isBatchProposal
        ? 'Level $riskLevel · Batch Proposal'
        : 'Level $riskLevel · Approval Required';

    final rightMeta = taskTitles.isNotEmpty
        ? '${taskTitles.length} ${taskTitles.length == 1 ? 'task' : 'tasks'}'
        : timestampLabel;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        border: Border.all(color: borderColor, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: pillSurface,
                    borderRadius: BorderRadius.circular(JarvisRadii.badge),
                    border: Border.all(color: pillBorder),
                  ),
                  child: Text(
                    pillLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(color: pillText),
                  ),
                ),
              ),
              if (rightMeta != null && rightMeta.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  rightMeta,
                  style: textTheme.bodySmall?.copyWith(
                    color: tokens.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: textTheme.titleMedium?.copyWith(color: tokens.textPrimary),
          ),
          if (taskTitles.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (var i = 0; i < taskTitles.length; i++)
              Padding(
                padding: EdgeInsets.only(bottom: i == taskTitles.length - 1 ? 0 : 4),
                child: Text(
                  '${i + 1}. ${taskTitles[i]}',
                  style: textTheme.bodyMedium?.copyWith(
                    color: tokens.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ] else if (reason != null) ...[
            const SizedBox(height: 6),
            Text(
              'Reason: $reason',
              style: textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
            ),
          ] else if (memoryContent != null) ...[
            const SizedBox(height: 6),
            Text(
              memoryContent,
              style: textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
            ),
          ],
          const SizedBox(height: 12),
          if (status == 'pending')
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    key: Key('action_approve_$proposalId'),
                    onPressed: isBusy ? null : () => onApprove(),
                    style: FilledButton.styleFrom(
                      backgroundColor: tokens.brandAccent,
                      foregroundColor: tokens.brandOnAccent,
                      minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(JarvisRadii.button),
                      ),
                    ),
                    child: const Text(
                      'Approve',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: JarvisSpacing.buttonGap),
                Expanded(
                  child: FilledButton(
                    key: Key('action_edit_$proposalId'),
                    onPressed: isBusy ? null : () => _openEditDialog(context),
                    style: FilledButton.styleFrom(
                      backgroundColor: tokens.bgSurfaceRaised,
                      foregroundColor: tokens.textPrimary,
                      minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 12,
                      ),
                      side: BorderSide(color: tokens.borderStrong),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(JarvisRadii.button),
                      ),
                    ),
                    child: const Text(
                      'Edit',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: JarvisSpacing.buttonGap),
                Expanded(
                  child: OutlinedButton(
                    key: Key('action_reject_$proposalId'),
                    onPressed: isBusy ? null : () => onReject(),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: tokens.semanticDangerSurface,
                      foregroundColor: tokens.semanticDanger,
                      minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 12,
                      ),
                      side: BorderSide(color: tokens.semanticDangerBorder),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(JarvisRadii.button),
                      ),
                    ),
                    child: const Text(
                      'Reject',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            )
          else
            _ProposalStatusBadge(status: status),
        ],
      ),
    );
  }
}

class _ProposalStatusBadge extends StatelessWidget {
  const _ProposalStatusBadge({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    final (label, fg, bg, border) = switch (status) {
      'approved' || 'executed' => (
        'Approved',
        tokens.semanticSuccess,
        tokens.semanticSuccessSurface,
        tokens.semanticSuccessBorder,
      ),
      'rejected' => (
        'Rejected',
        tokens.semanticDanger,
        tokens.semanticDangerSurface,
        tokens.semanticDangerBorder,
      ),
      'undone' => (
        'Undone',
        tokens.textMuted,
        tokens.bgSurfaceRaised,
        tokens.borderSubtle,
      ),
      'failed' => (
        'Failed',
        tokens.semanticDanger,
        tokens.semanticDangerSurface,
        tokens.semanticDangerBorder,
      ),
      _ => (
        status,
        tokens.textSecondary,
        tokens.bgSurfaceRaised,
        tokens.borderSubtle,
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(JarvisRadii.badge),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        style: textTheme.labelSmall?.copyWith(color: fg),
      ),
    );
  }
}

class ExecutedActionStrip extends StatelessWidget {
  const ExecutedActionStrip({
    super.key,
    required this.proposalId,
    required this.actionType,
    required this.summary,
    required this.canUndo,
    required this.status,
    this.isBusy = false,
    required this.onUndo,
  });

  final String proposalId;
  final String actionType;
  final String summary;
  final bool canUndo;
  final String status;
  final bool isBusy;
  final Future<void> Function() onUndo;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isUndone = status == 'undone';
    final showUndoButton = canUndo && status == 'executed';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isUndone ? tokens.bgSurfaceRaised : tokens.semanticSuccessSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.banner),
        border: Border.all(
          color: isUndone ? tokens.borderSubtle : tokens.semanticSuccessBorder,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Action Executed · $actionType',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: isUndone
                        ? tokens.textMuted
                        : tokens.semanticSuccess,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  summary,
                  style: textTheme.bodyMedium?.copyWith(
                    color: isUndone ? tokens.textMuted : tokens.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          if (showUndoButton) ...[
            const SizedBox(width: 10),
            OutlinedButton(
              key: Key('action_undo_$proposalId'),
              onPressed: isBusy ? null : () => onUndo(),
              style: OutlinedButton.styleFrom(
                foregroundColor: tokens.semanticSuccess,
                backgroundColor: tokens.bgSurface,
                minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                side: BorderSide(color: tokens.semanticSuccessBorder),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(JarvisRadii.button),
                ),
              ),
              child: const Text('Undo'),
            ),
          ] else if (isUndone) ...[
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: tokens.bgSurface,
                borderRadius: BorderRadius.circular(JarvisRadii.badge),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: Text(
                'Undone',
                style: textTheme.labelSmall?.copyWith(color: tokens.textMuted),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
