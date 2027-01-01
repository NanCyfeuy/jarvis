import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/vision/vision_image_picker.dart';
import '../../shared/widgets/app_ui.dart';
import '../finance/activity_widgets.dart';
import '../finance/finance_shell.dart';
import '../routines/routines_card.dart';
import 'home_controller.dart';
import 'home_failure_card.dart';

/// The summary of the day, the money of the month, and the routines.
class OverviewScreen extends StatefulWidget {
  const OverviewScreen({
    super.key,
    required this.controller,
    this.onScanReceipt,
    this.onOpenFinance,
  });

  final HomeController controller;
  final ValueChanged<VisionImageSource>? onScanReceipt;
  final ValueChanged<FinanceEntryPoint>? onOpenFinance;

  @override
  State<OverviewScreen> createState() => _OverviewScreenState();
}

class _OverviewScreenState extends State<OverviewScreen> {
  bool _showAllHighlights = false;

  static const _highlightPreview = 3;

  @override
  void initState() {
    super.initState();
    if (!widget.controller.hasLoaded && !widget.controller.isLoading) {
      widget.controller.load();
    }
  }

  @override
  void didUpdateWidget(covariant OverviewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.controller.hasLoaded && !widget.controller.isLoading) {
      widget.controller.load();
    }
  }

  /// The failure card of [part], unless the error banner says the same.
  List<Widget> _failureCard(HomePart part) {
    final controller = widget.controller;
    final message = controller.failureOf(part);
    if (message == null || message == controller.errorMessage) {
      return const <Widget>[];
    }
    return [
      const SizedBox(height: JarvisSpacing.sectionGap),
      HomeFailureCard(
        key: Key('home_error_${part.name}'),
        part: part,
        message: message,
        hasData: controller.hasData(part),
        isRetrying: controller.isRetrying(part),
        onRetry: () => controller.retry(part),
      ),
    ];
  }

  Widget _buildBriefing(DailyBriefingItem briefing) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isRefreshing = widget.controller.isRefreshingBriefing;
    final canExpand = briefing.highlights.length > _highlightPreview;
    final highlights = _showAllHighlights
        ? briefing.highlights
        : briefing.highlights.take(_highlightPreview).toList();
    final source = [
      if (briefing.generatedBy == 'llm') tr('Written by AI', 'Ditulis AI'),
      if (briefing.quietHoursActive) tr('Quiet hours', 'Jam tenang'),
    ].join(' · ');

    return Column(
      key: const Key('home_daily_briefing_card'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                tr('Summary of the day', 'Ringkasan hari ini'),
                style: textTheme.titleSmall,
              ),
            ),
            IconButton(
              key: const Key('home_briefing_refresh_button'),
              onPressed: isRefreshing
                  ? null
                  : widget.controller.refreshBriefing,
              tooltip: tr('Refresh the summary', 'Perbarui ringkasan'),
              icon: isRefreshing
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.refreshCw, size: 20),
            ),
          ],
        ),
        Text(
          briefing.summaryText,
          style: textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w400,
            height: 1.4,
          ),
        ),
        if (source.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(source, style: textTheme.bodySmall),
        ],
        if (highlights.isNotEmpty) const SizedBox(height: 12),
        for (final highlight in highlights)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(highlight, style: textTheme.bodyLarge),
          ),
        if (canExpand)
          TextButton(
            key: const Key('home_briefing_highlights_toggle'),
            onPressed: () =>
                setState(() => _showAllHighlights = !_showAllHighlights),
            style: TextButton.styleFrom(
              minimumSize: const Size.square(JarvisSpacing.minTouchTarget),
              padding: EdgeInsets.zero,
              alignment: Alignment.centerLeft,
            ),
            child: Text(
              _showAllHighlights
                  ? tr('Show less', 'Tampilkan sedikit')
                  : tr(
                      'Show all (${briefing.highlights.length})',
                      'Tampilkan semua (${briefing.highlights.length})',
                    ),
            ),
          ),
        for (final insight in briefing.insights)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: HueTag(insight.title, switch (insight.severity
                .toLowerCase()) {
              'high' => JarvisHue.red,
              'medium' => JarvisHue.orange,
              _ => JarvisHue.blue,
            }),
          ),
        const SizedBox(height: 8),
        Divider(height: 1, color: tokens.borderSubtle),
      ],
    );
  }

  Future<void> _openScanReceiptSheet() async {
    final tokens = context.jarvis;
    final source = await showModalBottomSheet<VisionImageSource>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final sheetTextTheme = Theme.of(sheetContext).textTheme;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              key: const Key('home_scan_receipt_sheet'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr('Scan Receipt', 'Pindai struk'),
                  style: sheetTextTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                Text(
                  tr(
                    'Choose a photo of the receipt. $assistantName reads it in the chat.',
                    'Pilih foto struk. $assistantName membacanya di chat.',
                  ),
                  style: sheetTextTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  key: const Key('home_scan_receipt_camera_btn'),
                  onPressed: () =>
                      Navigator.of(sheetContext).pop(VisionImageSource.camera),
                  icon: const Icon(LucideIcons.camera, size: 18),
                  label: Text(tr('Take a photo', 'Ambil foto')),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('home_scan_receipt_gallery_btn'),
                  onPressed: () =>
                      Navigator.of(sheetContext).pop(VisionImageSource.gallery),
                  icon: const Icon(LucideIcons.images, size: 18),
                  label: Text(
                    tr('Choose from the gallery', 'Pilih dari galeri'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (source != null && mounted) {
      widget.onScanReceipt?.call(source);
    }
  }

  Widget _buildFinance(FinanceSummaryItem finance) {
    final tokens = context.jarvis;
    final currency = finance.currency.isNotEmpty ? finance.currency : 'IDR';
    void open(FinanceEntryPoint page) => widget.onOpenFinance?.call(page);

    return Column(
      key: const Key('home_finance_card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          title: tr('Money this month', 'Keuangan bulan ini'),
          children: [
            ValueRow(
              label: tr('Spent', 'Keluar'),
              value: shownMoney(finance.totalExpense, currency),
              valueColor: tokens.textPrimary,
            ),
            ValueRow(
              label: tr('Income', 'Masuk'),
              value: shownMoney(finance.totalIncome, currency),
              valueColor: tokens.semanticSuccess,
            ),
            ValueRow(
              label: tr('Net', 'Selisih'),
              value: shownMoney(finance.netCashflow, currency),
              valueColor: finance.netCashflow >= 0
                  ? tokens.semanticSuccess
                  : tokens.semanticDanger,
            ),
          ],
        ),
        const SizedBox(height: 16),
        AppCard(
          children: [
            ValueRow(
              key: const Key('home_finance_add_btn'),
              icon: LucideIcons.plus,
              label: tr('Record an entry', 'Catat transaksi'),
              onTap: () => open(FinanceEntryPoint.addSheet),
            ),
            if (widget.onScanReceipt != null)
              ValueRow(
                key: const Key('home_finance_scan_btn'),
                icon: LucideIcons.scanText,
                label: tr('Scan Receipt', 'Pindai struk'),
                onTap: _openScanReceiptSheet,
              ),
            ValueRow(
              key: const Key('home_finance_history_btn'),
              icon: LucideIcons.history,
              label: tr('History', 'Riwayat'),
              onTap: () => open(FinanceEntryPoint.transactions),
            ),
            ValueRow(
              key: const Key('home_finance_budget_btn'),
              icon: LucideIcons.chartPie,
              label: tr('Budget', 'Anggaran'),
              onTap: () => open(FinanceEntryPoint.budgets),
            ),
          ],
        ),
        if (finance.budgets.isNotEmpty) ...[
          const SizedBox(height: 16),
          AppCard(
            title: tr('Budgets', 'Anggaran'),
            children: [
              for (final budget in finance.budgets) _buildBudgetRow(budget),
            ],
          ),
        ],
        if (finance.goals.isNotEmpty) ...[
          const SizedBox(height: 16),
          AppCard(
            title: tr('Savings goals', 'Target tabungan'),
            trailing: TextButton(
              key: const Key('home_goals_open'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.only(left: 12),
              ),
              onPressed: () => open(FinanceEntryPoint.goals),
              child: Text(tr('Manage', 'Atur')),
            ),
            children: [for (final goal in finance.goals) _buildGoalRow(goal)],
          ),
        ],
      ],
    );
  }

  Widget _buildBar({
    required String name,
    required String detail,
    required String amount,
    required double part,
    required Color color,
    Color? detailColor,
  }) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 12,
              runSpacing: 2,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(name, style: textTheme.bodyLarge),
                if (amount.isNotEmpty) Text(amount, style: textTheme.bodySmall),
                if (detail.isNotEmpty)
                  Text(
                    detail,
                    style: textTheme.bodySmall?.copyWith(
                      color: detailColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: part),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => LinearProgressIndicator(
                value: value,
                minHeight: 6,
                backgroundColor: context.jarvis.bgSurfaceRaised,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBudgetRow(FinanceBudgetStatusItem budget) {
    final tokens = context.jarvis;
    final isWarning = !budget.isOverBudget && budget.percentUsed >= 80;
    final color = budget.isOverBudget
        ? tokens.semanticDanger
        : isWarning
        ? tokens.semanticWarning
        : tokens.brandAccent;
    final currency = budget.currency.isNotEmpty ? budget.currency : 'IDR';
    return _buildBar(
      name: budget.label(
        budget.category == 'overall'
            ? tr('Overall', 'Keseluruhan')
            : categoryFor(
                widget.controller.financeCategories,
                budget.category,
              ).name,
      ),
      detail: budget.isOverBudget
          ? tr('Over budget', 'Lewat anggaran')
          : isWarning
          ? '${budget.percentUsed.round()}%'
          : '',
      detailColor: color,
      amount:
          '${shownMoney(budget.spent, currency)} / ${shownMoney(budget.monthlyLimit, currency)}',
      part: (budget.percentUsed / 100).clamp(0, 1),
      color: color,
    );
  }

  Widget _buildGoalRow(FinanceGoalItem goal) {
    final color = context.jarvis.semanticSuccess;
    return _buildBar(
      name: goal.name,
      detail: '${goal.percentSaved}%',
      detailColor: color,
      amount: '',
      part: (goal.percentSaved / 100).clamp(0, 1),
      color: color,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: SubPageBar(
        title: tr('Summary and routines', 'Ringkasan dan rutinitas'),
      ),
      body: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final briefing = widget.controller.briefing;
          final finance = widget.controller.financeSummary;
          final error = widget.controller.errorMessage;
          return RefreshIndicator(
            onRefresh: widget.controller.load,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null) ...[
                    const SizedBox(height: JarvisSpacing.sectionGap),
                    HomeErrorCard(controller: widget.controller),
                  ],
                  if (briefing != null) ...[
                    const SizedBox(height: JarvisSpacing.sectionGap),
                    _buildBriefing(briefing),
                  ],
                  ..._failureCard(HomePart.briefing),
                  if (finance != null) ...[
                    const SizedBox(height: JarvisSpacing.sectionGap),
                    _buildFinance(finance),
                  ],
                  ..._failureCard(HomePart.finance),
                  const SizedBox(height: JarvisSpacing.sectionGap),
                  RoutinesCard(controller: widget.controller),
                  ..._failureCard(HomePart.routines),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
