import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../feedback/helpful_bar.dart';
import '../feedback/thumbs.dart';
import '../guide/city_pack.dart' show distanceKm;
import 'money.dart' show rupees;
import 'trip_api.dart';
import 'trip_plan.dart';
import 'trip_questions.dart';
import 'trip_sections.dart' show dayMeant;
import 'trip_towns.dart';
import 'trip_widgets.dart';
import 'trips_list.dart' show PastTripPage;

/// [chosen] changes of [proposed] laid over [base], matched by item id. Works on a base that moved on
/// since the proposal (another device saved): an update of an item that is gone is skipped.
TripPlan applyChanges(TripPlan base, TripPlan proposed, Iterable<TripChange> chosen) {
  final byId = {for (final i in proposed.items) i.id: i};
  final items = [...base.items];
  for (final c in chosen) {
    final at = items.indexWhere((i) => i.id == c.id);
    switch (c.op) {
      case 'add':
        final it = byId[c.id];
        if (it == null) continue;
        if (at >= 0) {
          items[at] = it;
        } else {
          items.add(it);
        }
      case 'update':
        final it = byId[c.id];
        if (it != null && at >= 0) items[at] = it;
      case 'remove':
        if (at >= 0) items.removeAt(at);
    }
  }
  return base.withItems(items);
}

/// How a preview ended: kept (the saved trip), or the traveller answered the questions and wants the
/// inputs read again with the answers.
sealed class PreviewOutcome {
  const PreviewOutcome();
}

final class PreviewKept extends PreviewOutcome {
  const PreviewKept(this.view);

  final TripView view;
}

final class PreviewAnswered extends PreviewOutcome {
  const PreviewAnswered(this.answers);

  /// The answers (by question id) and the photos, files and voice notes sent with them.
  final TripAnswers answers;
}

List<(IconData, String)> _factsOf(TripItem? it) => it == null
    ? const []
    : [
        if (it.kind == ItemKind.travel && hasClock(it.end)) (Iconsax.import_1, 'arrives ${whenText(it.end)}'),
        if (it.kind == ItemKind.stay && it.end != null) (Iconsax.moon, 'until ${whenText(it.end)}'),
        if (it.seat != null) (Icons.airline_seat_recline_normal, it.seat!),
        if (it.ref != null) (Iconsax.ticket, it.mode == TravelMode.train || it.mode == TravelMode.flight ? 'PNR ${it.ref}' : it.ref!),
        if (it.status == 'waitlist' || it.status == 'rac') (Iconsax.clock, it.status == 'rac' ? 'RAC' : 'Waiting list'),
        if (it.price != null) (Iconsax.wallet_2, rupees(it.price!)),
        if (it.kind != ItemKind.visit && it.notes != null && it.notes!.length <= 70) (Iconsax.note_1, it.notes!),
      ];

/// New places without a day that lie together, as on the poster of a tour or in a video, and the days on which they are around there.
({List<TripItem> places, List<DateTime> days})? oneDayOut(TripPreview p, DateTime now) {
  final added = {for (final c in p.changes) if (c.op == 'add') c.id};
  final loose = [for (final i in p.plan.items) if (added.contains(i.id) && i.isSight && i.start == null && (i.place?.placed ?? false)) i];
  var places = const <TripItem>[];
  for (final a in loose) {
    final by = [for (final b in loose) if (distanceKm(a.place!.lat!, a.place!.lng!, b.place!.lat!, b.place!.lng!) <= 35) b];
    if (by.length > places.length) places = by;
  }
  if (places.length < 3) return null;
  final set = {for (final i in places) i.id}, others = p.plan.withItems([for (final i in p.plan.items) if (!set.contains(i.id)) i]);
  final known = [for (final i in others.items) ...[?tripDay(i.start), ?tripDay(i.end)]]..sort();
  if (known.isEmpty) return null;
  final today = DateTime(now.year, now.month, now.day), first = known.first.isBefore(today) ? today : known.first;
  final days = [
    for (var n = 0; n <= daysBetween(first, known.last) && n < 60; n++)
      if (DateTime(first.year, first.month, first.day + n) case final d
          when townsOn(others, d).any((t) => t.placed) && places.where((i) => awayFrom(others, i.place!, d) == null).length * 2 > places.length)
        d,
  ];
  return days.isEmpty ? null : (places: places, days: days.take(6).toList());
}

/// Shows what a proposal (an import, Saarthi in chat) would change, one row per item, each one can be
/// left out; and the suggestions the new plan would get. Nothing changes until "Keep".
class TripPreviewScreen extends StatefulWidget {
  const TripPreviewScreen({
    super.key,
    required this.preview,
    this.title = 'Check the changes',
    this.from,
    this.canAsk = false,
    this.flow,
  });

  final TripPreview preview;
  final String title;

  /// Who proposed it ("From your tickets", "Saarthi suggests"), shown above the rows.
  final String? from;

  /// The questions can be answered and the inputs read again (an import).
  final bool canAsk;

  /// How Saarthi read it, when it did: then it asks whether it read it right.
  final String? flow;

  @override
  State<TripPreviewScreen> createState() => _TripPreviewScreenState();
}

class _TripPreviewScreenState extends State<TripPreviewScreen> {
  late final List<TripChange> _rows = widget.preview.real;
  late final Set<String> _on = {for (final c in _rows) _key(c)};
  TripAnswers _answers = const TripAnswers();
  bool _saving = false;
  bool _allTips = false;
  late final _tour = oneDayOut(widget.preview, DateTime.now());

  /// The day they chose for [_tour]; null: any day.
  DateTime? _tourDay;

  /// The proposal with the day they chose; the places keep the order they were told in.
  TripPlan get _proposed {
    final day = _tourDay, ids = {for (final i in _tour?.places ?? const <TripItem>[]) i.id}, plan = widget.preview.plan;
    return day == null ? plan : plan.withItems([for (final i in plan.items) ids.contains(i.id) ? i.copyWith(start: wireDay(day)) : i]);
  }

  String _key(TripChange c) => '${c.op}:${c.id}';

  int get _same => widget.preview.changes.length - _rows.length;

  Future<void> _keep() async {
    final chosen = [for (final c in _rows) if (_on.contains(_key(c))) c];
    if (chosen.isEmpty) {
      Navigator.pop(context);
      return;
    }
    setState(() => _saving = true);
    final api = TripApi.instance;
    try {
      // Always laid over the latest trip: another device or Saarthi may have changed it meanwhile.
      final current = await api.get();
      final moved = current.plan.rev != widget.preview.baseRev;
      final plan = applyChanges(current.plan, _proposed, chosen);
      final saved = await api.save(plan, rev: current.plan.rev);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context), pages = Navigator.of(context, rootNavigator: true);
      Navigator.pop(context, PreviewKept(saved));
      final n = chosen.length, over = _overOf(saved, chosen);
      messenger?.showSnackBar(
        SnackBar(
          persist: false,
          duration: over == null ? const Duration(seconds: 4) : const Duration(seconds: 8),
          content: Text(
            [
              // What is long over is not on the page they come back to.
              over != null ? 'Kept under your earlier trips' : (n == 1 ? '1 change kept' : '$n changes kept'),
              if (moved) 'added to the latest version of your trip',
              if (saved.missing.isNotEmpty) 'not on the map yet: ${saved.missing.join(', ')}',
            ].join(' · '),
          ),
          action: over == null ? null : SnackBarAction(label: 'Open', onPressed: () => pages.push(MaterialPageRoute<bool>(builder: (_) => PastTripPage(trip: over)))),
        ),
      );
    } on TripConflict {
      if (mounted) _snack('Your trip changed at the same moment. Tap Keep again.');
    } catch (_) {
      if (mounted) _snack('Could not save. Check the internet and try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// The earlier trip all of it went to, if it did.
  TripBrief? _overOf(TripView saved, List<TripChange> chosen) {
    final ids = {for (final c in chosen) if (c.op != 'remove') c.id}, today = dayMeant(DateTime.now());
    final t = saved.trips.where((t) => t.items.containsAll(ids)).firstOrNull;
    return ids.isNotEmpty && (t?.to?.isBefore(today) ?? false) ? t : null;
  }

  void _snack(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  @override
  Widget build(BuildContext context) {
    final p = widget.preview;
    final adds = _rows.where((c) => c.op == 'add').length;
    final updates = _rows.where((c) => c.op == 'update').length;
    final removes = _rows.where((c) => c.op == 'remove').length;
    final warns = p.suggestions.where((s) => s.warn).length;
    final tips = [...p.suggestions]..sort((a, b) => (b.warn ? 1 : 0) - (a.warn ? 1 : 0));
    final shownTips = _allTips ? tips : tips.take(3).toList();
    final chosen = _rows.where((c) => _on.contains(_key(c))).length;
    final answered = p.questions.isNotEmpty && _answers.answers.length == p.questions.length;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(widget.title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 120),
        children: [
          if (widget.from != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: PointLine(icon: Iconsax.magic_star, text: widget.from!),
            ),
          if (p.heard.isNotEmpty) _Heard(p.heard.join(' ')),
          GlanceGrid([
            if (adds > 0) Glance(Iconsax.add_circle, 'New', '$adds', color: const Color(0xFF0E9F6E)),
            if (updates > 0) Glance(Iconsax.edit_2, 'Changed', '$updates', color: AppColors.primary),
            if (removes > 0) Glance(Iconsax.minus_cirlce, 'Removed', '$removes', color: AppColors.errorText),
            if (_same > 0) Glance(Iconsax.tick_circle, 'Already in', '$_same'),
            if (warns > 0) Glance(Iconsax.warning_2, 'Needs a look', '$warns', color: AppColors.warningText),
            if (p.questions.isNotEmpty) Glance(Iconsax.message_question, 'To ask you', '${p.questions.length}'),
          ]),
          if (p.missing.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            PointLine(
              icon: Iconsax.location_slash,
              text: 'Not found on the map: ${p.missing.join(', ')}. You can place them after keeping.',
              color: AppColors.warningText,
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          if (_rows.isEmpty)
            const _Nothing()
          else ...[
            Row(
              children: [
                Expanded(child: _SectionTitle(_rows.length == 1 ? 'The change' : '${_rows.length} changes')),
                if (_rows.length > 1)
                  TextButton(
                    onPressed: () => setState(() {
                      if (_on.length == _rows.length) {
                        _on.clear();
                      } else {
                        _on.addAll(_rows.map(_key));
                      }
                    }),
                    child: Text(_on.length == _rows.length ? 'Leave all out' : 'Keep all'),
                  ),
              ],
            ),
            if (_tour case final t?)
              _OneDayOut(places: t.places, days: t.days, day: _tourDay, onDay: _saving ? null : (d) => setState(() => _tourDay = d)),
            for (final c in _rows)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: ChangeRow(
                  change: c,
                  day: _tour != null && _tour.places.any((i) => i.id == c.id) ? _tourDay : null,
                  facts: c.op == 'add' ? _factsOf(p.plan.items.where((it) => it.id == c.id).firstOrNull) : const [],
                  on: _on.contains(_key(c)),
                  onToggle: (v) => setState(() => v ? _on.add(_key(c)) : _on.remove(_key(c))),
                ),
              ),
          ],
          // What was read stands first, to be compared with the ticket; what it leaves open comes after it.
          if (p.questions.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            TripQuestions(questions: p.questions, onChanged: (a) => setState(() => _answers = a)),
            if (widget.canAsk)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: OutlinedButton.icon(
                  onPressed: _answers.isEmpty ? null : () => Navigator.pop(context, PreviewAnswered(_answers)),
                  icon: const Icon(Iconsax.refresh, size: 16),
                  label: Text(answered ? 'Update the plan with my answers' : 'Update the plan with these answers'),
                ),
              ),
          ],
          if (tips.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            const _SectionTitle('With these changes'),
            for (final s in shownTips) SuggestionRow(s: s),
            if (tips.length > 3 && !_allTips)
              Align(
                alignment: Alignment.centerLeft,
                child: DetailsLink(label: 'View all ${tips.length}', onTap: () => setState(() => _allTips = true)),
              ),
          ],
          if (widget.flow case final flow?) ...[
            const SizedBox(height: AppSpacing.md),
            HelpfulBar(place: SmartPlace.trip, subject: flow, flowId: flow, label: 'Did Saarthi read this right?'),
          ],
        ],
      ),
      bottomNavigationBar: _rows.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
                child: Row(
                  children: [
                    TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Not now')),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _saving || chosen == 0 ? null : _keep,
                        icon: _saving
                            ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Iconsax.tick_circle, size: 18),
                        label: Text(chosen == 0 ? 'Nothing chosen' : (chosen == 1 ? 'Keep 1 change' : 'Keep $chosen changes')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
  );
}

/// What Saarthi understood of a voice note, in short, all of it on a tap.
class _Heard extends StatelessWidget {
  const _Heard(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.md),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const IconDisc(Iconsax.microphone_2, size: 36),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Saarthi heard',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
              ),
              InlineExpand(
                text: text,
                collapsedLines: 2,
                style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// The places of a tour, put on one day with a tap instead of nine times.
class _OneDayOut extends StatelessWidget {
  const _OneDayOut({required this.places, required this.days, required this.day, required this.onDay});

  final List<TripItem> places;
  final List<DateTime> days;
  final DateTime? day;
  final ValueChanged<DateTime?>? onDay;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: AppSpacing.md),
    padding: const EdgeInsets.all(AppSpacing.md),
    decoration: BoxDecoration(
      color: AppColors.primary.withValues(alpha: 0.07),
      borderRadius: AppRadii.lgAll,
      border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const IconDisc(Iconsax.calendar_tick, size: 38),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'All ${places.length} places on one day?',
                    style: TextStyle(fontSize: 15, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  Text('In the order they were given', style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary)),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          children: [
            for (final d in [...days, null])
              ChoiceChip(
                showCheckmark: false,
                label: Text(d == null ? 'Any day' : dayText(d)),
                selected: d == day,
                onSelected: onDay == null ? null : (_) => onDay!(d),
              ),
          ],
        ),
      ],
    ),
  );
}

class _Nothing extends StatelessWidget {
  const _Nothing();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
    child: Column(
      children: [
        IconDisc(Iconsax.tick_circle, size: 56, color: Color(0xFF0E9F6E)),
        SizedBox(height: AppSpacing.md),
        Text('Your trip already has all of this', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      ],
    ),
  );
}

/// One proposed change: what it is (icon, title, day), whether it is new, changed or removed, and for a
/// change the fields that move (before struck through, after in bold). [onToggle] leaves it out.
class ChangeRow extends StatelessWidget {
  const ChangeRow({super.key, required this.change, this.day, this.facts = const [], this.on = true, this.onToggle, this.dense = false});

  final TripChange change;

  /// The day they gave it here.
  final DateTime? day;

  /// What stands on the ticket of a new item, to compare.
  final List<(IconData, String)> facts;
  final bool on;
  final ValueChanged<bool>? onToggle;
  final bool dense;

  static Color colorOf(String op) => switch (op) {
    'add' => const Color(0xFF0E9F6E),
    'remove' => AppColors.errorText,
    _ => AppColors.primary,
  };

  static String tagOf(String op) => switch (op) {
    'add' => 'New',
    'remove' => 'Remove',
    _ => 'Change',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = change, day = this.day, when = day == null ? c.when : dayText(day);
    final color = colorOf(c.op);
    final body = Padding(
      padding: EdgeInsets.all(dense ? AppSpacing.sm : AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconDisc(cardIcon(c.icon), size: dense ? 32 : 38, color: c.op == 'remove' ? color : kindColor(c.kind)),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    TripChip(tagOf(c.op), color: color),
                    if (when != null) ...[
                      const SizedBox(width: AppSpacing.xs),
                      Flexible(
                        child: Text(
                          when,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  c.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    decoration: c.op == 'remove' ? TextDecoration.lineThrough : null,
                  ),
                ),
                if (facts.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      spacing: AppSpacing.md,
                      runSpacing: 4,
                      children: [
                        for (final (icon, text) in facts)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(icon, size: 13, color: AppColors.textSecondary),
                              const SizedBox(width: 4),
                              Flexible(child: Text(text, style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary))),
                            ],
                          ),
                      ],
                    ),
                  ),
                if (c.fields.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  for (final f in c.fields.take(dense ? 3 : 8)) _FieldLine(f),
                  if (dense && c.fields.length > 3)
                    Text('and ${c.fields.length - 3} more', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                ],
              ],
            ),
          ),
          if (onToggle != null) Checkbox(value: on, onChanged: (v) => onToggle!(v ?? false)),
        ],
      ),
    );
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 150),
      opacity: on ? 1 : 0.5,
      child: Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: on ? color.withValues(alpha: 0.35) : scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: onToggle == null ? body : InkWell(onTap: () => onToggle!(!on), child: body),
      ),
    );
  }
}

class _FieldLine extends StatelessWidget {
  const _FieldLine(this.f);

  final ({String field, String? before, String? after}) f;

  @override
  Widget build(BuildContext context) {
    final muted = AppColors.textSecondary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Text.rich(
        TextSpan(
          style: const TextStyle(fontSize: 12.5, height: 1.35),
          children: [
            TextSpan(text: '${fieldLabel(f.field)}  ', style: TextStyle(color: muted)),
            if (f.before != null && f.before!.isNotEmpty) ...[
              TextSpan(text: f.before, style: TextStyle(color: muted, decoration: TextDecoration.lineThrough)),
              TextSpan(text: '  ', style: TextStyle(color: muted)),
              WidgetSpan(alignment: PlaceholderAlignment.middle, child: Icon(Iconsax.arrow_right_1, size: 12, color: muted)),
              const TextSpan(text: '  '),
            ],
            TextSpan(text: (f.after == null || f.after!.isEmpty) ? 'cleared' : f.after, style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
