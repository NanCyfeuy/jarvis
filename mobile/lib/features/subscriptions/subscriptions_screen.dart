import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/subscription_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/ask_to_delete.dart';
import '../../shared/widgets/button_pair.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/failure_card.dart';
import '../../shared/widgets/list_page.dart';
import '../finance/activity_widgets.dart';
import '../finance/finance_ui.dart';
import 'subscription_labels.dart';
import 'subscription_sheet.dart';

/// Days from today within which one has to be paid soon.
const _soonDays = 7;

void _say(BuildContext context, String? message) {
  if (message != null && context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

/// Marks the next date as paid or skipped, and offers to take that back.
Future<void> settleSubscription(
  BuildContext context,
  SubscriptionTools tools,
  SubscriptionItem item, {
  required bool isPaid,
}) async {
  final controller = tools.subscriptions;
  final due = item.nextDueOn;
  if (due == null || controller.isSaving) {
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  if (!await controller.settle(item.id, due, isPaid: isPaid)) {
    if (context.mounted) {
      _say(context, controller.errorMessage);
    }
    return;
  }
  final wallet = tools.finance.walletById(item.walletId)?.name;
  final day = formatShortDay(due, now: controller.today);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          !isPaid
              ? tr('${item.name}: $day skipped', '${item.name}: $day dilewati')
              : wallet == null
              ? tr('${item.name} is recorded', '${item.name} dicatat')
              : tr(
                  '${item.name} is recorded in $wallet',
                  '${item.name} dicatat di $wallet',
                ),
        ),
        action: SnackBarAction(
          label: tr('Undo', 'Urungkan'),
          onPressed: () async {
            if (!await controller.reopen(item.id, due)) {
              messenger.showSnackBar(
                SnackBar(
                  content: Text(
                    controller.errorMessage ??
                        tr('That did not work.', 'Belum berhasil.'),
                  ),
                ),
              );
            }
          },
        ),
      ),
    );
}

/// What comes back every month or year, and what it costs.
class SubscriptionsScreen extends StatefulWidget {
  const SubscriptionsScreen({super.key, required this.tools});

  final SubscriptionTools tools;

  @override
  State<SubscriptionsScreen> createState() => _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends State<SubscriptionsScreen> {
  SubscriptionTools get _tools => widget.tools;

  @override
  void initState() {
    super.initState();
    // Not while the page is built.
    Future.microtask(() {
      _tools.subscriptions.load();
      if (!_tools.finance.hasLoaded && !_tools.finance.isLoading) {
        _tools.finance.load();
      }
    });
  }

  Future<void> _adopt(SubscriptionCandidate candidate) async {
    final isSure = await askFirst(
      context,
      title: tr(
        'Make ${candidate.name} a subscription?',
        'Jadikan ${candidate.name} langganan?',
      ),
      text: tr(
        'It is no longer recorded by itself. You mark each date as paid, and '
            'only then it is recorded.',
        'Transaksinya tidak lagi dicatat otomatis. Anda menandai setiap '
            'tagihan sudah dibayar, dan baru saat itu dicatat.',
      ),
      action: tr('Make it one', 'Jadikan'),
    );
    if (isSure &&
        mounted &&
        !await _tools.subscriptions.adopt(candidate.id) &&
        mounted) {
      _say(context, _tools.subscriptions.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _tools.subscriptions,
      _tools.finance,
      amountsHidden,
    ]),
    builder: (context, _) {
      final controller = _tools.subscriptions;
      final data = controller.data;
      final error = controller.loadError;
      return AddButtonScope(
        page: 'subscriptions',
        builder: (context, isShown) => Scaffold(
          appBar: SubPageBar(title: tr('Subscriptions', 'Langganan')),
          floatingActionButton: AddButton(
            key: const Key('subscriptions_add'),
            tooltip: tr('Add a subscription', 'Tambah langganan'),
            isShown: isShown,
            onPressed: () => showFinanceSheet<void>(
              context,
              (_) => SubscriptionSheet(tools: _tools),
            ),
          ),
          body: RefreshIndicator(
            onRefresh: controller.load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              // Leaves room for the round button.
              padding: const EdgeInsets.only(top: 8, bottom: 96),
              children: [
                if (error != null)
                  PageItem(
                    child: FailureCard(
                      title: tr(
                        'The subscriptions could not be loaded',
                        'Langganan gagal dimuat',
                      ),
                      message: error,
                      retryKey: const Key('subscriptions_retry'),
                      isRetrying: controller.isLoading,
                      onRetry: controller.load,
                    ),
                  ),
                if (data == null && error == null)
                  const Padding(
                    padding: EdgeInsets.all(48),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                if (data != null) ..._buildLists(context, data),
              ],
            ),
          ),
        ),
      );
    },
  );

  List<Widget> _buildLists(BuildContext context, Subscriptions data) {
    final today = _tools.subscriptions.today;
    final active = data.items.where((item) => item.isActive).toList();
    final soon = <SubscriptionItem>[];
    final later = <SubscriptionItem>[];
    for (final item in active) {
      final due = item.nextDueOn;
      (due != null && daysBetween(today, due) <= _soonDays ? soon : later).add(
        item,
      );
    }
    final paused = data.items.where((item) => !item.isActive).toList();
    final asked = active.where((item) => item.needsLook).toList();
    return [
      for (final (index, total) in data.totals.indexed)
        PageItem(
          gap: 20,
          child: _Costs(total: total, isLead: index == 0),
        ),
      if (data.items.isEmpty)
        PageItem(
          child: Text(
            tr(
              'No subscriptions yet. Add what you pay every month or year, '
                  'such as internet or music. You mark each date as paid; '
                  '$assistantName pays nothing by itself.',
              'Belum ada langganan. Tambahkan yang Anda bayar tiap bulan atau '
                  'tahun, misalnya internet atau musik. Anda yang menandai '
                  'sudah dibayar; $assistantName tidak membayar apa pun sendiri.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      if (soon.isNotEmpty)
        PageItem(
          child: AppCard(
            title: tr('Due soon', 'Segera ditagih'),
            children: [
              for (final item in soon) _SoonCard(tools: _tools, item: item),
            ],
          ),
        ),
      if (later.isNotEmpty)
        PageItem(
          child: AppCard(
            isPlain: true,
            title: tr('Next', 'Berikutnya'),
            children: [
              for (final item in later)
                SubscriptionRow(tools: _tools, item: item),
            ],
          ),
        ),
      if (asked.isNotEmpty)
        PageItem(
          child: AppCard(
            title: tr('Worth a look', 'Perlu dilihat'),
            children: [
              for (final item in asked) _AskCard(tools: _tools, item: item),
            ],
          ),
        ),
      if (paused.isNotEmpty)
        PageItem(
          child: AppCard(
            isPlain: true,
            title: tr('Paused', 'Dijeda'),
            children: [
              for (final item in paused)
                SubscriptionRow(tools: _tools, item: item),
            ],
          ),
        ),
      if (data.candidates.isNotEmpty)
        PageItem(
          child: AppCard(
            isPlain: true,
            title: tr('From recurring transactions', 'Dari transaksi rutin'),
            children: [
              for (final candidate in data.candidates)
                AppRow(
                  title: candidate.name,
                  subtitle: [
                    shownMoney(candidate.amount, candidate.currency),
                    everyPeriod(candidate.frequency, candidate.interval),
                  ].join(' · '),
                  trailing: TextButton(
                    key: Key('subscription_adopt_${candidate.id}'),
                    onPressed: _tools.subscriptions.isSaving
                        ? null
                        : () => _adopt(candidate),
                    child: Text(tr('Make it one', 'Jadikan')),
                  ),
                ),
            ],
          ),
        ),
    ];
  }
}

/// What all of them cost in a month and in a year.
class _Costs extends StatelessWidget {
  const _Costs({required this.total, required this.isLead});

  final SubscriptionTotal total;
  final bool isLead;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isLead
                ? tr('Per month', 'Per bulan')
                : tr(
                    'Per month in ${total.currency}',
                    'Per bulan dalam ${total.currency}',
                  ),
            style: textTheme.bodySmall,
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              shownMoney(total.perMonth, total.currency),
              key: Key('subscriptions_month_${total.currency}'),
              style: (isLead ? textTheme.displaySmall : textTheme.headlineSmall)
                  ?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
          ),
          Text(
            tr(
              '${shownMoney(total.perYear, total.currency)} a year',
              '${shownMoney(total.perYear, total.currency)} setahun',
            ),
            style: textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _Amount extends StatelessWidget {
  const _Amount(this.item);

  final SubscriptionItem item;

  @override
  Widget build(BuildContext context) => Text(
    shownMoney(item.amount, item.currency),
    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );
}

/// A subscription with its next date and amount.
class SubscriptionRow extends StatelessWidget {
  const SubscriptionRow({
    super.key,
    required this.tools,
    required this.item,
    this.subtitle,
  });

  final SubscriptionTools tools;
  final SubscriptionItem item;
  final Widget? subtitle;

  @override
  Widget build(BuildContext context) {
    final category = categoryFor(tools.finance.categories, item.category);
    final due = item.nextDueOn;
    return AppRow(
      key: Key('subscription_${item.id}'),
      leading: ApiBubble(categoryIconData(category.icon), category.color),
      title: item.name,
      subtitle: subtitle != null
          ? null
          : [
              if (due != null && item.isActive)
                dueDay(due, tools.subscriptions.today),
              everyPeriod(item.frequency, item.interval),
            ].join(' · '),
      subtitleWidget: subtitle,
      trailing: _Amount(item),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SubscriptionScreen(tools: tools, id: item.id),
        ),
      ),
    );
  }
}

/// The two buttons that settle the next date.
class _SettleButtons extends StatelessWidget {
  const _SettleButtons({
    required this.tools,
    required this.item,
    required this.height,
  });

  final SubscriptionTools tools;
  final SubscriptionItem item;
  final double height;

  @override
  Widget build(BuildContext context) {
    final isBusy = tools.subscriptions.isSaving;
    return ButtonPair(
      height: height,
      other: (
        key: Key('subscription_skip_${item.id}'),
        label: tr('Skip', 'Lewati'),
        onPressed: isBusy
            ? null
            : () => settleSubscription(context, tools, item, isPaid: false),
      ),
      main: (
        key: Key('subscription_pay_${item.id}'),
        label: tr('Paid', 'Sudah dibayar'),
        onPressed: isBusy
            ? null
            : () => settleSubscription(context, tools, item, isPaid: true),
      ),
    );
  }
}

class _SoonCard extends StatelessWidget {
  const _SoonCard({required this.tools, required this.item});

  final SubscriptionTools tools;
  final SubscriptionItem item;

  @override
  Widget build(BuildContext context) {
    final wallet = tools.finance.walletById(item.walletId)?.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SubscriptionRow(
          tools: tools,
          item: item,
          subtitle: Text(
            [
              dueDay(item.nextDueOn!, tools.subscriptions.today),
              if (wallet != null) tr('from $wallet', 'dari $wallet'),
            ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.jarvis.semanticWarning,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: _SettleButtons(tools: tools, item: item, height: 42),
        ),
      ],
    );
  }
}

/// Asks whether one is still needed.
class _AskCard extends StatelessWidget {
  const _AskCard({required this.tools, required this.item});

  final SubscriptionTools tools;
  final SubscriptionItem item;

  @override
  Widget build(BuildContext context) {
    final controller = tools.subscriptions;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 14,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              LucideIcons.eye,
              size: 20,
              color: context.jarvis.semanticWarning,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    askIfNeeded(item, controller.today),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                Wrap(
                  alignment: WrapAlignment.end,
                  children: [
                    TextButton(
                      key: Key('subscription_pause_${item.id}'),
                      onPressed: controller.isSaving
                          ? null
                          : () => _change(
                              context,
                              controller.save({
                                'is_active': false,
                              }, id: item.id),
                            ),
                      child: Text(tr('Pause', 'Jeda')),
                    ),
                    TextButton(
                      key: Key('subscription_used_${item.id}'),
                      onPressed: controller.isSaving
                          ? null
                          : () =>
                                _change(context, controller.markUsed(item.id)),
                      child: Text(tr('Still used', 'Masih dipakai')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _change(BuildContext context, Future<bool> change) async {
    if (!await change && context.mounted) {
      _say(context, tools.subscriptions.errorMessage);
    }
  }
}

/// One subscription with everything that can be done with it.
class SubscriptionScreen extends StatelessWidget {
  const SubscriptionScreen({super.key, required this.tools, required this.id});

  final SubscriptionTools tools;
  final String id;

  Future<void> _delete(BuildContext context, SubscriptionItem item) async {
    final title = tr('Delete ${item.name}?', 'Hapus ${item.name}?');
    final text = tr(
      '$assistantName does not cancel it with the company.',
      '$assistantName tidak menghentikan langganannya di penyedianya.',
    );
    bool? withTransactions;
    if (item.paymentCount > 0) {
      withTransactions = await askToDelete(
        context,
        title: title,
        message: text,
        transactions: item.paymentCount,
      );
      if (withTransactions == null) {
        return;
      }
    } else if (!await askFirst(
      context,
      title: title,
      text: text,
      action: tr('Delete', 'Hapus'),
      isLoss: true,
    )) {
      return;
    }
    if (!context.mounted) {
      return;
    }
    final navigator = Navigator.of(context);
    if (await tools.subscriptions.remove(
      item.id,
      withTransactions: withTransactions,
    )) {
      navigator.pop();
    } else if (context.mounted) {
      _say(context, tools.subscriptions.errorMessage);
    }
  }

  Future<void> _change(BuildContext context, Future<bool> change) async {
    if (!await change && context.mounted) {
      _say(context, tools.subscriptions.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      tools.subscriptions,
      tools.finance,
      amountsHidden,
    ]),
    builder: (context, _) {
      final controller = tools.subscriptions;
      final item = controller.byId(id);
      if (item == null) {
        return SubPage(
          title: tr('Subscriptions', 'Langganan'),
          children: [
            EmptyText(
              tr(
                'This subscription no longer exists.',
                'Langganan ini sudah tidak ada.',
              ),
            ),
          ],
        );
      }
      final due = item.nextDueOn;
      final used = item.lastUsedOn;
      final isPaused = !item.isActive;
      return ListPage(
        title: item.name,
        actions: [
          IconButton(
            key: const Key('subscription_edit'),
            tooltip: tr('Edit', 'Ubah'),
            onPressed: () => showFinanceSheet<void>(
              context,
              (_) => SubscriptionSheet(tools: tools, item: item),
            ),
            icon: const Icon(LucideIcons.pencil, size: 22),
          ),
          IconButton(
            key: const Key('subscription_delete'),
            tooltip: tr('Delete', 'Hapus'),
            onPressed: controller.isSaving
                ? null
                : () => _delete(context, item),
            icon: const Icon(LucideIcons.trash2, size: 22),
          ),
          const SizedBox(width: 4),
        ],
        button: isPaused || due == null
            ? null
            : _SettleButtons(tools: tools, item: item, height: 52),
        children: [
          Fact(
            shownMoney(item.amount, item.currency),
            [
              everyPeriod(item.frequency, item.interval),
              if (item.frequency != 'monthly' || item.interval != 1)
                tr(
                  '${shownMoney(item.perMonth, item.currency)} per month',
                  '${shownMoney(item.perMonth, item.currency)} per bulan',
                ),
            ].join(' · '),
            isLead: true,
          ),
          AppCard(
            children: [
              ValueRow(
                icon: LucideIcons.calendar,
                label: tr('Next date', 'Tanggal berikutnya'),
                value: isPaused || due == null
                    ? tr('Paused', 'Dijeda')
                    : formatDay(due, now: controller.today),
              ),
              ValueRow(
                icon: LucideIcons.wallet,
                label: tr('Paid from', 'Dibayar dari'),
                value: tools.finance.walletById(item.walletId)?.name ?? '',
              ),
              ValueRow(
                icon: LucideIcons.bell,
                label: tr('Reminder', 'Pengingat'),
                value: remindLabel(item.remindDays),
              ),
              ValueRow(
                icon: LucideIcons.eye,
                label: tr('Last marked as used', 'Terakhir ditandai dipakai'),
                value: used == null
                    ? tr('Never', 'Belum pernah')
                    : formatDay(used, now: controller.today),
              ),
            ],
          ),
          AppCard(
            children: [
              if (!isPaused)
                AppRow(
                  key: const Key('subscription_used'),
                  minHeight: 52,
                  leading: const Icon(LucideIcons.check, size: 22),
                  title: tr('I still use it', 'Masih dipakai'),
                  onTap: controller.isSaving
                      ? null
                      : () => _change(context, controller.markUsed(id)),
                ),
              AppRow(
                key: const Key('subscription_pause'),
                minHeight: 52,
                leading: Icon(
                  isPaused ? LucideIcons.play : LucideIcons.pause,
                  size: 22,
                ),
                title: isPaused
                    ? tr('Continue', 'Lanjutkan')
                    : tr('Pause', 'Jeda'),
                subtitle: isPaused
                    ? null
                    : tr(
                        'No reminder, and it does not count in the totals',
                        'Tanpa pengingat dan tidak dihitung di jumlahnya',
                      ),
                onTap: controller.isSaving
                    ? null
                    : () => _change(
                        context,
                        controller.save({'is_active': isPaused}, id: id),
                      ),
              ),
            ],
          ),
        ],
      );
    },
  );
}
