import 'package:flutter/material.dart';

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

  Widget _buildBriefingCard(
    DailyBriefingItem briefing,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    final isRefreshing = widget.controller.isRefreshingBriefing;
    final sourceLabel = briefing.generatedBy == 'llm' ? 'AI' : tr('Summary', 'Ringkasan');
    final canExpand = briefing.highlights.length > _highlightPreview;
    final highlights = _showAllHighlights
        ? briefing.highlights
        : briefing.highlights.take(_highlightPreview).toList();

    return Container(
      key: const Key('home_daily_briefing_card'),
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(tr('Summary of the day', 'Ringkasan hari ini'), style: textTheme.titleSmall),
                    _buildBriefingBadge(
                      label: sourceLabel,
                      fg: tokens.brandOnAccentContainer,
                      bg: tokens.brandAccentContainer,
                      border: tokens.brandAccent,
                      textTheme: textTheme,
                    ),
                    if (briefing.quietHoursActive)
                      _buildBriefingBadge(
                        label: tr('Quiet hours', 'Jam tenang'),
                        fg: tokens.textSecondary,
                        bg: tokens.bgSurfaceRaised,
                        border: tokens.borderStrong,
                        textTheme: textTheme,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: const Key('home_briefing_refresh_button'),
                onPressed: isRefreshing
                    ? null
                    : widget.controller.refreshBriefing,
                tooltip: tr('Refresh the summary', 'Perbarui ringkasan'),
                constraints: const BoxConstraints(
                  minWidth: JarvisSpacing.minTouchTarget,
                  minHeight: JarvisSpacing.minTouchTarget,
                ),
                padding: EdgeInsets.zero,
                icon: isRefreshing
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: tokens.brandAccent,
                        ),
                      )
                    : Icon(Icons.refresh, size: 18, color: tokens.brandAccent),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(briefing.summaryText, style: textTheme.bodyMedium),
          if (highlights.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (var i = 0; i < highlights.length; i++) ...[
              if (i > 0) const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '• ',
                    style: textTheme.bodySmall?.copyWith(
                      color: tokens.brandAccent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      highlights[i],
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
          if (canExpand)
            TextButton(
              key: const Key('home_briefing_highlights_toggle'),
              onPressed: () =>
                  setState(() => _showAllHighlights = !_showAllHighlights),
              style: TextButton.styleFrom(
                minimumSize: const Size.square(JarvisSpacing.minTouchTarget),
                padding: EdgeInsets.zero,
                alignment: Alignment.centerLeft,
                tapTargetSize: MaterialTapTargetSize.padded,
                visualDensity: VisualDensity.standard,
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
          if (briefing.insights.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final insight in briefing.insights)
                  _buildInsightChip(insight, tokens, textTheme),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBriefingBadge({
    required String label,
    required Color fg,
    required Color bg,
    required Color border,
    required TextTheme textTheme,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(JarvisRadii.pill),
        border: Border.all(color: border),
      ),
      child: Text(label, style: textTheme.labelSmall?.copyWith(color: fg)),
    );
  }

  Widget _buildInsightChip(
    ProactiveInsightItem insight,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    final (fg, bg, border) = switch (insight.severity.toLowerCase()) {
      'high' => (
        tokens.semanticDanger,
        tokens.semanticDangerSurface,
        tokens.semanticDangerBorder,
      ),
      'medium' => (
        tokens.semanticWarning,
        tokens.semanticWarningSurface,
        tokens.semanticWarningBorder,
      ),
      _ => (
        tokens.brandAccent,
        tokens.brandAccentContainer,
        tokens.brandAccent,
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(JarvisRadii.pill),
        border: Border.all(color: border),
      ),
      child: Text(
        insight.title,
        style: textTheme.labelSmall?.copyWith(color: fg),
      ),
    );
  }

  Future<void> _openScanReceiptSheet() async {
    final tokens = context.jarvis;
    final source = await showModalBottomSheet<VisionImageSource>(
      context: context,
      backgroundColor: tokens.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(JarvisRadii.card),
        ),
      ),
      builder: (sheetContext) {
        final sheetTextTheme = Theme.of(sheetContext).textTheme;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
            child: Column(
              key: const Key('home_scan_receipt_sheet'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Scan Receipt', 'Pindai struk'), style: sheetTextTheme.titleMedium),
                const SizedBox(height: 6),
                Text(
                  tr(
                    'Choose a photo of the receipt. JARVIS reads it in the chat.',
                    'Pilih foto struk. JARVIS membacanya di chat.',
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
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: Text(tr('Take a photo', 'Ambil foto')),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('home_scan_receipt_gallery_btn'),
                  onPressed: () =>
                      Navigator.of(sheetContext).pop(VisionImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: Text(tr('Choose from the gallery', 'Pilih dari galeri')),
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

  Widget _buildFinanceCard(
    FinanceSummaryItem finance,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    final currency = finance.currency.isNotEmpty ? finance.currency : 'IDR';
    final netColor = finance.netCashflow >= 0
        ? tokens.semanticSuccess
        : tokens.semanticDanger;

    Widget buildMetricCell({
      required String label,
      required String value,
      required Color valueColor,
    }) {
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: tokens.bgSurfaceRaised,
            borderRadius: BorderRadius.circular(JarvisRadii.button),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(color: tokens.textMuted),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  maxLines: 1,
                  style: textTheme.labelMedium?.copyWith(
                    color: valueColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      key: const Key('home_finance_card'),
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.account_balance_wallet_outlined,
                    size: 16,
                    color: tokens.brandAccent,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      tr('Money this month', 'Keuangan bulan ini'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  OutlinedButton(
                    key: const Key('home_finance_budget_btn'),
                    onPressed: () =>
                        widget.onOpenFinance?.call(FinanceEntryPoint.budgets),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                    child: Text(tr('Budget', 'Anggaran')),
                  ),
                  FilledButton(
                    key: const Key('home_finance_add_btn'),
                    onPressed: () =>
                        widget.onOpenFinance?.call(FinanceEntryPoint.addSheet),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                    child: Text(tr('+ Record', '+ Catat')),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              buildMetricCell(
                label: tr('Spent', 'Keluar'),
                value: formatMoney(finance.totalExpense, currency),
                valueColor: tokens.textPrimary,
              ),
              const SizedBox(width: 6),
              buildMetricCell(
                label: tr('Income', 'Masuk'),
                value: formatMoney(finance.totalIncome, currency),
                valueColor: tokens.semanticSuccess,
              ),
              const SizedBox(width: 6),
              buildMetricCell(
                label: tr('Net', 'Selisih'),
                value: formatMoney(finance.netCashflow, currency),
                valueColor: netColor,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (widget.onScanReceipt != null) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('home_finance_scan_btn'),
                    onPressed: _openScanReceiptSheet,
                    icon: const Icon(
                      Icons.document_scanner_outlined,
                      size: 16,
                    ),
                    label: Text(
                      tr('Scan Receipt', 'Pindai struk'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('home_finance_history_btn'),
                  onPressed: () => widget.onOpenFinance?.call(
                    FinanceEntryPoint.transactions,
                  ),
                  icon: const Icon(Icons.history_outlined, size: 16),
                  label: Text(
                    tr('History', 'Riwayat'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    visualDensity: VisualDensity.standard,
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                ),
              ),
            ],
          ),
          if (finance.budgets.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              tr('Budgets', 'Anggaran'),
              style: textTheme.labelMedium?.copyWith(color: tokens.textMuted),
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < finance.budgets.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _buildBudgetRow(finance.budgets[i], tokens, textTheme),
            ],
          ],
          if (finance.goals.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Savings goals', 'Target tabungan'),
                    style: textTheme.labelMedium?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                ),
                TextButton(
                  key: const Key('home_goals_open'),
                  onPressed: () =>
                      widget.onOpenFinance?.call(FinanceEntryPoint.goals),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  child: Text(tr('Manage', 'Atur')),
                ),
              ],
            ),
            for (var i = 0; i < finance.goals.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _buildGoalRow(finance.goals[i], tokens, textTheme),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildBudgetRow(
    FinanceBudgetStatusItem budget,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    final isWarning = !budget.isOverBudget && budget.percentUsed >= 80;
    final barColor = budget.isOverBudget
        ? tokens.semanticDanger
        : isWarning
        ? tokens.semanticWarning
        : tokens.brandAccent;
    final progress = (budget.percentUsed / 100.0).clamp(0.0, 1.0);
    final budgetCurrency = budget.currency.isNotEmpty ? budget.currency : 'IDR';
    final categoryLabel = budget.category == 'overall'
        ? tr('Overall', 'Keseluruhan')
        : categoryFor(widget.controller.financeCategories, budget.category).name;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  budget.label(categoryLabel),
                  style: textTheme.bodySmall?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (budget.isOverBudget)
                  _buildBriefingBadge(
                    label: tr('Over budget', 'Lewat anggaran'),
                    fg: tokens.semanticDanger,
                    bg: tokens.semanticDangerSurface,
                    border: tokens.semanticDangerBorder,
                    textTheme: textTheme,
                  )
                else if (isWarning)
                  _buildBriefingBadge(
                    label: '${budget.percentUsed.round()}%',
                    fg: tokens.semanticWarning,
                    bg: tokens.semanticWarningSurface,
                    border: tokens.semanticWarningBorder,
                    textTheme: textTheme,
                  ),
              ],
            ),
            Text(
              '${formatMoney(budget.spent, budgetCurrency)} / ${formatMoney(budget.monthlyLimit, budgetCurrency)}',
              style: textTheme.labelSmall?.copyWith(
                color: tokens.textSecondary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(JarvisRadii.pill),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 5,
            backgroundColor: tokens.bgSurfaceRaised,
            valueColor: AlwaysStoppedAnimation<Color>(barColor),
          ),
        ),
      ],
    );
  }

  Widget _buildGoalRow(
    FinanceGoalItem goal,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                goal.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${goal.percentSaved}%',
              style: textTheme.labelSmall?.copyWith(
                color: tokens.semanticSuccess,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(JarvisRadii.pill),
          child: LinearProgressIndicator(
            value: goal.percentSaved / 100,
            minHeight: 5,
            backgroundColor: tokens.bgSurfaceRaised,
            valueColor: AlwaysStoppedAnimation<Color>(tokens.semanticSuccess),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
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
                    _buildBriefingCard(briefing, tokens, textTheme),
                  ],
                  ..._failureCard(HomePart.briefing),
                  if (finance != null) ...[
                    const SizedBox(height: JarvisSpacing.sectionGap),
                    _buildFinanceCard(finance, tokens, textTheme),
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
