import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../features/tasks/tasks_format.dart' show formatRepeat;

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
    this.onEditResult,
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

  /// Edits what the approved action created; offered only once executed.
  final Future<void> Function()? onEditResult;

  static const List<String> _structuredEditKeys = <String>[
    'to',
    'cc',
    'bcc',
    'subject',
    'body',
    'title',
    'summary',
    'content',
    'start',
    'end',
    'location',
    'description',
    'event_id',
    'due_at',
    'remind_at',
    'recurrence_rule',
    'priority',
    'category',
    'tx_type',
    'amount',
    'monthly_limit',
    'current_amount',
    'add_amount',
    'target_amount',
    'currency',
    'name',
  ];

  bool get _isDestructive => actionType.startsWith('delete_');
  bool get _isEmailAction =>
      actionType == 'create_email_draft' || actionType == 'send_email';
  bool get _isHighRisk => _isDestructive || actionType == 'send_email';
  bool get _isBatchProposal => actionType == 'propose_task_breakdown';
  bool get _isCalendarAction =>
      actionType == 'create_calendar_event' ||
      actionType == 'update_calendar_event' ||
      actionType == 'delete_calendar_event';
  bool get _isFinanceAction =>
      actionType == 'record_transaction' ||
      actionType == 'set_budget' ||
      actionType == 'update_savings_goal' ||
      actionType == 'delete_transaction';

  String _structuredFieldLabel(String key) {
    return switch (key) {
      'to' => 'To',
      'cc' => 'CC',
      'bcc' => 'BCC',
      'subject' => 'Subject',
      'body' => 'Body',
      'title' => 'Title',
      'summary' => 'Summary',
      'content' => 'Content',
      'start' => 'Start (ISO-8601)',
      'end' => 'End (ISO-8601)',
      'location' => 'Location',
      'description' => 'Description',
      'event_id' => 'Event ID',
      'due_at' => 'Due At (ISO-8601)',
      'remind_at' => 'Remind At (ISO-8601)',
      'recurrence_rule' => 'Repeat Rule',
      'priority' => 'Priority',
      'category' => 'Category',
      'tx_type' => 'Type',
      'amount' => 'Amount',
      'monthly_limit' => 'Monthly Limit',
      'current_amount' => 'Current Amount',
      'add_amount' => 'Add Amount',
      'target_amount' => 'Target Amount',
      'currency' => 'Currency',
      'name' => 'Name',
      _ => key,
    };
  }

  String? _structuredFieldHint(String key) {
    return switch (key) {
      'to' || 'cc' || 'bcc' => 'name@example.com',
      'subject' => 'Email subject',
      'body' => 'Email message body',
      'due_at' || 'remind_at' || 'start' || 'end' => 'YYYY-MM-DDTHH:MM:SSZ',
      'priority' => 'low, medium, high, urgent',
      'recurrence_rule' => 'FREQ=DAILY, FREQ=WEEKLY, or FREQ=MONTHLY',
      'tx_type' => 'expense or income',
      'amount' ||
      'monthly_limit' ||
      'current_amount' ||
      'add_amount' ||
      'target_amount' => 'e.g. 250000',
      'currency' => 'IDR, USD',
      'name' => 'Goal name',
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

  String _formatCalendarTimeRange() {
    final rawStart = payload['start']?.toString().trim() ?? '';
    final rawEnd = payload['end']?.toString().trim() ?? '';
    final startDt = DateTime.tryParse(rawStart)?.toLocal();
    final endDt = DateTime.tryParse(rawEnd)?.toLocal();
    if (startDt != null && endDt != null) {
      String fmtDate(DateTime d) =>
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      String fmtClock(DateTime d) =>
          '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
      if (payload['all_day'] == true) {
        return '${fmtDate(startDt)} · All day';
      }
      return '${fmtDate(startDt)} · ${fmtClock(startDt)}–${fmtClock(endDt)}';
    }
    if (rawStart.isNotEmpty && rawEnd.isNotEmpty) {
      return '$rawStart – $rawEnd';
    }
    if (rawStart.isNotEmpty) {
      return rawStart;
    }
    return '';
  }

  Future<void> _openEditDialog(BuildContext context) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _EditProposalPayloadDialog(
        proposalId: proposalId,
        initialPayload: payload,
        structuredEditKeys: _structuredEditKeys,
        fieldLabel: _structuredFieldLabel,
        fieldHint: _structuredFieldHint,
      ),
    );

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
    final repeatRule = actionType == 'create_reminder'
        ? payload['recurrence_rule']?.toString().trim() ?? ''
        : '';

    final borderColor = _isHighRisk
        ? tokens.semanticDanger
        : tokens.semanticWarningBorder;
    final pillSurface = _isHighRisk
        ? tokens.semanticDangerSurface
        : tokens.semanticWarningSurface;
    final pillBorder = _isHighRisk
        ? tokens.semanticDangerBorder
        : tokens.semanticWarningBorder;
    final pillText = _isHighRisk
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
          ] else if (_isCalendarAction) ...[
            const SizedBox(height: 8),
            _buildCalendarPreview(tokens, textTheme),
          ] else if (_isEmailAction) ...[
            const SizedBox(height: 8),
            _buildEmailPreview(tokens, textTheme),
          ] else if (_isFinanceAction) ...[
            const SizedBox(height: 8),
            _buildFinancePreview(tokens, textTheme),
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
          if (repeatRule.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Repeats: ${formatRepeat(repeatRule)}',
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
          else if (status == 'executed' && onEditResult != null)
            Wrap(
              spacing: JarvisSpacing.buttonGap,
              runSpacing: JarvisSpacing.buttonGap,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _ProposalStatusBadge(status: status),
                _EditResultButton(
                  key: ValueKey(proposalId),
                  proposalId: proposalId,
                  isBusy: isBusy,
                  onPressed: onEditResult!,
                ),
              ],
            )
          else
            _ProposalStatusBadge(status: status),
        ],
      ),
    );
  }

  Widget _buildCalendarPreview(JarvisTokens tokens, TextTheme textTheme) {
    final summary = payload['summary']?.toString().trim() ?? '';
    final timeRange = _formatCalendarTimeRange();
    final location = payload['location']?.toString().trim() ?? '';
    final eventId = payload['event_id']?.toString().trim() ?? '';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tokens.bgSurfaceRaised,
        borderRadius: BorderRadius.circular(JarvisRadii.banner),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (summary.isNotEmpty)
            Text(
              summary,
              style: textTheme.bodyMedium?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          if (timeRange.isNotEmpty) ...[
            if (summary.isNotEmpty) const SizedBox(height: 4),
            Row(
              children: [
                Icon(Icons.schedule, size: 14, color: tokens.textMuted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    timeRange,
                    style: textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (location.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(
                  Icons.location_on_outlined,
                  size: 14,
                  color: tokens.textMuted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    location,
                    style: textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (summary.isEmpty && timeRange.isEmpty && eventId.isNotEmpty)
            Text(
              'Event ID: $eventId',
              style: textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmailPreview(JarvisTokens tokens, TextTheme textTheme) {
    final isSend = actionType == 'send_email';
    final headerLabel = isSend ? 'Send Email' : 'Gmail Draft';
    final showHeaderLabel = !title.toLowerCase().contains(
      headerLabel.toLowerCase(),
    );
    final to = payload['to']?.toString().trim() ?? '';
    final cc = payload['cc']?.toString().trim() ?? '';
    final bcc = payload['bcc']?.toString().trim() ?? '';
    final subject = payload['subject']?.toString().trim() ?? '';
    final body = payload['body']?.toString().trim() ?? '';

    Widget buildFieldRow(String label, String value) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 58,
              child: Text(
                label,
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.textPrimary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tokens.bgSurfaceRaised,
        borderRadius: BorderRadius.circular(JarvisRadii.banner),
        border: Border.all(
          color: isSend ? tokens.semanticDangerBorder : tokens.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showHeaderLabel || isSend) ...[
            Row(
              children: [
                Icon(
                  isSend ? Icons.send_outlined : Icons.drafts_outlined,
                  size: 14,
                  color: isSend ? tokens.semanticDanger : tokens.brandAccent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    showHeaderLabel
                        ? headerLabel
                        : 'External email · cannot be undone',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      color: isSend
                          ? tokens.semanticDanger
                          : tokens.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          if (to.isNotEmpty) buildFieldRow('To', to),
          if (cc.isNotEmpty) buildFieldRow('CC', cc),
          if (bcc.isNotEmpty) buildFieldRow('BCC', bcc),
          if (subject.isNotEmpty) buildFieldRow('Subject', subject),
          if (body.isNotEmpty) ...[
            if (to.isNotEmpty ||
                cc.isNotEmpty ||
                bcc.isNotEmpty ||
                subject.isNotEmpty)
              Divider(color: tokens.borderSubtle, height: 12),
            Text(
              body,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFinancePreview(JarvisTokens tokens, TextTheme textTheme) {
    final currency = (payload['currency']?.toString().trim().isNotEmpty ?? false)
        ? payload['currency'].toString().trim()
        : 'IDR';
    final txType = payload['tx_type']?.toString().trim() ?? '';
    final category = payload['category']?.toString().trim() ?? '';
    final description = payload['description']?.toString().trim() ?? '';
    final name = payload['name']?.toString().trim() ?? '';
    final transactionId = payload['transaction_id']?.toString().trim() ?? '';
    final isDelete = actionType == 'delete_transaction';

    Widget buildRow(String label, String value, {bool tabular = false}) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 94,
              child: Text(
                label,
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.textPrimary,
                  fontFeatures: tabular
                      ? const [FontFeature.tabularFigures()]
                      : null,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tokens.bgSurfaceRaised,
        borderRadius: BorderRadius.circular(JarvisRadii.banner),
        border: Border.all(
          color: isDelete ? tokens.semanticDangerBorder : tokens.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (txType.isNotEmpty) buildRow('Type', txType.toUpperCase()),
          if (payload['amount'] != null)
            buildRow(
              'Amount',
              formatFinanceNumber(payload['amount'], currency),
              tabular: true,
            ),
          if (payload['monthly_limit'] != null)
            buildRow(
              'Monthly Limit',
              formatFinanceNumber(payload['monthly_limit'], currency),
              tabular: true,
            ),
          if (name.isNotEmpty) buildRow('Goal', name),
          if (payload['target_amount'] != null)
            buildRow(
              'Target',
              formatFinanceNumber(payload['target_amount'], currency),
              tabular: true,
            ),
          if (payload['current_amount'] != null)
            buildRow(
              'Current',
              formatFinanceNumber(payload['current_amount'], currency),
              tabular: true,
            ),
          if (payload['add_amount'] != null)
            buildRow(
              'Add Amount',
              formatFinanceNumber(payload['add_amount'], currency),
              tabular: true,
            ),
          if (category.isNotEmpty) buildRow('Category', category),
          if (description.isNotEmpty) buildRow('Description', description),
          if (isDelete && transactionId.isNotEmpty)
            buildRow('Transaction ID', transactionId),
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
    this.onEdit,
  });

  final String proposalId;
  final String actionType;
  final String summary;
  final bool canUndo;
  final String status;
  final bool isBusy;
  final Future<void> Function() onUndo;

  /// Edits what the action created; offered only while it is executed.
  final Future<void> Function()? onEdit;

  String _formatActionTypeLabel() {
    return switch (actionType) {
      'create_task' => 'Task Created',
      'update_task' => 'Task Updated',
      'delete_task' => 'Task Deleted',
      'create_reminder' => 'Reminder Created',
      'create_calendar_event' => 'Calendar Event Created',
      'update_calendar_event' => 'Calendar Event Updated',
      'delete_calendar_event' => 'Calendar Event Deleted',
      'create_email_draft' => 'Email Draft Created',
      'send_email' => 'Email Sent',
      'record_transaction' => 'Transaction Recorded',
      'set_budget' => 'Budget Updated',
      'update_savings_goal' => 'Savings Goal Updated',
      'delete_transaction' => 'Transaction Deleted',
      _ => actionType,
    };
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isUndone = status == 'undone';
    final showUndoButton = canUndo && status == 'executed';
    final showEditButton = onEdit != null && status == 'executed';

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Action Executed · ${_formatActionTypeLabel()}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.labelSmall?.copyWith(
            color: isUndone ? tokens.textMuted : tokens.semanticSuccess,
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
    );

    final undoButton = OutlinedButton(
      key: Key('action_undo_$proposalId'),
      onPressed: isBusy ? null : () => onUndo(),
      style: _stripButtonStyle(tokens),
      child: const Text('Undo'),
    );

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
      // With an Edit button the text keeps the full width, above the buttons.
      child: showEditButton
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                text,
                const SizedBox(height: JarvisSpacing.buttonGap),
                Wrap(
                  spacing: JarvisSpacing.buttonGap,
                  runSpacing: JarvisSpacing.buttonGap,
                  children: [
                    _EditResultButton(
                      key: ValueKey(proposalId),
                      proposalId: proposalId,
                      isBusy: isBusy,
                      onPressed: onEdit!,
                    ),
                    if (showUndoButton) undoButton,
                  ],
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: text),
                if (showUndoButton) ...[
                  const SizedBox(width: 10),
                  undoButton,
                ] else if (isUndone) ...[
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.bgSurface,
                      borderRadius: BorderRadius.circular(JarvisRadii.badge),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Text(
                      'Undone',
                      style: textTheme.labelSmall?.copyWith(
                        color: tokens.textMuted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

ButtonStyle _stripButtonStyle(JarvisTokens tokens) => OutlinedButton.styleFrom(
  foregroundColor: tokens.semanticSuccess,
  backgroundColor: tokens.bgSurface,
  minimumSize: const Size(
    JarvisSpacing.minTouchTarget,
    JarvisSpacing.minTouchTarget,
  ),
  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
  side: BorderSide(color: tokens.semanticSuccessBorder),
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(JarvisRadii.button),
  ),
);

/// Disabled while [onPressed] runs, so a second tap does nothing.
class _EditResultButton extends StatefulWidget {
  const _EditResultButton({
    super.key,
    required this.proposalId,
    required this.isBusy,
    required this.onPressed,
  });

  final String proposalId;
  final bool isBusy;
  final Future<void> Function() onPressed;

  @override
  State<_EditResultButton> createState() => _EditResultButtonState();
}

class _EditResultButtonState extends State<_EditResultButton> {
  bool _running = false;

  Future<void> _press() async {
    setState(() => _running = true);
    try {
      await widget.onPressed();
    } finally {
      if (mounted) {
        setState(() => _running = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      key: Key('action_edit_result_${widget.proposalId}'),
      onPressed: widget.isBusy || _running ? null : _press,
      style: _stripButtonStyle(context.jarvis),
      child: const Text('Edit'),
    );
  }
}

class _EditProposalPayloadDialog extends StatefulWidget {
  const _EditProposalPayloadDialog({
    required this.proposalId,
    required this.initialPayload,
    required this.structuredEditKeys,
    required this.fieldLabel,
    required this.fieldHint,
  });

  final String proposalId;
  final Map<String, dynamic> initialPayload;
  final List<String> structuredEditKeys;
  final String Function(String key) fieldLabel;
  final String? Function(String key) fieldHint;

  @override
  State<_EditProposalPayloadDialog> createState() =>
      _EditProposalPayloadDialogState();
}

class _EditProposalPayloadDialogState
    extends State<_EditProposalPayloadDialog> {
  static const JsonEncoder _encoder = JsonEncoder.withIndent('  ');
  static const Set<String> _positiveNumericKeys = <String>{
    'amount',
    'monthly_limit',
    'target_amount',
  };
  static const Set<String> _nonNegativeNumericKeys = <String>{
    'current_amount',
  };
  static const Set<String> _anyNumericKeys = <String>{
    'add_amount',
  };
  static const Set<String> _allNumericKeys = <String>{
    'amount',
    'monthly_limit',
    'target_amount',
    'current_amount',
    'add_amount',
  };

  late Map<String, dynamic> _workingPayload;
  late List<String> _editableKeys;
  late bool _hasStructuredFields;
  late bool _isJsonMode;
  late Map<String, TextEditingController> _fieldControllers;
  late TextEditingController _jsonController;
  String? _parseError;
  final Map<String, String> _fieldErrors = <String, String>{};

  @override
  void initState() {
    super.initState();
    _workingPayload = Map<String, dynamic>.from(widget.initialPayload);
    _editableKeys = widget.structuredEditKeys
        .where(_workingPayload.containsKey)
        .toList();
    _hasStructuredFields = _editableKeys.isNotEmpty;
    _isJsonMode = !_hasStructuredFields;
    _fieldControllers = <String, TextEditingController>{
      for (final key in _editableKeys)
        key: TextEditingController(
          text: _workingPayload[key]?.toString() ?? '',
        ),
    };
    _jsonController = TextEditingController(
      text: _encoder.convert(_workingPayload),
    );
  }

  @override
  void dispose() {
    _jsonController.dispose();
    for (final controller in _fieldControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> _mergeFieldEdits(Map<String, dynamic> base) {
    final merged = Map<String, dynamic>.from(base);
    for (final key in _editableKeys) {
      final trimmed = _fieldControllers[key]?.text.trim() ?? '';
      if (_allNumericKeys.contains(key)) {
        final parsed = double.tryParse(trimmed.replaceAll(',', ''));
        merged[key] = parsed ?? trimmed;
      } else if ((key == 'cc' ||
              key == 'bcc' ||
              key == 'due_at' ||
              key == 'remind_at' ||
              key == 'recurrence_rule' ||
              key == 'start' ||
              key == 'end' ||
              key == 'location' ||
              key == 'description') &&
          trimmed.isEmpty) {
        merged[key] = null;
      } else {
        merged[key] = trimmed;
      }
    }
    return merged;
  }

  bool _validateStructuredFields() {
    _fieldErrors.clear();
    for (final key in _editableKeys) {
      final raw = _fieldControllers[key]?.text ?? '';
      final trimmed = raw.trim();
      if ((key == 'to' || key == 'subject') && trimmed.isEmpty) {
        _fieldErrors[key] = '${widget.fieldLabel(key)} is required.';
        continue;
      }
      if ((key == 'to' || key == 'cc' || key == 'bcc' || key == 'subject') &&
          (raw.contains('\r') || raw.contains('\n'))) {
        _fieldErrors[key] = 'Must be a single line without line breaks.';
        continue;
      }
      if (_positiveNumericKeys.contains(key)) {
        final parsed = double.tryParse(trimmed.replaceAll(',', ''));
        if (parsed == null || !parsed.isFinite || parsed <= 0) {
          _fieldErrors[key] = 'Enter a number greater than 0.';
        }
        continue;
      }
      if (_nonNegativeNumericKeys.contains(key)) {
        final parsed = double.tryParse(trimmed.replaceAll(',', ''));
        if (parsed == null || !parsed.isFinite || parsed < 0) {
          _fieldErrors[key] = 'Enter a number 0 or greater.';
        }
        continue;
      }
      if (_anyNumericKeys.contains(key)) {
        final parsed = double.tryParse(trimmed.replaceAll(',', ''));
        if (parsed == null || !parsed.isFinite) {
          _fieldErrors[key] = 'Enter a valid number.';
        }
        continue;
      }
      if (key == 'due_at' ||
          key == 'remind_at' ||
          key == 'start' ||
          key == 'end') {
        if (trimmed.isNotEmpty && DateTime.tryParse(trimmed) == null) {
          _fieldErrors[key] = 'Enter a valid ISO-8601 date/time.';
        }
      }
    }
    return _fieldErrors.isEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final extraKeys = _workingPayload.keys
        .where((k) => !_editableKeys.contains(k))
        .toList();

    return AlertDialog(
      backgroundColor: tokens.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      title: Text('Edit Proposal Payload', style: textTheme.titleMedium),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_hasStructuredFields) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      key: Key('action_edit_mode_fields_${widget.proposalId}'),
                      label: const Text('Fields'),
                      selected: !_isJsonMode,
                      onSelected: (_) {
                        if (!_isJsonMode) {
                          return;
                        }
                        try {
                          final decoded = jsonDecode(_jsonController.text);
                          if (decoded is! Map) {
                            setState(() {
                              _parseError = 'Payload must be a JSON object.';
                            });
                            return;
                          }
                          final nextPayload = decoded.map(
                            (k, v) => MapEntry(k.toString(), v),
                          );
                          final nextEditableKeys = widget.structuredEditKeys
                              .where(nextPayload.containsKey)
                              .toList();
                          if (nextEditableKeys.isEmpty) {
                            setState(() {
                              _parseError =
                                  'JSON payload has no structured fields.';
                            });
                            return;
                          }
                          for (final key in nextEditableKeys) {
                            final valueText =
                                nextPayload[key]?.toString() ?? '';
                            final existing = _fieldControllers[key];
                            if (existing != null) {
                              existing.text = valueText;
                            } else {
                              _fieldControllers[key] = TextEditingController(
                                text: valueText,
                              );
                            }
                          }
                          setState(() {
                            _workingPayload = nextPayload;
                            _editableKeys = nextEditableKeys;
                            _parseError = null;
                            _fieldErrors.clear();
                            _isJsonMode = false;
                          });
                        } on FormatException catch (e) {
                          setState(() {
                            _parseError = 'Invalid JSON: ${e.message}';
                          });
                        }
                      },
                    ),
                    ChoiceChip(
                      key: Key('action_edit_mode_json_${widget.proposalId}'),
                      label: const Text('JSON'),
                      selected: _isJsonMode,
                      onSelected: (_) {
                        if (_isJsonMode) {
                          return;
                        }
                        final merged = _mergeFieldEdits(_workingPayload);
                        setState(() {
                          _workingPayload = merged;
                          _jsonController.text = _encoder.convert(merged);
                          _parseError = null;
                          _fieldErrors.clear();
                          _isJsonMode = true;
                        });
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              if (!_isJsonMode) ...[
                Text(
                  'Adjust the proposal fields before approving.',
                  style: textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                for (var i = 0; i < _editableKeys.length; i++) ...[
                  TextField(
                    key: Key(
                      'action_edit_field_${_editableKeys[i]}_${widget.proposalId}',
                    ),
                    controller: _fieldControllers[_editableKeys[i]],
                    keyboardType: _allNumericKeys.contains(_editableKeys[i])
                        ? const TextInputType.numberWithOptions(decimal: true)
                        : null,
                    minLines: _editableKeys[i] == 'body'
                        ? 4
                        : (_editableKeys[i] == 'content' ||
                              _editableKeys[i] == 'description')
                        ? 2
                        : 1,
                    maxLines: _editableKeys[i] == 'body'
                        ? 8
                        : (_editableKeys[i] == 'content' ||
                              _editableKeys[i] == 'description')
                        ? 4
                        : 1,
                    style: textTheme.bodyMedium?.copyWith(
                      color: tokens.textPrimary,
                    ),
                    decoration: InputDecoration(
                      labelText: widget.fieldLabel(_editableKeys[i]),
                      hintText: widget.fieldHint(_editableKeys[i]),
                      errorText: _fieldErrors[_editableKeys[i]],
                    ),
                    onChanged: (_) {
                      if (_fieldErrors.containsKey(_editableKeys[i])) {
                        setState(() {
                          _fieldErrors.remove(_editableKeys[i]);
                        });
                      }
                    },
                  ),
                  if (i != _editableKeys.length - 1) const SizedBox(height: 10),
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
                  key: Key('action_edit_payload_field_${widget.proposalId}'),
                  controller: _jsonController,
                  minLines: 4,
                  maxLines: 10,
                  style: textTheme.bodySmall?.copyWith(
                    color: tokens.textPrimary,
                    fontFamily: 'monospace',
                  ),
                  decoration: InputDecoration(
                    errorText: _parseError,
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
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: Key('action_edit_confirm_${widget.proposalId}'),
          onPressed: () {
            if (!_isJsonMode) {
              if (!_validateStructuredFields()) {
                setState(() {});
                return;
              }
              final merged = _mergeFieldEdits(_workingPayload);
              Navigator.of(context).pop(merged);
              return;
            }
            try {
              final decoded = jsonDecode(_jsonController.text);
              if (decoded is! Map) {
                setState(() {
                  _parseError = 'Payload must be a JSON object.';
                });
                return;
              }
              final map = decoded.map((k, v) => MapEntry(k.toString(), v));
              Navigator.of(context).pop(map);
            } on FormatException catch (e) {
              setState(() {
                _parseError = 'Invalid JSON: ${e.message}';
              });
            }
          },
          child: const Text('Approve Edited'),
        ),
      ],
    );
  }
}
