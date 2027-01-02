import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../core/utils/action_labels.dart';
import '../../core/utils/action_titles.dart';
import '../../core/utils/currency_formatter.dart';
import '../../features/finance/finance_controller.dart';
import '../../features/tasks/tasks_format.dart' show formatRelativeDateTime, formatRepeat;
import 'app_ui.dart';
import 'proposal_edit_dialog.dart';

/// Icon and colour of what an action works on.
({IconData icon, JarvisHue hue}) _actionLook(String actionType) {
  if (actionType.startsWith('delete_')) {
    return (icon: LucideIcons.trash2, hue: JarvisHue.red);
  }
  return switch (actionType) {
    'create_task' ||
    'update_task' ||
    'complete_task' ||
    'propose_task_breakdown' => (
      icon: LucideIcons.listChecks,
      hue: JarvisHue.violet,
    ),
    'create_reminder' || 'update_reminder' => (
      icon: LucideIcons.bell,
      hue: JarvisHue.blue,
    ),
    'add_events' ||
    'update_event' ||
    'create_calendar_event' ||
    'update_calendar_event' => (
      icon: LucideIcons.calendarDays,
      hue: JarvisHue.blue,
    ),
    'create_email_draft' => (icon: LucideIcons.mail, hue: JarvisHue.blue),
    'send_email' => (icon: LucideIcons.send, hue: JarvisHue.red),
    'record_transaction' ||
    'update_transaction' ||
    'set_budget' || 'update_savings_goal' => (
      icon: LucideIcons.wallet,
      hue: JarvisHue.green,
    ),
    'create_note' || 'update_note' => (
      icon: LucideIcons.notebookPen,
      hue: JarvisHue.green,
    ),
    'record_workout' ||
    'create_workout' ||
    'update_workout' ||
    'set_exercise_load' => (
      icon: LucideIcons.dumbbell,
      hue: JarvisHue.orange,
    ),
    'create_own_goal' || 'update_own_goal' => (
      icon: LucideIcons.target,
      hue: JarvisHue.orange,
    ),
    'create_habit' || 'update_habit' => (
      icon: LucideIcons.repeat,
      hue: JarvisHue.green,
    ),
    'add_classes' || 'update_class' => (
      icon: LucideIcons.graduationCap,
      hue: JarvisHue.blue,
    ),
    'control_focus' => (icon: LucideIcons.timer, hue: JarvisHue.violet),
    'create_debt' ||
    'record_debt_payment' ||
    'update_debt' ||
    'split_bill' => (icon: LucideIcons.handCoins, hue: JarvisHue.orange),
    'write_journal' => (icon: LucideIcons.bookHeart, hue: JarvisHue.orange),
    'log_water' => (icon: LucideIcons.droplet, hue: JarvisHue.cyan),
    'log_sleep' => (icon: LucideIcons.moon, hue: JarvisHue.violet),
    'log_weight' => (icon: LucideIcons.scale, hue: JarvisHue.green),
    'create_subscription' ||
    'update_subscription' ||
    'mark_subscription' => (
      icon: LucideIcons.calendarSync,
      hue: JarvisHue.violet,
    ),
    'start_focus' => (icon: LucideIcons.timer, hue: JarvisHue.blue),
    'add_cards' => (icon: LucideIcons.layers, hue: JarvisHue.violet),
    'set_grade' => (icon: LucideIcons.graduationCap, hue: JarvisHue.orange),
    'save_memory' => (icon: LucideIcons.brain, hue: JarvisHue.violet),
    _ => (icon: LucideIcons.sparkles, hue: JarvisHue.blue),
  };
}

class ApprovalActionCard extends StatelessWidget {
  const ApprovalActionCard({
    super.key,
    required this.proposalId,
    required this.actionType,
    required this.title,
    required this.payload,
    required this.status,
    this.result,
    this.timestampLabel,
    this.isBusy = false,
    required this.onApprove,
    required this.onEditApprove,
    required this.onReject,
    this.onEditResult,
    this.newFinance,
  });

  final String proposalId;
  final String actionType;
  final String title;
  final Map<String, dynamic> payload;
  final String status;

  /// What the server says became of it, such as why it closed an unanswered one.
  final Map<String, dynamic>? result;
  final String? timestampLabel;
  final bool isBusy;
  final Future<void> Function() onApprove;
  final Future<void> Function(Map<String, dynamic> overridePayload)
      onEditApprove;
  final Future<void> Function() onReject;

  /// Edits what the approved action created; offered only once executed.
  final Future<void> Function()? onEditResult;

  /// Reads the wallets and categories that can be chosen in the form.
  final FinanceController Function()? newFinance;

  bool get _canEdit => proposalEditKeys(
    actionType,
    payload,
    hasFinance: newFinance != null,
  ).isNotEmpty;

  /// Whether the user has to see the whole text before it is stored.
  bool get _showsAll =>
      actionType == 'save_memory' ||
      actionType == 'add_cards' ||
      showsWholeAction(actionType);

  bool get _isEmailAction =>
      actionType == 'create_email_draft' || actionType == 'send_email';

  /// The server keeps nothing with which these could be undone.
  bool get _isFinal =>
      actionType == 'send_email' ||
      actionType == 'delete_calendar_event' ||
      actionType == 'delete_debt' ||
      payload['is_final'] == true ||
      (actionType == 'delete_note' && payload['photo_count'] != null);
  bool get _isCalendarAction =>
      actionType == 'create_calendar_event' ||
      actionType == 'update_calendar_event' ||
      actionType == 'delete_calendar_event';
  bool get _isFinanceAction =>
      actionType == 'record_transaction' ||
      actionType == 'set_budget' ||
      actionType == 'update_savings_goal' ||
      actionType == 'transfer_between_wallets' ||
      actionType == 'create_recurring_transaction' ||
      actionType == 'delete_transaction';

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
          titles.add(
            entry['task_id'] == null
                ? itemTitle
                : tr('$itemTitle (exists already)', '$itemTitle (sudah ada)'),
          );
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

  /// The text that is to be stored.
  String? _extractStoredText() {
    final own = featureActionDetail(actionType, payload);
    if (own != null) {
      return own;
    }
    final cards = payload['cards'];
    if (actionType == 'add_cards' && cards is List) {
      return [
        for (final card in cards.whereType<Map>())
          '${card['question']}\n→ ${card['answer']}',
      ].join('\n\n');
    }
    final field = switch (actionType) {
      'save_memory' => 'content',
      'create_note' => 'body',
      'update_note' => 'add_text',
      _ => null,
    };
    final raw = payload[field]?.toString().trim();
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
        return tr('${fmtDate(startDt)} · All day', '${fmtDate(startDt)} · Seharian');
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
      builder: (_) => EditProposalDialog(
        proposalId: proposalId,
        actionType: actionType,
        payload: payload,
        newFinance: newFinance,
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
    final reason = featureActionDetail(actionType, payload) == null
        ? _extractReason()
        : null;
    final storedText = _extractStoredText();
    final repeatRule = actionType == 'create_reminder'
        ? payload['recurrence_rule']?.toString().trim() ?? ''
        : '';

    final look = _actionLook(actionType);
    final count = taskTitles.length;
    final note = _isFinal
        ? tr('This cannot be taken back', 'Tidak bisa dikembalikan')
        : count > 0
        ? tr('$count ${count == 1 ? 'step' : 'steps'}', '$count langkah')
        : timestampLabel;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconBubble(look.icon, look.hue),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: textTheme.bodyLarge),
                    if (note != null && note.isNotEmpty)
                      Text(note, style: textTheme.bodySmall),
                  ],
                ),
              ),
            ],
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
              tr('Reason: $reason', 'Alasan: $reason'),
              style: textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
            ),
          ] else if (storedText != null) ...[
            const SizedBox(height: 6),
            Text(
              storedText,
              maxLines: _showsAll ? null : 8,
              overflow: _showsAll ? null : TextOverflow.ellipsis,
              style: textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
            ),
          ],
          if (repeatRule.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              tr('Repeats: ${formatRepeat(repeatRule)}', 'Berulang: ${formatRepeat(repeatRule)}'),
              style: textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
            ),
          ],
          const SizedBox(height: 12),
          if (status == 'pending')
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                children: [
                  TextButton(
                    key: Key('action_reject_$proposalId'),
                    onPressed: isBusy ? null : () => onReject(),
                    child: Text(tr('Reject', 'Tolak')),
                  ),
                  if (_canEdit)
                    TextButton(
                      key: Key('action_edit_$proposalId'),
                      onPressed: isBusy ? null : () => _openEditDialog(context),
                      child: Text(tr('Edit', 'Ubah')),
                    ),
                  FilledButton(
                    key: Key('action_approve_$proposalId'),
                    onPressed: isBusy ? null : () => onApprove(),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                    ),
                    child: Text(tr('Approve', 'Setujui')),
                  ),
                ],
              ),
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
            _ProposalStatusBadge(status: status, reason: result?['reason']),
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
                Icon(LucideIcons.clock, size: 14, color: tokens.textMuted),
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
                  LucideIcons.mapPin,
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
              tr('Event ID: $eventId', 'ID acara: $eventId'),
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
    final headerLabel = isSend ? tr('Send Email', 'Kirim email') : tr('Gmail Draft', 'Draf Gmail');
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
                  isSend ? LucideIcons.send : LucideIcons.mail,
                  size: 14,
                  color: isSend ? tokens.semanticDanger : tokens.brandAccent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    showHeaderLabel
                        ? headerLabel
                        : tr('External email · cannot be undone', 'Email keluar · tidak bisa diurungkan'),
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
          if (to.isNotEmpty) buildFieldRow(tr('To', 'Kepada'), to),
          if (cc.isNotEmpty) buildFieldRow('CC', cc),
          if (bcc.isNotEmpty) buildFieldRow('BCC', bcc),
          if (subject.isNotEmpty) buildFieldRow(tr('Subject', 'Subjek'), subject),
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
          if (txType.isNotEmpty) buildRow(
              tr('Type', 'Jenis'),
              switch (txType) {
                'income' => tr('Income', 'Pemasukan'),
                'expense' => tr('Expense', 'Pengeluaran'),
                _ => txType,
              },
            ),
          if (payload['amount'] != null)
            buildRow(
              tr('Amount', 'Jumlah'),
              formatFinanceNumber(payload['amount'], currency),
              tabular: true,
            ),
          if (payload['wallet_name'] case final String wallet)
            buildRow(tr('Wallet', 'Dompet'), wallet),
          if (payload['from_wallet_name'] case final String wallet)
            buildRow(tr('From wallet', 'Dari dompet'), wallet),
          if (payload['to_wallet_name'] case final String wallet)
            buildRow(tr('To wallet', 'Ke dompet'), wallet),
          if (payload['monthly_limit'] != null)
            buildRow(
              tr('Monthly Limit', 'Batas per bulan'),
              formatFinanceNumber(payload['monthly_limit'], currency),
              tabular: true,
            ),
          if (name.isNotEmpty) buildRow(tr('Goal', 'Target'), name),
          if (payload['target_amount'] != null)
            buildRow(
              tr('Target', 'Target'),
              formatFinanceNumber(payload['target_amount'], currency),
              tabular: true,
            ),
          if (payload['current_amount'] != null)
            buildRow(
              tr('Current', 'Sekarang'),
              formatFinanceNumber(payload['current_amount'], currency),
              tabular: true,
            ),
          if (payload['add_amount'] != null)
            buildRow(
              tr('Add Amount', 'Tambahan'),
              formatFinanceNumber(payload['add_amount'], currency),
              tabular: true,
            ),
          if (category.isNotEmpty) buildRow(tr('Category', 'Kategori'), categoryKeyName(category)),
          if (description.isNotEmpty) buildRow(tr('Description', 'Keterangan'), description),
          if (DateTime.tryParse(payload['occurred_at']?.toString() ?? '')
              case final time?)
            buildRow(tr('Time', 'Waktu'), formatRelativeDateTime(time)),
          if (payload['notes']?.toString().trim() case final notes?
              when notes.isNotEmpty)
            buildRow(tr('Note', 'Catatan'), notes),
          if (isDelete && transactionId.isNotEmpty)
            buildRow(tr('Transaction ID', 'ID transaksi'), transactionId),
        ],
      ),
    );
  }
}

class _ProposalStatusBadge extends StatelessWidget {
  const _ProposalStatusBadge({required this.status, this.reason});

  final String status;

  /// Set when the app closed it, so that it does not read as the user's refusal.
  final Object? reason;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    final closed = status != 'rejected'
        ? null
        : switch (reason) {
            'expired' => tr('Expired', 'Kedaluwarsa'),
            'replaced' => tr('Replaced by a newer one', 'Diganti yang lebih baru'),
            'gone' => tr('No longer there', 'Sudah tidak ada'),
            'done' => tr('Already done', 'Sudah beres'),
            _ => null,
          };

    final (label, fg, bg, border) = switch (status) {
      _ when closed != null => (
        closed,
        tokens.textMuted,
        tokens.bgSurfaceRaised,
        tokens.borderSubtle,
      ),
      'approved' || 'executed' => (
        tr('Approved', 'Disetujui'),
        tokens.semanticSuccess,
        tokens.semanticSuccessSurface,
        tokens.semanticSuccessBorder,
      ),
      'rejected' => (
        tr('Rejected', 'Ditolak'),
        tokens.semanticDanger,
        tokens.semanticDangerSurface,
        tokens.semanticDangerBorder,
      ),
      'undone' => (
        tr('Undone', 'Diurungkan'),
        tokens.textMuted,
        tokens.bgSurfaceRaised,
        tokens.borderSubtle,
      ),
      'failed' => (
        tr('Failed', 'Gagal'),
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
    this.detail,
    this.isBusy = false,
    required this.onUndo,
    this.onEdit,
  });

  final String proposalId;
  final String actionType;
  final String summary;
  final bool canUndo;
  final String status;

  /// What exactly was done, below the title.
  final String? detail;
  final bool isBusy;
  final Future<void> Function() onUndo;

  /// Edits what the action created; offered only while it is executed.
  final Future<void> Function()? onEdit;

  String _formatActionTypeLabel() {
    return switch (actionType) {
      'create_task' => tr('Task Created', 'Tugas dibuat'),
      'update_task' => tr('Task Updated', 'Tugas diubah'),
      'delete_task' => tr('Task Deleted', 'Tugas dihapus'),
      'create_reminder' => tr('Reminder Created', 'Pengingat dibuat'),
      'create_note' => tr('Note Written', 'Catatan dibuat'),
      'add_cards' => tr('Flash Cards Added', 'Kartu hafalan ditambahkan'),
      'update_note' => tr('Note Changed', 'Catatan diubah'),
      'delete_note' => tr('Note Deleted', 'Catatan dihapus'),
      'record_workout' => tr('Training Recorded', 'Latihan dicatat'),
      'create_workout' => tr('Workout Added', 'Latihan ditambah'),
      'update_workout' => tr('Workout Changed', 'Latihan diubah'),
      'delete_workout' => tr('Workout Deleted', 'Latihan dihapus'),
      'set_exercise_load' => tr('Exercise Changed', 'Gerakan diubah'),
      'create_own_goal' => tr('Goal Added', 'Target ditambah'),
      'update_own_goal' => tr('Goal Changed', 'Target diubah'),
      'delete_own_goal' => tr('Goal Deleted', 'Target dihapus'),
      'create_habit' => tr('Habit Added', 'Kebiasaan ditambah'),
      'update_habit' => tr('Habit Changed', 'Kebiasaan diubah'),
      'delete_habit' => tr('Habit Deleted', 'Kebiasaan dihapus'),
      'add_events' => tr('Activity Added', 'Kegiatan ditambah'),
      'update_event' => tr('Activity Changed', 'Kegiatan diubah'),
      'delete_event' => tr('Activity Deleted', 'Kegiatan dihapus'),
      'add_classes' => tr('Classes Added', 'Kelas ditambah'),
      'update_class' => tr('Class Changed', 'Kelas diubah'),
      'delete_class' => tr('Class Deleted', 'Kelas dihapus'),
      'update_transaction' => tr('Transaction Changed', 'Transaksi diubah'),
      'control_focus' => tr('Done', 'Selesai'),
      'update_reminder' => tr('Reminder Changed', 'Pengingat diubah'),
      'update_debt' => tr('Debt Changed', 'Utang diubah'),
      'update_subscription' => tr('Subscription Changed', 'Langganan diubah'),
      'delete_subscription' => tr('Subscription Deleted', 'Langganan dihapus'),
      'update_card' => tr('Flash Card Changed', 'Kartu hafalan diubah'),
      'delete_card' => tr('Flash Card Deleted', 'Kartu hafalan dihapus'),
      'update_card_deck' => tr('Deck Changed', 'Dek diubah'),
      'delete_card_deck' => tr('Deck Deleted', 'Dek dihapus'),
      'set_grade_target' => tr('Target Changed', 'Target diubah'),
      'delete_grade' => tr('Grade Deleted', 'Nilai dihapus'),
      'delete_journal' => tr('Journal Deleted', 'Jurnal dihapus'),
      'delete_sleep' || 'delete_weight' => tr('Deleted', 'Dihapus'),
      'create_debt' => tr('Debt Written Down', 'Utang dicatat'),
      'record_debt_payment' => tr('Payment Recorded', 'Pembayaran dicatat'),
      'split_bill' => tr('Bill Split', 'Tagihan dibagi'),
      'delete_debt' => tr('Debt Deleted', 'Utang dihapus'),
      'write_journal' => tr('Journal Written', 'Jurnal ditulis'),
      'log_water' => tr('Water Recorded', 'Air minum dicatat'),
      'log_sleep' => tr('Sleep Recorded', 'Tidur dicatat'),
      'log_weight' => tr('Weight Recorded', 'Berat dicatat'),
      'create_subscription' => tr('Subscription Added', 'Langganan ditambah'),
      'mark_subscription' => tr('Subscription Marked', 'Langganan ditandai'),
      'create_calendar_event' => tr('Calendar Event Created', 'Acara dibuat'),
      'update_calendar_event' => tr('Calendar Event Updated', 'Acara diubah'),
      'delete_calendar_event' => tr('Calendar Event Deleted', 'Acara dihapus'),
      'create_email_draft' => tr('Email Draft Created', 'Draf email dibuat'),
      'send_email' => tr('Email Sent', 'Email terkirim'),
      'record_transaction' => tr('Transaction Recorded', 'Transaksi dicatat'),
      'set_budget' => tr('Budget Updated', 'Anggaran diubah'),
      'update_savings_goal' => tr('Savings Goal Updated', 'Target tabungan diubah'),
      'delete_transaction' => tr('Transaction Deleted', 'Transaksi dihapus'),
      _ => actionName(actionType),
    };
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isUndone = status == 'undone';
    final showUndoButton = canUndo && status == 'executed';
    final showEditButton = onEdit != null && status == 'executed';

    final look = _actionLook(actionType);
    final actions = [
      if (showEditButton)
        _EditResultButton(
          key: ValueKey(proposalId),
          proposalId: proposalId,
          isBusy: isBusy,
          onPressed: onEdit!,
        ),
      if (showUndoButton)
        TextButton(
          key: Key('action_undo_$proposalId'),
          onPressed: isBusy ? null : () => onUndo(),
          child: Text(tr('Undo', 'Urungkan')),
        ),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconBubble(look.icon, isUndone ? JarvisHue.grey : look.hue),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summary,
                      style: textTheme.bodyLarge?.copyWith(
                        color: isUndone ? tokens.textSecondary : null,
                      ),
                    ),
                    if (detail case final String detail)
                      Text(
                        detail,
                        style: textTheme.bodyMedium?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                    Text(
                      isUndone
                          ? tr('Undone', 'Diurungkan')
                          : _formatActionTypeLabel(),
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
          if (actions.isEmpty)
            const SizedBox(height: 6)
          else
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Wrap(spacing: 4, children: actions),
            ),
        ],
      ),
    );
  }
}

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
    return TextButton(
      key: Key('action_edit_result_${widget.proposalId}'),
      onPressed: widget.isBusy || _running ? null : _press,
      child: Text(tr('Edit', 'Ubah')),
    );
  }
}
