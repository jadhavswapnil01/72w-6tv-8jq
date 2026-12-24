// lib/features/trips/money_tab.dart
//
// What the trip costs: the traveller's share against the budget, who pays whom, what the tickets cost, and everything that was bought.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import 'day_line.dart';
import 'expense_sheet.dart';
import 'money.dart';
import 'settle_sheet.dart';
import 'trip_money.dart';
import 'trip_plan.dart';

class MoneyPart extends StatefulWidget {
  const MoneyPart({super.key, required this.trip, required this.title, required this.items, required this.today, this.last});

  final String trip, title;
  final List<TripItem> items;
  final DateTime today;

  /// The trip's last day, while it is not over.
  final DateTime? last;

  @override
  State<MoneyPart> createState() => _MoneyPartState();
}

class _MoneyPartState extends State<MoneyPart> {
  final _money = TripMoney.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_money.ready());
  }

  Future<void> _budget(Purse p) async {
    final got = await showQuickCard<int>(context, builder: (_) => BudgetCard(now: p.budget));
    if (got != null) await _money.budget(widget.trip, got == 0 ? null : got);
  }

  Future<void> _edit(Purse p, {Expense? of, TripItem? ticket}) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final got = await showQuickCard<ExpenseDone>(
      context,
      builder: (_) => ExpenseSheet(purse: p, today: widget.today, of: of, ticket: ticket),
    );
    if (got == null) return;
    if (got.gone) {
      await _money.drop(widget.trip, of!);
      _undo(messenger, '${of.name} is gone', () => _money.put(widget.trip, of));
    } else {
      await _money.put(widget.trip, got.expense!);
    }
  }

  void _undo(ScaffoldMessengerState? messenger, String text, Future<void> Function() back) {
    if (messenger == null) return;
    AppFeedback.showOn(
      messenger,
      text,
      haptic: false,
      duration: const Duration(seconds: 8),
      action: SnackBarAction(label: 'Undo', onPressed: () => unawaited(back())),
    );
  }

  /// The price of a ticket. Alone there is nothing to ask.
  Future<void> _take(Purse p, TripItem it) async {
    if (p.people.isNotEmpty) return _edit(p, ticket: it);
    unawaited(HapticFeedback.lightImpact());
    final e = priceOf(it, widget.today, among: const [me]), messenger = ScaffoldMessenger.maybeOf(context);
    await _money.put(widget.trip, e);
    _undo(messenger, '${rupees(e.paise)} added', () => _money.drop(widget.trip, e));
  }

  Future<void> _people(Purse p) async {
    final all = await showQuickCard<List<Person>>(context, builder: (_) => PeopleCard(purse: p));
    if (all != null) await _money.people(widget.trip, all);
  }

  Future<void> _settle(Purse p, Settle s) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final paid = await showQuickCard<bool>(
      context,
      builder: (_) => SettleSheet(trip: widget.trip, title: widget.title, settle: s),
    );
    if (paid != true) return;
    unawaited(HapticFeedback.mediumImpact());
    final e = Expense(id: TripMoney.newId('b'), paise: s.paise, day: widget.today, by: s.from, among: [s.to], back: true);
    await _money.put(widget.trip, e);
    _undo(messenger, s.from == me ? 'You paid ${p.nameOf(s.to)}' : '${p.nameOf(s.from)} paid', () => _money.drop(widget.trip, e));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _money.purses,
    builder: (context, all, _) {
      final p = all[widget.trip] ?? const Purse(), offers = p.offers(widget.items), settle = p.settle, kinds = p.byKind;
      final days = <DateTime, List<Expense>>{};
      for (final e in p.spent.reversed) {
        (days[e.day] ??= []).add(e);
      }
      final order = days.keys.toList()..sort((a, b) => b.compareTo(a));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Entrance(
            child: _Head(
              purse: p,
              left: widget.last == null ? null : daysBetween(widget.today, widget.last!) + 1,
              onBudget: () => unawaited(_budget(p)),
              onAdd: () => unawaited(_edit(p)),
              onPeople: () => unawaited(_people(p)),
            ),
          ),
          if (settle.isNotEmpty) ...[
            PartTitle('To settle', note: '${settle.length}'),
            TripCard(
              child: Column(
                children: [
                  for (final (i, s) in settle.indexed) ...[
                    if (i > 0) const _Rule(),
                    _Row(
                      icon: s.to == me ? Icons.south_west_rounded : (s.from == me ? Icons.north_east_rounded : Icons.swap_horiz_rounded),
                      color: s.to == me ? AppColors.successText : (s.from == me ? AppColors.warningText : AppColors.textSecondary),
                      title: s.from == me ? 'You pay ${p.nameOf(s.to)}' : '${p.nameOf(s.from)} pays ${s.to == me ? 'you' : p.nameOf(s.to)}',
                      amount: s.paise,
                      onTap: () => unawaited(_settle(p, s)),
                    ),
                  ],
                ],
              ),
            ),
          ] else if (p.people.isNotEmpty && p.spent.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              child: PointLine(icon: Icons.check_rounded, color: AppColors.successText, text: 'Nobody owes anybody'),
            ),
          if (offers.isNotEmpty) ...[
            const PartTitle('On your tickets'),
            TripCard(
              child: Column(
                children: [
                  for (final (i, it) in offers.indexed) ...[
                    if (i > 0) const _Rule(),
                    _Offer(item: it, onAdd: () => unawaited(_take(p, it)), onSkip: () => unawaited(_money.skip(widget.trip, it.id))),
                  ],
                ],
              ),
            ),
          ],
          if (kinds.length > 1) ...[
            const PartTitle('Where it goes'),
            TripCard(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xs),
              child: Column(
                children: [for (final MapEntry(:key, :value) in kinds.entries) _KindBar(kind: key, paise: value, most: kinds.values.first)],
              ),
            ),
          ],
          for (final d in order) ...[
            PartTitle(
              switch (daysBetween(widget.today, d)) {
                0 => 'Today',
                -1 => 'Yesterday',
                _ => dayText(d),
              },
              note: switch (days[d]!.where((e) => !e.back).fold(0, (n, e) => n + e.paise)) {
                0 => null,
                final n => rupees(n),
              },
            ),
            TripCard(
              child: Column(
                children: [
                  for (final (i, e) in days[d]!.indexed) ...[
                    if (i > 0) const _Rule(),
                    _Row(
                      icon: e.back ? Icons.handshake_outlined : e.kind.icon,
                      title: e.back ? '${p.nameOf(e.by)} paid ${e.among.firstOrNull == me ? 'you' : p.nameOf(e.among.firstOrNull ?? me)}' : e.name,
                      line: e.back || p.people.isEmpty ? null : _who(p, e),
                      amount: e.paise,
                      quiet: e.back,
                      onTap: () => unawaited(e.back ? _payment(p, e) : _edit(p, of: e)),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );

  Future<void> _payment(Purse p, Expense e) async {
    final gone = await confirmAction(
      context,
      title: 'Take this payment back?',
      message: '${rupees(e.paise)} will be open again.',
      confirmLabel: 'Take back',
      icon: Icons.handshake_outlined,
    );
    if (gone) await _money.drop(widget.trip, e);
  }

  static String _who(Purse p, Expense e) {
    final n = p.shares(e).length;
    final whom = e.among.isEmpty || n == p.people.length + 1
        ? 'for everybody'
        : n == 1
        ? 'for ${e.among.single == me ? 'you' : p.nameOf(e.among.single)}'
        : 'for $n of you';
    return '${p.nameOf(e.by)} paid, $whom';
  }
}

class _Rule extends StatelessWidget {
  const _Rule();

  @override
  Widget build(BuildContext context) => Divider(height: 1, indent: 60, color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5));
}

class _Head extends StatelessWidget {
  const _Head({required this.purse, required this.left, required this.onBudget, required this.onAdd, required this.onPeople});

  final Purse purse;

  /// Days left, today with them.
  final int? left;
  final VoidCallback onBudget, onAdd, onPeople;

  @override
  Widget build(BuildContext context) {
    final p = purse, budget = p.budget, mine = p.mine, shared = p.people.isNotEmpty, still = MediaQuery.disableAnimationsOf(context);
    final over = budget != null && mine > budget, rest = budget == null ? 0 : budget - mine, days = left ?? 0;
    final quiet = TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary);
    return TripCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            shared ? 'Your share' : 'Spent',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            alignment: WrapAlignment.spaceBetween,
            spacing: AppSpacing.md,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(end: mine / 100),
                duration: still ? Duration.zero : const Duration(milliseconds: 600),
                curve: AppMotion.enter,
                builder: (_, v, _) => Text(
                  rupees(v.round() * 100),
                  style: TextStyle(fontSize: 32, height: 1.25, fontWeight: FontWeight.w800, letterSpacing: -0.5, color: AppColors.textPrimary),
                ),
              ),
              TextButton.icon(
                onPressed: onBudget,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                ),
                icon: Icon(budget == null ? Icons.add_rounded : Iconsax.edit_2, size: 15),
                label: Text(budget == null ? 'Set a budget' : 'of ${rupees(budget)}'),
              ),
            ],
          ),
          if (budget != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Semantics(
              label: '${(mine * 100 / budget).round()} percent of your budget',
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: (mine / budget).clamp(0.0, 1.0)),
                duration: still ? Duration.zero : const Duration(milliseconds: 600),
                curve: AppMotion.enter,
                builder: (_, v, _) => _Bar(value: v, height: 8, color: over ? AppColors.errorText : AppColors.primary),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                if (over) ...[Icon(Iconsax.warning_2, size: 15, color: AppColors.errorText), const SizedBox(width: 6)],
                Expanded(
                  child: Text(
                    over
                        ? '${rupees(-rest)} over your budget'
                        : ['${rupees(rest)} left', if (days > 1) '${rupees(rest ~/ days ~/ 1000 * 1000)} a day for $days days'].join('  ·  '),
                    style: quiet,
                  ),
                ),
              ],
            ),
          ],
          if (shared && p.total != mine) Text('${rupees(p.total)} together', style: quiet),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(onPressed: onAdd, icon: const Icon(Icons.add_rounded, size: 18), label: const Text('Add an expense')),
              ),
              const SizedBox(width: AppSpacing.sm),
              FilledButton.tonalIcon(
                onPressed: onPeople,
                icon: const Icon(Iconsax.people, size: 18),
                label: Text(shared ? '${p.people.length + 1}' : 'Share'),
              ),
            ],
          ),
          if (p.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              child: Text('Share: add who travels with you, and Saarthi works out who owes whom.', style: quiet),
            ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.value, required this.color, this.height = 6});

  final double value, height;
  final Color color;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: AppRadii.pillAll,
    child: Container(
      height: height,
      color: color.withValues(alpha: 0.14),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: value <= 0 ? 0 : value.clamp(0.02, 1.0),
        child: DecoratedBox(
          decoration: BoxDecoration(color: color, borderRadius: AppRadii.pillAll),
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
}

class _KindBar extends StatelessWidget {
  const _KindBar({required this.kind, required this.paise, required this.most});

  final ExpenseKind kind;
  final int paise, most;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.md),
    child: Row(
      children: [
        Icon(kind.icon, size: 18, color: AppColors.textSecondary),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(kind.label, style: TextStyle(fontSize: 13, height: 1.3, color: AppColors.textPrimary)),
                  ),
                  Text(
                    rupees(paise ~/ 100 * 100),
                    style: TextStyle(fontSize: 13, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              _Bar(value: paise / most, color: AppColors.primary),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, required this.amount, required this.onTap, this.line, this.color, this.quiet = false});

  final IconData icon;
  final String title;
  final String? line;
  final int amount;
  final Color? color;

  /// Nothing was bought with it.
  final bool quiet;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm + 2),
      child: Row(
        children: [
          IconDisc(icon, size: 36, color: color ?? (quiet ? AppColors.textSecondary : null)),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: quiet ? AppColors.textSecondary : AppColors.textPrimary,
                  ),
                ),
                if (line != null)
                  Text(
                    line!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text(
            rupees(amount),
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: quiet ? AppColors.textSecondary : AppColors.textPrimary),
          ),
          if (color != null) ...[const SizedBox(width: AppSpacing.xs), Icon(Iconsax.arrow_right_3, size: 14, color: AppColors.textSecondary)],
        ],
      ),
    ),
  );
}

class _Offer extends StatelessWidget {
  const _Offer({required this.item, required this.onAdd, required this.onSkip});

  final TripItem item;
  final VoidCallback onAdd, onSkip;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs + 2, AppSpacing.xs, AppSpacing.xs + 2),
    child: Row(
      children: [
        IconDisc(item.icon, size: 36),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
              ),
              Text(rupees(item.price!), style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary)),
            ],
          ),
        ),
        TextButton(onPressed: onAdd, child: const Text('Add')),
        IconButton(
          tooltip: 'Not an expense',
          onPressed: onSkip,
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.close_rounded, size: 18, color: AppColors.textSecondary),
        ),
      ],
    ),
  );
}
