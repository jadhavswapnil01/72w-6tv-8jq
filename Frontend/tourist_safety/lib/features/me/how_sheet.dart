// lib/features/me/how_sheet.dart
//
// "How Saarthi knows": the reasons with their times, how sure it is, and what is right instead. A correction counts at once and on
// every screen.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../guide/city_pack.dart';
import '../trips/trip_plan.dart';
import 'me_days_page.dart';
import 'me_state.dart';
import 'me_store.dart';
import 'me_words.dart';
import 'naming.dart' show dayStart, planTime;
import 'timeline.dart' show metres;

Future<void> showHow(BuildContext context, {TripPlan? plan}) => showQuickCard<void>(
  context,
  builder: (_) => ValueListenableBuilder(
    valueListenable: MeStore.instance.state,
    builder: (context, state, _) => state == null ? const SizedBox.shrink() : HowView(state: state, plan: plan),
  ),
);

/// Something that can be put right: the word it stands for, its label, and the place it is about.
typedef _Right = ({String what, String label, IconData icon, String? item, String? name, double? lat, double? lng});

class HowView extends StatefulWidget {
  const HowView({super.key, required this.state, this.plan, this.correcting = false});

  final MeState state;
  final TripPlan? plan;
  final bool correcting;

  @override
  State<HowView> createState() => _HowViewState();
}

class _HowViewState extends State<HowView> {
  late bool _correcting = widget.correcting;
  _Right? _saying;
  bool _changed = false;
  List<PackPlace> _around = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  /// What is close to them in the guide on the phone, as places they may be at.
  Future<void> _find() async {
    final p = widget.state.position;
    if (p == null || widget.state.at.difference(p.at) > const Duration(hours: 2)) return;
    final pack = await CityPacks.instance.near(p.lat, p.lng, withinKm: 25);
    if (pack == null || !mounted) return;
    double far(PackPlace x) => metres(p.lat, p.lng, x.lat!, x.lng!);
    final close = [
      for (final x in pack.places)
        if (x.lat != null && x.lng != null && far(x) < 600 + p.acc) x,
    ]..sort((a, b) => far(a).compareTo(far(b)));
    setState(() => _around = close.take(4).toList());
  }

  Iterable<_Right> _rights() sync* {
    final s = widget.state, leg = s.leg, place = s.place;
    _Right one(String what, String label, IconData icon, {String? item, String? name, double? lat, double? lng}) =>
        (what: what, label: label, icon: icon, item: item, name: name, lat: lat, lng: lng);
    if (leg != null) {
      if (leg.state != 'on') yield one('aboard', 'I am on ${leg.label}', modeIcon(leg.mode), item: leg.item);
      if (leg.state != 'arrived') yield one('arrived', 'I arrived${leg.to == null ? '' : ' in ${leg.to}'}', Iconsax.location_tick, item: leg.item);
      if (leg.state != 'missed') yield one('missed', 'I am not on ${leg.label}', Iconsax.close_circle, item: leg.item);
    }
    if (place != null) yield one('not_here', 'I am not at ${place.name}', Iconsax.location_slash, name: place.name);
    final names = {place?.name};
    final today = dayStart(s.at.subtract(const Duration(hours: 4)));
    for (final it in widget.plan?.items ?? const <TripItem>[]) {
      final p = it.place;
      if (p == null || !p.placed || it.status == 'cancelled') continue;
      final day = dayStart(planTime(it.start));
      final here = it.kind == ItemKind.stay ? s.tonight?.item == it.id : day == today;
      if (here && names.add(p.name)) yield one('here', 'I am at ${p.name}', it.icon, item: it.id, name: p.name, lat: p.lat, lng: p.lng);
    }
    for (final p in _around) {
      if (names.add(p.name)) yield one('here', 'I am at ${p.name}', Iconsax.location, name: p.name, lat: p.lat, lng: p.lng);
    }
    yield s.phase == MePhase.over ? one('going', 'I am still travelling', Iconsax.routing_2) : one('over', 'My trip is over', Iconsax.flag);
  }

  Future<void> _say(_Right r) async {
    if (_saying != null) return;
    unawaited(HapticFeedback.lightImpact());
    setState(() => _saying = r);
    await MeStore.instance.said(r.what, item: r.item, name: r.name, lat: r.lat, lng: r.lng);
    if (!mounted) return;
    setState(() {
      _saying = null;
      _correcting = false;
      _changed = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state, w = MeWords.of(s);
    return AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
      curve: AppMotion.enter,
      alignment: Alignment.topCenter,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconDisc(w?.icon ?? Iconsax.location, size: 44, iconSize: 22),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      w?.title ?? 'Nothing known yet',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 19, height: 1.2, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        SegmentMeter(value: s.sure),
                        const SizedBox(width: AppSpacing.sm),
                        Text(sureWords(s.sure), style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_changed)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              child: Semantics(
                liveRegion: true,
                child: Row(
                  children: [
                    Icon(Iconsax.tick_circle, size: 18, color: AppColors.successText),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(child: Text('Thank you, changed on every screen', style: TextStyle(fontSize: 13.5, color: AppColors.successText))),
                  ],
                ),
              ),
            ),
          const SizedBox(height: AppSpacing.lg),
          SwapFade(
            alignment: Alignment.topLeft,
            child: _correcting
                ? _Rights(key: const ValueKey('right'), rights: _rights().take(9).toList(), saying: _saying, onSay: _say, onBack: () => setState(() => _correcting = false))
                : _Reasons(key: const ValueKey('why'), state: s, onWrong: () => setState(() => _correcting = true)),
          ),
        ],
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm + 2),
    child: Text(text, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
  );
}

class _Reasons extends StatelessWidget {
  const _Reasons({super.key, required this.state, required this.onWrong});

  final MeState state;
  final VoidCallback onWrong;

  static IconData _icon(String by) => switch (by) {
    'plan' => Iconsax.routing_2,
    'you' => Iconsax.user,
    'clock' => Iconsax.clock,
    _ => Iconsax.mobile,
  };

  @override
  Widget build(BuildContext context) {
    final p = state.position;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Title('How Saarthi knows'),
        for (final w in state.because)
          _Reason(icon: _icon(w.by), text: appTimes(w.text), at: w.at == null || w.by == 'plan' ? null : agoWords(w.at!, state.at)),
        if (p != null)
          _Reason(
            icon: Iconsax.gps,
            text: 'Last position, within ${p.acc < 1000 ? '${p.acc.round()} m' : '${(p.acc / 1000).toStringAsFixed(1)} km'}',
            at: agoWords(p.at, state.at),
          ),
        if (state.own) const _Reason(icon: Iconsax.cloud_cross, text: 'Worked out on this phone, without internet'),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(onPressed: onWrong, icon: const Icon(Iconsax.edit_2, size: 17), label: const Text('Not right')),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  final nav = Navigator.of(context);
                  nav.pop();
                  nav.push<void>(MaterialPageRoute(builder: (_) => const MeDaysPage()));
                },
                icon: const Icon(Iconsax.calendar_1, size: 17),
                label: const Text('Your days'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Reason extends StatelessWidget {
  const _Reason({required this.icon, required this.text, this.at});

  final IconData icon;
  final String text;
  final String? at;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: PointLine(icon: icon, text: text)),
      if (at != null)
        Padding(
          padding: const EdgeInsets.only(left: AppSpacing.sm, top: 6),
          child: Text(at!, style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
        ),
    ],
  );
}

class _Rights extends StatelessWidget {
  const _Rights({super.key, required this.rights, required this.saying, required this.onSay, required this.onBack});

  final List<_Right> rights;
  final _Right? saying;
  final ValueChanged<_Right> onSay;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: Text('What is right?', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
          ),
          TextButton(onPressed: onBack, child: const Text('Back')),
        ],
      ),
      for (final r in rights)
        InkWell(
          onTap: () => onSay(r),
          borderRadius: AppRadii.mdAll,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Row(
              children: [
                IconDisc(r.icon, size: 34, iconSize: 17),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    r.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                ),
                if (saying == r)
                  const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textSecondary),
              ],
            ),
          ),
        ),
    ],
  );
}
