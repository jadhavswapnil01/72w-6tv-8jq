// lib/features/me/me_days_page.dart
//
// The days as Saarthi noted them: where, from when to when, and the ways between. Everything on it can be deleted, one thing or all
// of it, and noting can be paused.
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
import '../settings/settings_page.dart';
import '../trips/trip_plan.dart' show dayText;
import 'me_store.dart';
import 'me_words.dart';
import 'timeline.dart' show indiaClock;

class MeDaysPage extends StatefulWidget {
  const MeDaysPage({super.key, this.load});

  /// For drawings.
  final Future<({bool paused, List<MeDay> days})> Function(DateTime? before)? load;

  @override
  State<MeDaysPage> createState() => _MeDaysPageState();
}

class _MeDaysPageState extends State<MeDaysPage> {
  static const _page = 100;

  List<MeDay>? _days;
  bool _paused = false, _failed = false, _more = false, _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<({bool paused, List<MeDay> days})> _ask(DateTime? before) => widget.load?.call(before) ?? MeStore.instance.history(before: before);

  Future<void> _load({bool earlier = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final before = earlier ? _days?.lastOrNull?.start : null;
      final got = await _ask(before);
      if (!mounted) return;
      setState(() {
        _days = [if (before != null) ...?_days, ...got.days];
        _paused = got.paused;
        _more = got.days.length >= _page;
        _failed = false;
      });
    } catch (e) {
      debugPrint('[me] days: $e');
      if (!mounted) return;
      setState(() => _failed = true);
      if (_days != null) AppFeedback.show(context, 'Saarthi did not answer. Try again in a moment.', kind: FeedbackKind.warning);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Shows [then] at once and takes it back when the server did not agree.
  Future<bool> _change(VoidCallback then, Future<void> Function() ask) async {
    final days = _days, paused = _paused;
    setState(then);
    try {
      await ask();
      return true;
    } catch (e) {
      debugPrint('[me] change: $e');
      if (!mounted) return false;
      setState(() {
        _days = days;
        _paused = paused;
      });
      AppFeedback.show(context, 'That did not reach Saarthi. Nothing was changed.', kind: FeedbackKind.warning);
      return false;
    }
  }

  Future<void> _pause(bool note) async {
    unawaited(HapticFeedback.selectionClick());
    await _change(() => _paused = !note, () => MeStore.instance.pause(!note));
  }

  Future<void> _forget(MeDay d) => _change(() => _days = [..._days!]..remove(d), () => MeStore.instance.forget(d.id));

  Future<void> _forgetAll() async {
    final yes = await confirmAction(
      context,
      title: 'Delete all your days?',
      message: 'Every stay, way and position goes, on this phone and on the server. Your trip stays.',
      confirmLabel: 'Delete all',
      destructive: true,
      icon: Iconsax.trash,
    );
    if (!yes || !mounted) return;
    final gone = await _change(() => _days = const [], MeStore.instance.forget);
    if (gone && mounted) AppFeedback.show(context, 'All your days are deleted.', kind: FeedbackKind.success);
  }

  @override
  Widget build(BuildContext context) {
    final days = _days, now = indiaClock(DateTime.now());
    final groups = <DateTime, List<MeDay>>{};
    for (final d in days ?? const <MeDay>[]) {
      (groups[DateTime.utc(d.start.year, d.start.month, d.start.day)] ??= []).add(d);
    }
    return AppPage(
      title: 'Your days',
      fallbackRoute: Routes.settings,
      onRefresh: _load,
      bodyBuilder: (context, inset) => EntranceScope(
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: inset + const EdgeInsets.only(top: AppSpacing.sm),
          children: _content(context, days, groups, now),
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context, List<MeDay>? days, Map<DateTime, List<MeDay>> groups, DateTime now) => [
    SettingsGroup(
      children: [
        SwitchListTile(
          secondary: const SettingsIcon(Iconsax.location_tick),
          title: const Text('Note my days'),
          subtitle: Text(_paused ? 'Paused: nothing new is noted' : 'Where you are, and how long'),
          value: !_paused,
          onChanged: days == null ? null : _pause,
        ),
      ],
    ),
    if (days == null && _failed)
      _Empty(
        icon: Iconsax.cloud_cross,
        title: 'Your days need the internet',
        line: 'They are kept on the server, encrypted.',
        button: 'Try again',
        onTap: _load,
      )
    else if (days == null)
      LoadingSkeleton(
        child: SettingsGroup(
          title: 'Today',
          children: [
            for (var i = 0; i < 5; i++)
              const ListTile(leading: SettingsIcon(Iconsax.location), title: Text('A place you were at'), subtitle: Text('9:30 am to 11:10 am')),
          ],
        ),
      )
    else if (days.isEmpty)
      _Empty(icon: Iconsax.calendar_1, title: 'No days yet', line: _paused ? 'Noting is paused.' : 'The first one appears after about an hour.')
    else
      for (final (i, MapEntry(key: day, value: items)) in groups.entries.indexed)
        Entrance(
          key: ValueKey(day),
          order: i,
          child: SettingsGroup(
            title: _dayName(day, now),
            children: [for (final d in items) _Row(key: ValueKey(d.id), day: d, onForget: () => _forget(d))],
          ),
        ),
    if (_more)
      Center(
        child: TextButton(onPressed: _busy ? null : () => _load(earlier: true), child: Text(_busy ? 'Loading' : 'Earlier days')),
      ),
    const SizedBox(height: AppSpacing.sm),
    const PointLine(icon: Iconsax.lock_1, text: 'Encrypted on your phone and on the server'),
    const PointLine(icon: Iconsax.clock, text: 'Exact positions go after 30 days, only places stay'),
    const PointLine(icon: Iconsax.eye_slash, text: 'Your groups and other travellers do not see it'),
    if (days?.isNotEmpty ?? false) ...[
      const SizedBox(height: AppSpacing.md),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.errorText,
          side: BorderSide(color: AppColors.errorText.withValues(alpha: 0.5)),
        ),
        onPressed: _forgetAll,
        icon: const Icon(Iconsax.trash, size: 18),
        label: const Text('Delete all my days'),
      ),
    ],
  ];

  static String _dayName(DateTime day, DateTime now) => switch (DateTime.utc(now.year, now.month, now.day).difference(day).inDays) {
    0 => 'Today',
    1 => 'Yesterday',
    _ => dayText(day),
  };
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.day, required this.onForget});

  final MeDay day;
  final VoidCallback onForget;

  @override
  Widget build(BuildContext context) {
    final d = day, km = d.km ?? 0;
    final title = d.stay
        ? (d.name == null ? 'A stop${d.town == null ? '' : ' in ${d.town}'}' : '${d.near ? 'Near ' : ''}${d.name}')
        : 'On the way${km < 0.1 ? '' : ', ${km < 10 ? km.toStringAsFixed(1) : km.round()} km'}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.xs, AppSpacing.sm),
      child: Row(
        children: [
          SizedBox(
            width: 36,
            child: d.stay
                ? const IconDisc(Iconsax.location, size: 34, iconSize: 17)
                : Icon(modeIcon(d.by == 'road' ? null : d.by), size: 18, color: AppColors.textSecondary),
          ),
          const SizedBox(width: AppSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: d.stay ? 15 : 13.5,
                    height: 1.25,
                    fontWeight: d.stay ? FontWeight.w700 : FontWeight.w500,
                    color: d.stay ? AppColors.textPrimary : AppColors.textSecondary,
                  ),
                ),
                Text(
                  '${clockWords(d.start)} to ${clockWords(d.end)}  ·  ${spanWords(d.end.difference(d.start))}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Delete',
            onPressed: onForget,
            icon: Icon(Iconsax.trash, size: 18, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.line, this.button, this.onTap});

  final IconData icon;
  final String title, line;
  final String? button;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
    child: Column(
      children: [
        IconDisc(icon, size: 56, iconSize: 28),
        const SizedBox(height: AppSpacing.md),
        Text(
          title,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        ),
        const SizedBox(height: 4),
        Text(
          line,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
        ),
        if (button != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.md),
            child: OutlinedButton(onPressed: onTap, child: Text(button!)),
          ),
      ],
    ),
  );
}
