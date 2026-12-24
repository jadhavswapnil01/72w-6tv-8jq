// lib/features/trips/expense_sheet.dart
//
// One expense in a few taps: the amount, what for, who paid, for whom. What the words say picks the kind.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../services/api_service.dart';
import '../../utils/app_colors.dart';
import '../groups/group_repository.dart';
import 'money.dart';
import 'trip_money.dart';
import 'trip_plan.dart';

/// What came out of the sheet. [gone]: delete it.
typedef ExpenseDone = ({Expense? expense, bool gone});

/// The price of a ticket as an expense.
Expense priceOf(TripItem it, DateTime today, {List<String> among = const []}) => Expense(
  id: TripMoney.newId('e'),
  paise: it.price!,
  day: today,
  what: it.label.length > 80 ? it.label.substring(0, 80) : it.label,
  kind: switch (it.kind) {
    ItemKind.travel => ExpenseKind.travel,
    ItemKind.stay => ExpenseKind.stay,
    ItemKind.visit => ExpenseKind.sights,
  },
  among: among,
  item: it.id,
);

class ExpenseSheet extends StatefulWidget {
  const ExpenseSheet({super.key, required this.purse, required this.today, this.of, this.ticket});

  final Purse purse;
  final DateTime today;

  /// The one that is changed, or the ticket whose price it is.
  final Expense? of;
  final TripItem? ticket;

  @override
  State<ExpenseSheet> createState() => _ExpenseSheetState();
}

class _ExpenseSheetState extends State<ExpenseSheet> {
  late final Expense? _was = widget.of ?? (widget.ticket == null ? null : priceOf(widget.ticket!, widget.today));
  late final _amount = TextEditingController(text: _was == null ? '' : rupees(_was.paise).substring(1));
  late final _what = TextEditingController(text: _was?.what ?? '');
  late ExpenseKind _kind = _was?.kind ?? ExpenseKind.food;
  late bool _picked = _was != null;
  late String _by = _was?.by ?? me;
  late DateTime _day = _was?.day ?? widget.today;
  List<Person> get _people => widget.purse.people;
  late Set<String> _among = _was == null || _was.among.isEmpty ? {me, for (final p in _people) p.id} : {..._was.among};
  bool _missing = false;

  @override
  void dispose() {
    _amount.dispose();
    _what.dispose();
    super.dispose();
  }

  void _typed(String text) {
    if (_picked) return;
    if (ExpenseKind.of(text) case final k? when k != _kind) setState(() => _kind = k);
  }

  Future<void> _pickDay() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(widget.today.year - 1, widget.today.month, widget.today.day),
      lastDate: DateTime(widget.today.year, widget.today.month, widget.today.day),
    );
    if (d != null && mounted) setState(() => _day = d);
  }

  void _save() {
    final paise = paiseOf(_amount.text);
    if (paise == null) return setState(() => _missing = true);
    HapticFeedback.lightImpact();
    Navigator.pop<ExpenseDone>(context, (
      expense: Expense(
        id: widget.of?.id ?? TripMoney.newId('e'),
        paise: paise,
        day: _day,
        what: _what.text.trim(),
        kind: _kind,
        by: _by,
        // Written down one by one: somebody who joins later did not eat today's lunch.
        among: [
          for (final w in [me, for (final p in _people) p.id])
            if (_among.contains(w)) w,
        ],
        item: _was?.item,
      ),
      gone: false,
    ));
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.xs + 2),
    child: Text(
      text,
      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textSecondary),
    ),
  );

  String _name(String id) => id == me ? 'You' : _people.firstWhere((p) => p.id == id, orElse: () => Person(id, 'Someone')).name;

  @override
  Widget build(BuildContext context) {
    final everybody = [me, for (final p in _people) p.id], away = daysBetween(_day, widget.today);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(widget.of == null ? 'New expense' : 'Expense', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            ActionChip(
              avatar: Icon(Iconsax.calendar_1, size: 15, color: AppColors.primary),
              label: Text(away == 0 ? 'Today' : (away == 1 ? 'Yesterday' : dayText(_day))),
              onPressed: _pickDay,
            ),
          ],
        ),
        TextField(
          controller: _amount,
          autofocus: _was == null,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')), LengthLimitingTextInputFormatter(12)],
          textInputAction: TextInputAction.next,
          onChanged: (_) => _missing ? setState(() => _missing = false) : null,
          style: TextStyle(fontSize: 34, height: 1.3, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
          decoration: InputDecoration(
            prefixText: '₹ ',
            hintText: '0',
            errorText: _missing ? 'How much was it?' : null,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          ),
        ),
        TextField(
          controller: _what,
          maxLength: 80,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          onChanged: _typed,
          onSubmitted: (_) => _save(),
          decoration: const InputDecoration(labelText: 'What for', hintText: 'Lunch, auto, entry', counterText: ''),
        ),
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            for (final k in ExpenseKind.values)
              ChoiceChip(
                avatar: Icon(k.icon, size: 16, color: k == _kind ? AppColors.primary : AppColors.textSecondary),
                label: Text(k.label),
                selected: k == _kind,
                showCheckmark: false,
                onSelected: (_) => setState(() {
                  _kind = k;
                  _picked = true;
                }),
              ),
          ],
        ),
        if (_people.isNotEmpty) ...[
          _label('Who paid'),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              for (final w in everybody)
                ChoiceChip(label: Text(_name(w)), selected: w == _by, showCheckmark: false, onSelected: (_) => setState(() => _by = w)),
            ],
          ),
          _label('For whom'),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              for (final w in everybody)
                FilterChip(
                  label: Text(_name(w)),
                  selected: _among.contains(w),
                  onSelected: (on) => setState(() {
                    // Somebody has it.
                    if (on || _among.length > 1) _among = on ? {..._among, w} : ({..._among}..remove(w));
                  }),
                ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        Row(
          children: [
            if (widget.of != null) ...[
              IconButton.outlined(
                tooltip: 'Delete',
                onPressed: () => Navigator.pop<ExpenseDone>(context, (expense: null, gone: true)),
                icon: Icon(Iconsax.trash, size: 18, color: AppColors.errorText),
              ),
              const SizedBox(width: AppSpacing.sm),
            ],
            Expanded(
              child: FilledButton(onPressed: _save, child: Text(widget.of == null ? 'Add' : 'Save')),
            ),
          ],
        ),
      ],
    );
  }
}

/// The budget. Pops the amount, or 0 for none.
class BudgetCard extends StatefulWidget {
  const BudgetCard({super.key, this.now});

  final int? now;

  @override
  State<BudgetCard> createState() => _BudgetCardState();
}

class _BudgetCardState extends State<BudgetCard> {
  late final _amount = TextEditingController(text: widget.now == null ? '' : rupees(widget.now!).substring(1));
  bool _wrong = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _save() {
    final text = _amount.text.trim(), paise = text.isEmpty ? 0 : paiseOf(text);
    paise == null ? setState(() => _wrong = true) : Navigator.pop(context, paise);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('Your budget for this trip', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      TextField(
        controller: _amount,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,]')), LengthLimitingTextInputFormatter(11)],
        onSubmitted: (_) => _save(),
        style: TextStyle(fontSize: 34, height: 1.3, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
        decoration: InputDecoration(
          prefixText: '₹ ',
          hintText: '20,000',
          hintStyle: TextStyle(color: AppColors.textSecondary.withValues(alpha: 0.4)),
          errorText: _wrong ? 'An amount in rupees' : null,
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      FilledButton(onPressed: _save, child: const Text('Keep')),
      if (widget.now != null) TextButton(onPressed: () => Navigator.pop(context, 0), child: const Text('No budget')),
    ],
  );
}

/// Who shares the costs. Pops everybody but the traveller.
class PeopleCard extends StatefulWidget {
  const PeopleCard({super.key, required this.purse, this.known});

  final Purse purse;

  /// Instead of the people of their groups (drawings).
  final Future<List<String>> Function()? known;

  @override
  State<PeopleCard> createState() => _PeopleCardState();
}

class _PeopleCardState extends State<PeopleCard> {
  late final _people = [...widget.purse.people];
  final _name = TextEditingController();
  List<String> _known = const [];

  late final _used = {
    for (final e in widget.purse.spent) ...[e.by, ...e.among],
  };

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  static Future<List<String>> _ofGroups() async {
    final names = <String>{};
    for (final g in (await GroupRepository.instance.cached()).take(3)) {
      for (final m in await ApiService().getGroupMembers(g.groupId)) {
        if (m['is_me'] != true && '${m['name'] ?? ''}'.trim().isNotEmpty) names.add('${m['name']}'.trim());
      }
    }
    return names.toList();
  }

  Future<void> _find() async {
    try {
      final names = await (widget.known ?? _ofGroups)();
      if (mounted) setState(() => _known = names);
    } catch (e) {
      debugPrint('[money] no names from the groups: $e'); // they can be typed
    }
  }

  bool _has(String name) => _people.any((p) => p.name.toLowerCase() == name.toLowerCase());

  void _add(String name) {
    final n = name.trim();
    if (n.isEmpty || _has(n) || _people.length >= 39) return;
    HapticFeedback.selectionClick();
    setState(() => _people.add(Person(TripMoney.newId('p'), n.length > 40 ? n.substring(0, 40) : n)));
    _name.clear();
  }

  @override
  Widget build(BuildContext context) {
    final known = [
      for (final n in _known)
        if (!_has(n)) n,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Who shares the costs', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            const Chip(label: Text('You')),
            for (final p in _people)
              // Whoever is on an expense stays.
              _used.contains(p.id)
                  ? Chip(label: Text(p.name))
                  : Chip(
                      label: Text(p.name),
                      deleteIcon: const Icon(Icons.close_rounded, size: 16),
                      deleteButtonTooltipMessage: 'Remove ${p.name}',
                      onDeleted: () => setState(() => _people.remove(p)),
                    ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _name,
          maxLength: 40,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          onSubmitted: _add,
          onEditingComplete: () {}, // the keyboard stays for the next name
          decoration: InputDecoration(
            labelText: 'Add a name',
            counterText: '',
            suffixIcon: IconButton(tooltip: 'Add', onPressed: () => _add(_name.text), icon: const Icon(Icons.add_rounded)),
          ),
        ),
        if (known.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          Text(
            'From your groups',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.xs + 2),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              for (final n in known.take(12))
                ActionChip(
                  avatar: Icon(Icons.add_rounded, size: 16, color: AppColors.primary),
                  label: Text(n),
                  onPressed: () => _add(n),
                ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        FilledButton(
          onPressed: () {
            _add(_name.text);
            Navigator.pop(context, _people);
          },
          child: const Text('Done'),
        ),
      ],
    );
  }
}
