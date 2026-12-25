// lib/features/me/taste_page.dart
//
// "What Saarthi thinks you like": what stands out, each with its reason, a slider and a cross; all forty of them below; pausing and
// deleting. A change shows at once and is taken back when it did not reach the server.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/app_page.dart';
import '../../widgets/loading_skeleton.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../ai/assistant/chat_v2_api.dart' show ChatV2Exception;
import '../flex/maker_taste.dart';
import '../settings/settings_page.dart';
import 'tastes.dart';

const _groups = [
  ('see', 'See', Iconsax.gallery),
  ('eat', 'Eat', Iconsax.reserve),
  ('way', 'Travel', Iconsax.routing_2),
  ('saarthi', 'Saarthi', Iconsax.message),
];

class TastePage extends StatefulWidget {
  const TastePage({super.key});

  @override
  State<TastePage> createState() => _TastePageState();
}

class _TastePageState extends State<TastePage> {
  final _store = TasteStore.instance;
  String _group = _groups.first.$1;
  bool _failed = false, _saying = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      await _store.load();
      if (mounted) setState(() => _failed = false);
    } catch (e) {
      debugPrint('[tastes] page: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Shows [then] at once and takes it back when the server did not agree.
  Future<bool> _change(Tastes? then, Future<void> Function() ask) async {
    final was = _store.now.value;
    if (then != null) _store.now.value = then;
    try {
      await ask();
      return true;
    } catch (e) {
      debugPrint('[tastes] change: $e');
      _store.now.value = was;
      if (mounted) {
        final said = e is ChatV2Exception && e.status == 422 ? e.message : 'That did not reach Saarthi. Nothing was changed.';
        AppFeedback.show(context, said, kind: FeedbackKind.warning);
      }
      return false;
    }
  }

  Tastes? _with(Taste t) {
    final now = _store.now.value;
    return now?.copy(all: [for (final x in now.all) x.id == t.id ? t : x]);
  }

  Future<void> _set(Taste t, double v) => _change(_with(t.at(v)), () => _store.set(t.id, v));

  Future<void> _drop(Taste t) async {
    unawaited(HapticFeedback.selectionClick());
    if (await _change(_with(t.at(0)), () => _store.forget(t.id)) && mounted) {
      AppFeedback.show(
        context,
        'Saarthi no longer goes by this.',
        action: SnackBarAction(label: 'Undo', onPressed: () => unawaited(_set(t, t.value))),
      );
    }
  }

  Future<void> _say(Tastes now) async {
    final text = await showTextCard(
      context,
      title: 'What do you like?',
      hint: 'I love forts and street food, no long walks',
      initial: now.sentence,
      action: 'Save',
    );
    if (text == null || text.trim().length < 2 || text.trim() == now.sentence || !mounted) return;
    setState(() => _saying = true);
    await _change(null, () => _store.say(text.trim()));
    if (mounted) setState(() => _saying = false);
  }

  Future<void> _open(Taste t) async {
    final got = await showQuickCard<(double?, bool)>(context, builder: (_) => _TasteCard(taste: t));
    if (got == null || !mounted) return;
    final (value, back) = got;
    if (back) {
      await _change(null, () => _store.set(t.id, null));
    } else if (value != null && (value - t.value).abs() > 0.01) {
      await _set(t, value);
    }
  }

  Future<void> _forgetAll() async {
    final yes = await confirmAction(
      context,
      title: 'Delete what Saarthi learned?',
      message: 'Everything on this page goes, on this phone and on the server. Your trip and your saved places stay.',
      confirmLabel: 'Delete all',
      destructive: true,
      icon: Iconsax.trash,
    );
    if (!yes || !mounted) return;
    if (await _change(null, () => Future.wait([_store.forget(), MakerTaste.instance.forget()])) && mounted)
      AppFeedback.show(context, 'Deleted. Saarthi starts from the beginning.', kind: FeedbackKind.success);
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'What you like',
    fallbackRoute: Routes.settings,
    onRefresh: _load,
    bodyBuilder: (context, inset) => EntranceScope(
      child: ValueListenableBuilder(
        valueListenable: _store.now,
        builder: (context, now, _) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: inset + const EdgeInsets.only(top: AppSpacing.sm),
          children: now == null || now.all.isEmpty ? [_failed ? _offline() : _loading()] : _content(context, now),
        ),
      ),
    ),
  );

  Widget _offline() => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
    child: Column(
      children: [
        const IconDisc(Iconsax.cloud_cross, size: 56, iconSize: 28),
        const SizedBox(height: AppSpacing.md),
        Text(
          'This page needs the internet',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        ),
        const SizedBox(height: AppSpacing.md),
        OutlinedButton(onPressed: _load, child: const Text('Try again')),
      ],
    ),
  );

  Widget _loading() => LoadingSkeleton(
    child: Column(
      children: [
        const _Said(now: Tastes(sentence: 'You like history and viewpoints. You prefer slow days.', own: 12), busy: false),
        SettingsGroup(
          title: 'What stands out',
          children: [
            for (var i = 0; i < 4; i++)
              const ListTile(leading: SettingsIcon(Iconsax.heart), title: Text('Forts and history'), subtitle: Text('Raigad Fort')),
          ],
        ),
      ],
    ),
  );

  List<Widget> _content(BuildContext context, Tastes now) {
    final clear = now.all.where((t) => t.clear).toList()..sort((a, b) => b.value.abs().compareTo(a.value.abs()));
    return [
      Entrance(
        child: _Said(now: now, busy: _saying, onEdit: () => _say(now)),
      ),
      AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
        curve: AppMotion.standard,
        alignment: Alignment.topCenter,
        child: clear.isEmpty
            ? const SizedBox(width: double.infinity)
            : Entrance(
                order: 1,
                child: SettingsGroup(
                  title: 'What stands out',
                  children: [for (final t in clear.take(8)) _Row(key: ValueKey(t.id), taste: t, onTap: () => _open(t), onDrop: () => _drop(t))],
                ),
              ),
      ),
      Entrance(
        order: 2,
        child: _All(now: now, group: _group, onGroup: (g) => setState(() => _group = g), onTap: _open),
      ),
      Entrance(
        order: 3,
        child: SettingsGroup(
          children: [
            SwitchListTile(
              secondary: const SettingsIcon(Iconsax.lamp_charge),
              title: const Text('Keep learning'),
              subtitle: Text(
                !now.may
                    ? 'Off for travellers under 18'
                    : now.paused
                    ? 'Paused: nothing new is learned'
                    : 'From what you add, visit, save and rate',
              ),
              value: now.may && !now.paused,
              onChanged: !now.may
                  ? null
                  : (on) {
                      unawaited(HapticFeedback.selectionClick());
                      unawaited(_change(now.copy(paused: !on), () => _store.pause(!on)));
                    },
            ),
          ],
        ),
      ),
      const PointLine(icon: Iconsax.lock_1, text: 'Encrypted, and only for you'),
      const PointLine(icon: Iconsax.refresh, text: 'What you do now counts more than last season'),
      const PointLine(icon: Iconsax.magic_star, text: 'Now and then Saarthi shows something new on purpose'),
      const SizedBox(height: AppSpacing.md),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.errorText,
          side: BorderSide(color: AppColors.errorText.withValues(alpha: 0.5)),
        ),
        onPressed: _forgetAll,
        icon: const Icon(Iconsax.trash, size: 18),
        label: const Text('Delete all'),
      ),
    ];
  }
}

/// The sentence at the top, which can be written anew, and what holds whatever they tap.
class _Said extends StatelessWidget {
  const _Said({required this.now, required this.busy, this.onEdit});

  final Tastes now;
  final bool busy;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme, blank = now.sentence.isEmpty;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.xl),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: Color.alphaBlend(scheme.primary.withValues(alpha: 0.07), scheme.surfaceContainer),
        borderRadius: AppRadii.xlAll,
        border: Border.all(color: scheme.primary.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconDisc(Iconsax.heart, size: 40),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  blank
                      ? 'Getting to know you'
                      : now.own == 0
                      ? 'In your words'
                      : 'From ${now.own} ${now.own == 1 ? 'thing' : 'things'} you did',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          SwapFade(
            alignment: Alignment.topLeft,
            child: Text(
              key: ValueKey(now.sentence),
              blank ? 'Saarthi learns your taste as you travel.' : now.sentence,
              style: TextStyle(fontSize: 20, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
            ),
          ),
          if (blank) ...[
            const SizedBox(height: AppSpacing.md),
            const PointLine(icon: Iconsax.location_add, text: 'Add places to a trip or save them'),
            const PointLine(icon: Iconsax.tick_circle, text: 'Tick what you visited'),
            const PointLine(icon: Iconsax.dislike, text: 'Say "Not my kind" when it does not fit'),
          ],
          if (now.rules.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              child: Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final r in now.rules)
                    Semantics(
                      label: '${r.text}, always',
                      excludeSemantics: true,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(color: scheme.surface, borderRadius: AppRadii.pillAll),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(cardIcon(r.icon), size: 15, color: AppColors.successText),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                r.text,
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
          TextButton.icon(
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm)),
            onPressed: busy ? null : onEdit,
            icon: busy
                ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Iconsax.edit_2, size: 17),
            label: Text(
              busy
                  ? 'Reading what you wrote'
                  : blank
                  ? 'Say it in a sentence'
                  : 'Say it differently',
            ),
          ),
        ],
      ),
    );
  }
}

/// One thing that stands out: what, why, how much, and a cross.
class _Row extends StatelessWidget {
  const _Row({super.key, required this.taste, required this.onTap, required this.onDrop});

  final Taste taste;
  final VoidCallback onTap, onDrop;

  @override
  Widget build(BuildContext context) {
    final t = taste, against = t.value < 0 && t.other == null;
    final c = against ? AppColors.textSecondary : AppColors.primary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm + 2, AppSpacing.xs, AppSpacing.sm + 2),
        child: Row(
          children: [
            IconDisc(cardIcon(t.icon), color: c, size: 38),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.said,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  if (against || t.why != null)
                    Text(
                      [if (against) 'Rather not', ?t.why].join('  ·  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.textSecondary),
                    ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            if (against) Icon(Iconsax.dislike, size: 18, color: c) else SegmentMeter(value: t.value.abs(), segments: 4),
            IconButton(
              tooltip: 'Take away ${t.said}',
              onPressed: onDrop,
              icon: Icon(Icons.close_rounded, size: 19, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

/// All of them, one kind at a time: the fuller the colour, the more it counts.
class _All extends StatelessWidget {
  const _All({required this.now, required this.group, required this.onGroup, required this.onTap});

  final Tastes now;
  final String group;
  final ValueChanged<String> onGroup;
  final ValueChanged<Taste> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.xs, 0, AppSpacing.xs, AppSpacing.sm),
            child: Text(
              'EVERYTHING',
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(letterSpacing: 1.2, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
            ),
          ),
          Row(
            children: [
              for (final (i, (id, label, icon)) in _groups.indexed) ...[
                if (i > 0) const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _GroupTab(icon: icon, label: label, on: id == group, onTap: () => onGroup(id)),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
            curve: AppMotion.standard,
            alignment: Alignment.topCenter,
            child: SwapFade(
              alignment: Alignment.topLeft,
              child: SizedBox(
                key: ValueKey(group),
                width: double.infinity,
                child: Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    for (final t in now.all)
                      if (t.group == group) _Chip(taste: t, onTap: () => onTap(t)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupTab extends StatelessWidget {
  const _GroupTab({required this.icon, required this.label, required this.on, required this.onTap});

  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme, c = on ? AppColors.onPrimary : AppColors.textSecondary;
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? AppColors.primary : scheme.surfaceContainer,
        borderRadius: AppRadii.mdAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
            child: Column(
              children: [
                Icon(icon, size: 18, color: c),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.taste, required this.onTap});

  final Taste taste;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = taste, scheme = Theme.of(context).colorScheme;
    final against = t.clear && t.value < 0 && t.other == null, on = t.clear && !against;
    final c = on ? AppColors.primary : AppColors.textSecondary;
    return Semantics(
      button: true,
      label:
          '${t.said}, ${against
              ? 'rather not'
              : on
              ? 'liked'
              : 'not known yet'}',
      excludeSemantics: true,
      child: PressScale(
        child: Material(
          color: on
              ? Color.alphaBlend(AppColors.primary.withValues(alpha: 0.06 + 0.16 * t.value.abs()), scheme.surfaceContainer)
              : scheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadii.pillAll,
            side: BorderSide(color: on ? AppColors.primary.withValues(alpha: 0.45) : scheme.outlineVariant.withValues(alpha: 0.5)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 9, 14, 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(against ? Iconsax.dislike : cardIcon(t.icon), size: 16, color: c),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      // A habit nobody knows yet is named after what it is about, not after one of its ends.
                      t.clear ? t.said : t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                        color: on ? AppColors.textPrimary : AppColors.textSecondary,
                      ),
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
}

/// One of them on a card: its reason and a slider between its two ends. Answers (the new value, back to what was learned).
class _TasteCard extends StatefulWidget {
  const _TasteCard({required this.taste});

  final Taste taste;

  @override
  State<_TasteCard> createState() => _TasteCardState();
}

class _TasteCardState extends State<_TasteCard> {
  late double _value = (widget.taste.value * 5).round() / 5;

  String get _word {
    final t = widget.taste, much = _value.abs();
    if (much < 0.1) return t.other == null ? 'No matter' : 'Either is fine';
    if (t.other case final other?) return '${much > 0.7 ? 'Always: ' : 'Rather: '}${(_value > 0 ? t.title : other).toLowerCase()}';
    return switch (_value) {
      > 0.7 => 'Love it',
      > 0 => 'Like it',
      < -0.7 => 'Never',
      _ => 'Rather not',
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.taste;
    TextStyle end(bool on) => TextStyle(
      fontSize: 12.5,
      height: 1.25,
      fontWeight: on ? FontWeight.w700 : FontWeight.w500,
      color: on ? AppColors.textPrimary : AppColors.textSecondary,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconDisc(cardIcon(t.icon), size: 46),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.other == null ? t.title : '${t.title} or ${t.other!.toLowerCase()}',
                    style: TextStyle(fontSize: 17, height: 1.25, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    t.why ?? 'Nothing known yet',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        SwapFade(
          alignment: Alignment.center,
          child: Text(
            key: ValueKey(_word),
            _word,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.primary),
          ),
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 8,
            trackShape: const _FromTheMiddle(),
            activeTrackColor: AppColors.primary,
            inactiveTrackColor: AppColors.primary.withValues(alpha: 0.16),
            tickMarkShape: SliderTickMarkShape.noTickMark,
            thumbColor: AppColors.primary,
          ),
          child: Slider(
            min: -1,
            max: 1,
            divisions: 10,
            value: _value,
            semanticFormatterCallback: (_) => _word,
            onChanged: (v) {
              if (v == _value) return;
              if ((v.abs() < 0.1) != (_value.abs() < 0.1)) unawaited(HapticFeedback.selectionClick());
              setState(() => _value = v);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          child: Row(
            children: [
              Expanded(child: Text(t.other ?? 'Not for me', style: end(_value < -0.1))),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(t.other == null ? 'Love it' : t.title, textAlign: TextAlign.end, style: end(_value > 0.1)),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        FilledButton(
          onPressed: () {
            unawaited(HapticFeedback.lightImpact());
            Navigator.pop(context, (_value, false));
          },
          child: const Text('Done'),
        ),
        if (t.set) TextButton(onPressed: () => Navigator.pop(context, (null, true)), child: const Text('Let Saarthi learn it again')),
      ],
    );
  }
}

/// The track is filled from the middle, which means "no matter", to the thumb.
class _FromTheMiddle extends SliderTrackShape with BaseSliderTrackShape {
  const _FromTheMiddle();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
  }) {
    final track = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme, isEnabled: isEnabled, isDiscrete: isDiscrete);
    final round = Radius.circular(track.height / 2), middle = track.center;
    context.canvas
      ..drawRRect(RRect.fromRectAndRadius(track, round), Paint()..color = sliderTheme.inactiveTrackColor!)
      ..drawRRect(
        RRect.fromRectAndRadius(Rect.fromPoints(Offset(middle.dx, track.top), Offset(thumbCenter.dx, track.bottom)), round),
        Paint()..color = sliderTheme.activeTrackColor!,
      )
      ..drawCircle(middle, 3, Paint()..color = sliderTheme.activeTrackColor!);
  }
}
