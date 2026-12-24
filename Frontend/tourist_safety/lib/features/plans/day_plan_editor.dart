// lib/features/plans/day_plan_editor.dart
//
// The day in the traveller's own hands: drag its places into another order, stay longer, take one out, put one in. New
// times stand at once, worked out on the phone, so it also works without internet; the server then looks at opening hours,
// roads and what the trip holds. Every change can be taken back. What is over today is only named; the day goes on from
// where they are.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/net/connectivity_service.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/place_picture.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../trips/trip_plan.dart' show dayText, daysBetween;
import 'day_map.dart';
import 'day_plan.dart';
import 'day_plan_card.dart';

/// [begins]: when they want to set out; the day may begin later, when the first place opens or their own booking begins.
typedef _Draft = ({PlannedDay day, int begins, List<DayStep> more});

/// How far the look at opening hours and roads is.
enum DayCheck { none, asking, done, offline, failed }

/// Pops with the changed card.
class DayPlanEditor extends StatefulWidget {
  const DayPlanEditor({super.key, required this.card, this.at = 0});

  final DayCard card;

  /// Which of its days.
  final int at;

  @override
  State<DayPlanEditor> createState() => _DayPlanEditorState();
}

class _DayPlanEditorState extends State<DayPlanEditor> {
  late _Draft _now;
  final _before = <_Draft>[];

  DayCheck _check = DayCheck.none;
  int _turn = 0;

  /// The best order is asked for, not the one they made.
  bool _best = false;
  bool _saving = false;

  /// Counts how often the whole day got a new order: the list changes as one then.
  int _anew = 0;
  Timer? _soon;
  StreamSubscription<void>? _online;

  List<DayStep> get _steps => _now.day.steps;

  /// It came with new times already, which can be kept as they are.
  bool get _new => widget.card['new'] == true;

  @override
  void initState() {
    super.initState();
    final day = daysOf(widget.card)[widget.at];
    _now = (day: day, begins: day.begins, more: day.more);
    _online = ConnectivityService.instance.restored.listen((_) {
      if (_check == DayCheck.offline || _check == DayCheck.failed) _ask();
    });
  }

  @override
  void dispose() {
    _soon?.cancel();
    unawaited(_online?.cancel());
    super.dispose();
  }

  /// [steps] are the day now, with new times at once.
  void _change(List<DayStep> steps, {int? begins, List<DayStep>? more}) {
    final from = begins ?? _now.begins;
    _before.add(_now);
    setState(() => _now = (day: inOrder(_now.day, steps, begins: from), begins: from, more: more ?? _now.more));
    _ask();
  }

  /// Opening hours and roads, a moment after the last change. [best]: at once, and in the order that fits best.
  void _ask({bool best = false}) {
    if (_now.day.date == null) return;
    _soon?.cancel();
    _turn++;
    _best = best;
    setState(() => _check = DayCheck.asking);
    _soon = Timer(best ? Duration.zero : const Duration(milliseconds: 600), () => unawaited(_arrange()));
  }

  Future<void> _arrange() async {
    final was = _now, turn = _turn, best = _best;
    PlannedDay? made;
    var check = DayCheck.failed;
    try {
      made = await arrangeDay(widget.card, was.day, begins: was.begins, inOrder: !best);
      if (made != null) check = DayCheck.done;
    } catch (e) {
      debugPrint('[plan] not checked: $e');
      if (ConnectivityService.instance.current.offline) check = DayCheck.offline;
    }
    if (!mounted || turn != _turn) return;
    final day = made;
    setState(() {
      _check = check;
      if (day == null) return;
      if (best) {
        _before.add(was);
        _anew++;
      }
      _now = (day: day, begins: was.begins, more: was.more);
    });
  }

  void _undo() {
    HapticFeedback.selectionClick();
    _soon?.cancel();
    _turn++; // an answer on its way belongs to what was taken back
    setState(() {
      _now = _before.removeLast();
      _check = DayCheck.none;
      _anew++;
    });
  }

  void _move(int from, int to) {
    if (from == to) return;
    final steps = [..._steps];
    steps.insert(to, steps.removeAt(from));
    _change(steps);
  }

  void _remove(DayStep s) {
    HapticFeedback.lightImpact();
    _change(
      [
        for (final x in _steps)
          if (x.key != s.key) x,
      ],
      more: [s, ..._now.more],
    );
  }

  void _put(DayStep s) {
    HapticFeedback.lightImpact();
    _change(
      putIn(_now.day, DayStep({'start': '09:00', 'end': '10:00', ...s.raw})),
      more: [
        for (final x in _now.more)
          if (x.key != s.key) x,
      ],
    );
  }

  /// [here]: they are there now, so it can only end from now on.
  Future<void> _stay(DayStep s, {bool here = false}) async {
    HapticFeedback.selectionClick();
    final now = DateTime.now(), spent = here ? math.max(5, ((now.hour * 60 + now.minute - s.start) / 5).ceil() * 5) : null;
    final minutes = await showQuickCard<int>(
      context,
      builder: (_) => _StayCard(step: s, spent: spent),
    );
    if (minutes == null || minutes == s.stay || !mounted) return;
    _change([for (final x in _steps) x.key == s.key ? x.lasting(minutes) : x]);
  }

  /// When they set out, or go on from where they are.
  int get _begins {
    final begun = progressOf(_now.day, DateTime.now()).begun, next = _steps.elementAtOrNull(begun);
    if (begun == 0) return next == null ? _now.begins : _now.day.begins;
    return next == null ? _steps.last.end : (next.start - next.travel) ~/ 5 * 5;
  }

  Future<void> _begin() async {
    HapticFeedback.selectionClick();
    final t = await showTimePicker(
      context: context,
      helpText: progressOf(_now.day, DateTime.now()).begun == 0 ? 'When do you set out?' : 'When do you go on?',
      initialTime: TimeOfDay(hour: _begins ~/ 60 % 24, minute: _begins % 60),
    );
    if (t == null || !mounted) return;
    _change(_steps, begins: t.hour * 60 + t.minute);
  }

  void _arrangeBest() {
    HapticFeedback.lightImpact();
    _ask(best: true);
  }

  /// Hours that are being checked are waited for, but not for long.
  Future<void> _save() async {
    HapticFeedback.lightImpact();
    if (_check == DayCheck.asking) {
      _soon?.cancel();
      setState(() => _saving = true);
      await _arrange().timeout(const Duration(seconds: 2), onTimeout: () {});
      if (!mounted) return;
    }
    final day = PlannedDay({
      ..._now.day.raw,
      'more': [
        for (final m in _now.more.take(8))
          if (!m.isMeal) m.raw,
      ],
    });
    // What they took out does not come back when Saarthi changes the plan.
    final asked = (widget.card['asked'] as Map?)?.cast<String, Object?>() ?? const {};
    final had = {for (final s in daysOf(widget.card)[widget.at].steps) s.key}, there = {for (final s in day.steps) s.name};
    final without = {
      for (final x in asked['without'] as List? ?? const [])
        if (!there.contains(x)) x,
      for (final m in _now.more)
        if (had.contains(m.key) && !m.isMeal) m.name,
    };
    Navigator.pop(
      context,
      withDay(
        {
          ...widget.card,
          'asked': {
            ...asked,
            'without': [...without],
          },
        },
        widget.at,
        day,
      ),
    );
  }

  Future<void> _leave() async {
    final yes = await AppDialog.confirm(
      context,
      title: 'Leave without saving?',
      message: 'The day stays as it was before.',
      confirmLabel: 'Leave',
      cancelLabel: 'Keep editing',
      icon: Iconsax.edit_2,
    );
    if (yes && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final day = _now.day, numbered = day.numbered;
    final done = progressOf(day, DateTime.now()), begun = done.begun;
    final places = _steps.skip(begun).where((s) => !s.isMeal && !s.leaves).length;
    return PopScope(
      canPop: _before.isEmpty,
      onPopInvokedWithResult: (left, _) {
        if (!left) unawaited(_leave());
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          title: Text(
            switch (day.date) {
              null => 'Your day',
              final d => switch (daysBetween(DateTime.now(), d)) {
                0 => 'Today',
                1 => 'Tomorrow',
                _ => dayText(d),
              },
            },
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            IconButton(tooltip: 'Undo', onPressed: _before.isEmpty ? null : _undo, icon: const Icon(Iconsax.undo)),
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: FilledButton(
                onPressed: _before.isEmpty && !_new ? null : (_saving ? () {} : _save),
                child: _saving
                    ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary))
                    : const Text('Save'),
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            DayMap(day: day, height: 172, done: done),
            DayStatus(_check),
            Expanded(
              child: SwapFade(
                child: ReorderableListView.builder(
                  key: ValueKey(_anew),
                  buildDefaultDragHandles: false,
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    0,
                    AppSpacing.lg,
                    AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
                  ),
                  header: Column(
                    children: [
                      if (done.over > 0) _Over([for (final s in _steps.take(done.over)) s.name]),
                      for (final (n, s) in numbered.take(begun).skip(done.over))
                        _EditRow(key: ValueKey(s.key), step: s, number: n, here: true, onStay: () => _stay(s, here: true)),
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.md),
                        child: Row(
                          children: [
                            Expanded(
                              child: _Choice(
                                icon: Iconsax.clock,
                                label: begun == 0 ? 'Set out' : 'Go on at',
                                value: clockOf(_begins),
                                onTap: _begin,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: _Choice(
                                icon: Iconsax.magicpen,
                                label: 'Arrange it for me',
                                value: 'Best order',
                                onTap: day.date == null || _check == DayCheck.asking || places < 2 ? null : _arrangeBest,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  footer: _now.more.isEmpty ? null : _Others(places: _now.more, onPut: _put),
                  onReorderStart: (_) => HapticFeedback.selectionClick(),
                  onReorderEnd: (_) => HapticFeedback.selectionClick(),
                  onReorderItem: (from, to) => _move(begun + from, begun + to),
                  proxyDecorator: (child, _, animation) => AnimatedBuilder(
                    animation: animation,
                    child: child,
                    builder: (_, child) => Transform.scale(
                      scale: 1 + 0.02 * Curves.easeOut.transform(animation.value),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: AppRadii.lgAll,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.22 * animation.value),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Material(type: MaterialType.transparency, child: child),
                      ),
                    ),
                  ),
                  itemCount: numbered.length - begun,
                  itemBuilder: (_, i) {
                    final (n, s) = numbered[begun + i];
                    return _EditRow(
                      key: ValueKey(s.key),
                      index: i,
                      step: s,
                      number: n,
                      onStay: () => _stay(s),
                      onRemove: s.isMeal || places > 1 || begun > 0 ? () => _remove(s) : null,
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What is known about the times; always as high, so that nothing jumps.
class DayStatus extends StatelessWidget {
  const DayStatus(this.check, {super.key});

  final DayCheck check;

  @override
  Widget build(BuildContext context) {
    final (icon, text, color) = switch (check) {
      DayCheck.none => (Iconsax.arrow_3, 'Drag a place to change the order', AppColors.textSecondary),
      DayCheck.asking => (null, 'Checking opening hours and roads', AppColors.textSecondary),
      DayCheck.done => (Iconsax.tick_circle, 'Opening hours and roads checked', AppColors.successText),
      DayCheck.offline => (Iconsax.wifi_square, 'No internet: opening hours are not checked', AppColors.warningText),
      DayCheck.failed => (Iconsax.info_circle, 'Opening hours could not be checked', AppColors.warningText),
    };
    return SizedBox(
      height: 40,
      child: Semantics(
        liveRegion: true,
        child: SwapFade(
          alignment: Alignment.center,
          child: Row(
            key: ValueKey(check),
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon == null)
                SizedBox.square(dimension: 13, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary))
              else
                Icon(icon, size: 15, color: color),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What is behind them today, in one line.
class _Over extends StatelessWidget {
  const _Over(this.names);

  final List<String> names;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Over: ${names.join(', ')}',
    excludeSemantics: true,
    child: Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        children: [
          Icon(Iconsax.tick_circle, size: 16, color: AppColors.successText),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              names.join(', '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Choice extends StatelessWidget {
  const _Choice({required this.icon, required this.label, required this.value, required this.onTap});

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => PressScale(
    child: Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: AnimatedOpacity(
          opacity: onTap == null ? 0.5 : 1,
          duration: AppMotion.short,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                Icon(icon, size: 20, color: AppColors.primary),
                const SizedBox(width: AppSpacing.sm + 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                      ),
                      Text(
                        value,
                        maxLines: 1,
                        style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _EditRow extends StatelessWidget {
  const _EditRow({
    super.key,
    this.index,
    required this.step,
    required this.number,
    this.here = false,
    required this.onStay,
    this.onRemove,
  });

  /// Its place among those that can be moved.
  final int? index;
  final DayStep step;
  final int? number;

  /// They are there now: only its end can change.
  final bool here;
  final VoidCallback onStay;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final s = step;
    final time = s.leaves ? 'Be there by ${clockOf(s.start)}' : spanOf(s.start, s.end);
    final row = Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: !s.fixed,
                hint: s.fixed ? null : 'Change how long',
                child: InkWell(
                  onTap: s.fixed ? null : onStay,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.xs, AppSpacing.md),
                    child: Row(
                      children: [
                        StepTile(step: s, number: number),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      s.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        height: 1.25,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  if (here)
                                    const Padding(
                                      padding: EdgeInsets.only(left: AppSpacing.sm),
                                      child: StepSign('Now', strong: true),
                                    ),
                                ],
                              ),
                              const SizedBox(height: AppSpacing.xxs),
                              Wrap(
                                spacing: AppSpacing.sm,
                                runSpacing: AppSpacing.xxs,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  SwapFade(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      time,
                                      key: ValueKey(time),
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        height: 1.4,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textSecondary,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ),
                                  if (!s.fixed) _Stay(s.stay),
                                ],
                              ),
                              if (s.warn case final w?)
                                Text(
                                  w,
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.warningText),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (s.fixed)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                child: Tooltip(
                  message: 'In your trip already: it keeps its time',
                  triggerMode: TooltipTriggerMode.tap,
                  child: Icon(Iconsax.lock, size: 18, color: AppColors.textHint),
                ),
              )
            else if (index case final index?) ...[
              IconButton(
                tooltip: 'Take out',
                onPressed: onRemove,
                icon: Icon(Iconsax.minus_cirlce, size: 20, color: onRemove == null ? AppColors.textHint : AppColors.errorText),
              ),
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, AppSpacing.md, AppSpacing.md, AppSpacing.md),
                  child: Icon(Icons.drag_handle_rounded, color: AppColors.textHint),
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return switch (index) {
      final i? when !s.fixed => ReorderableDelayedDragStartListener(index: i, child: row),
      _ => row,
    };
  }
}

/// How long they stay, as something to change.
class _Stay extends StatelessWidget {
  const _Stay(this.minutes);

  final int minutes;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(AppSpacing.sm, 2, 6, 2),
    decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.1), borderRadius: AppRadii.pillAll),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          lengthOf(minutes),
          style: TextStyle(fontSize: 12, height: 1.4, fontWeight: FontWeight.w700, color: AppColors.primary),
        ),
        const SizedBox(width: AppSpacing.xxs),
        Icon(Iconsax.arrow_down_1, size: 11, color: AppColors.primary),
      ],
    ),
  );
}

/// Places that would fit as well, and what was taken out.
class _Others extends StatelessWidget {
  const _Others({required this.places, required this.onPut});

  final List<DayStep> places;
  final ValueChanged<DayStep> onPut;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.md),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Put in as well',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        ),
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          height: _Other.band + MediaQuery.textScalerOf(context).scale(56),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: places.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
            itemBuilder: (_, i) => _Other(places[i], key: ValueKey(places[i].key), onPut: () => onPut(places[i])),
          ),
        ),
      ],
    ),
  );
}

/// One of them: a tap puts it into the day.
class _Other extends StatelessWidget {
  const _Other(this.place, {super.key, required this.onPut});

  /// The height of its picture.
  static const band = 84.0;

  final DayStep place;
  final VoidCallback onPut;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Put in ${place.name}',
    excludeSemantics: true,
    child: SizedBox(
      width: 136,
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPut,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: band,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PlacePicture(place.photos, free: place.picture, google: false, meanwhile: StepSignBand(place)),
                    Positioned(
                      top: AppSpacing.xs + 2,
                      right: AppSpacing.xs + 2,
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
                        child: Icon(Icons.add_rounded, size: 18, color: AppColors.onPrimary),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm + 2),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      place.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, height: 1.25, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _StayCard extends StatelessWidget {
  const _StayCard({required this.step, this.spent});

  final DayStep step;

  /// Minutes they have been there already, when they are there now.
  final int? spent;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'How long at ${step.name}?',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
      ),
      const SizedBox(height: AppSpacing.md),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        children: [
          if (spent case final m? when m < step.stay)
            ActionChip(
              avatar: Icon(Iconsax.logout_1, size: 16, color: AppColors.primary),
              label: const Text('Leave now'),
              onPressed: () => Navigator.pop(context, m),
            ),
          for (final m in {
            30,
            45,
            60,
            90,
            120,
            if (!step.isMeal) ...[150, 180, 240],
            step.stay,
          }.where((m) => m > (spent ?? 0) || m == step.stay).toList()..sort())
            ChoiceChip(
              showCheckmark: false,
              label: Text(lengthOf(m)),
              selected: m == step.stay,
              onSelected: (_) => Navigator.pop(context, m),
            ),
        ],
      ),
      const SizedBox(height: AppSpacing.sm),
    ],
  );
}
