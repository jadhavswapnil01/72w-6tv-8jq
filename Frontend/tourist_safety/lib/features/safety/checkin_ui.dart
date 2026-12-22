import 'dart:async';
import 'dart:math' as math;

import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/core/ui/flush_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/routes.dart';
import '../../app/theme/app_layout.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../models/group_model.dart';
import '../../services/database_service.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_page.dart';
import '../ai/assistant/chat_v2_api.dart';
import 'checkin.dart';
import 'ride_check.dart' show PlateBadge;

/// "9:40 PM".
String checkInClock(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// "10 min", "1 h", "1 h 30".
String checkInSpan(int minutes) {
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h h' : '$h h $m';
}

void _say(BuildContext context, String text) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
}

/// Starts a check-in: how long, who is told, an optional note. Returns the running check-in, or null.
Future<CheckIn?> showCheckInSheet(BuildContext context) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final c = await showModalBottomSheet<CheckIn>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const CheckInForm(),
  );
  if (c != null) {
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Saarthi checks on you at ${checkInClock(c.deadline)}.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
  return c;
}

/// The groups on this phone, and the ones to tick: chosen last time, or the only one.
Future<({List<GroupModel> groups, Set<String> chosen})> loadCheckInGroups() async {
  List<GroupModel> groups;
  try {
    groups = await DatabaseService().getAllGroups();
  } catch (_) {
    groups = const [];
  }
  final prefs = await SharedPreferences.getInstance();
  final last = prefs.getStringList(_lastGroupsKey) ?? const [];
  final ids = {for (final g in groups) g.groupId};
  final chosen = last.where(ids.contains).toSet();
  if (chosen.isEmpty && groups.length == 1) chosen.add(groups.first.groupId);
  return (groups: groups, chosen: chosen);
}

Future<void> saveCheckInGroups(Iterable<String> chosen) async =>
    (await SharedPreferences.getInstance()).setStringList(_lastGroupsKey, chosen.toList());

const _lastGroupsKey = 'checkin.groups';

/// Group chips to tick (who is told), loading, or how to make a group when there is none.
class GroupChips extends StatelessWidget {
  const GroupChips({super.key, required this.groups, required this.chosen, required this.onChanged});

  final List<GroupModel>? groups;
  final Set<String> chosen;
  final void Function(String id, bool on) onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final list = groups;
    if (list == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    if (list.isEmpty) return const _NoGroups();
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final g in list)
          FilterChip(
            showCheckmark: false,
            avatar: chosen.contains(g.groupId)
                ? FlushIcon(Iconsax.tick_circle5, size: 16, color: scheme.primary)
                : Icon(Iconsax.people, size: 16, color: scheme.onSurfaceVariant),
            label: Text(g.name),
            selected: chosen.contains(g.groupId),
            onSelected: (on) => onChanged(g.groupId, on),
          ),
      ],
    );
  }
}

/// How long, who is told, a note, Start. In the sheet it closes with the check-in; on the screen it calls
/// [onStarted] and stays.
class CheckInForm extends StatefulWidget {
  const CheckInForm({super.key, this.header = true, this.onStarted, this.padding});

  final bool header;
  final ValueChanged<CheckIn>? onStarted;
  final EdgeInsets? padding;

  @override
  State<CheckInForm> createState() => _CheckInFormState();
}

class _CheckInFormState extends State<CheckInForm> {
  static const _spans = [10, 15, 20, 30, 45, 60, 90, 120];
  static const _lastMinutesKey = 'checkin.minutes';

  final _note = TextEditingController();
  List<GroupModel>? _groups;
  final _chosen = <String>{};
  int _minutes = 20;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// The groups on this phone; the ones chosen last time (or the only one) come ticked.
  Future<void> _load() async {
    final g = await loadCheckInGroups();
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _groups = g.groups;
      _chosen
        ..clear()
        ..addAll(g.chosen);
      final m = prefs.getInt(_lastMinutesKey);
      if (m != null && _spans.contains(m)) _minutes = m;
    });
  }

  Future<void> _start() async {
    if (_busy || _chosen.isEmpty) return;
    setState(() => _busy = true);
    final nav = Navigator.of(context);
    try {
      final c = await CheckIns.instance.start(minutes: _minutes, groups: _chosen.toList(), note: _note.text);
      await saveCheckInGroups(_chosen);
      await (await SharedPreferences.getInstance()).setInt(_lastMinutesKey, _minutes);
      final done = widget.onStarted;
      if (done != null) {
        done(c);
      } else {
        nav.pop(c);
      }
    } on ChatV2Exception catch (e) {
      if (mounted) _say(context, e.message);
    } catch (_) {
      if (mounted) _say(context, 'No connection. The check-in did not start.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final groups = _groups;
    final at = DateTime.now().add(Duration(minutes: _minutes));
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: widget.padding ?? const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.header) ...[
              Row(
                children: [
                  IconDisc(Iconsax.routing_2, color: AppColors.primary, size: 40),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Walk me home', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                        Text(
                          'Saarthi keeps watch until you arrive.',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
            const CheckInSteps(),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () {
                  final router = GoRouter.of(context);
                  if (widget.onStarted == null) Navigator.of(context).pop();
                  unawaited(router.push(Routes.ride));
                },
                icon: const Icon(Iconsax.car, size: 18),
                label: const Text('In a cab or auto? Ride check'),
              ),
            ),
            _Label(icon: Iconsax.timer_1, text: 'How long', trailing: 'Asks at ${checkInClock(at)}'),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final m in _spans)
                  ChoiceChip(
                    label: Text(checkInSpan(m)),
                    selected: _minutes == m,
                    onSelected: (_) => setState(() => _minutes = m),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            const _Label(icon: Iconsax.people, text: 'Who is told if you do not answer'),
            const SizedBox(height: AppSpacing.sm),
            GroupChips(
              groups: groups,
              chosen: _chosen,
              onChanged: (id, on) => setState(() => on ? _chosen.add(id) : _chosen.remove(id)),
            ),
            const SizedBox(height: AppSpacing.lg),
            TextField(
              controller: _note,
              maxLength: 140,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Where are you going? (optional)',
                hintText: 'Hotel Lakeview, by auto',
                prefixIcon: Icon(Iconsax.location, size: 20),
                counterText: '',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            PointLine(
              icon: Iconsax.lock_1,
              text:
                  'Nothing is shared before ${checkInClock(at.add(const Duration(minutes: 5)))}, '
                  'and only if you do not answer.',
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.icon(
              onPressed: _chosen.isEmpty || _busy ? null : _start,
              icon: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Iconsax.shield_tick, size: 20),
              label: Text(_chosen.isEmpty ? 'Choose a group' : 'Start for ${checkInSpan(_minutes)}'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label({required this.icon, required this.text, this.trailing});

  final IconData icon;
  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 16, color: scheme.onSurfaceVariant),
        const SizedBox(width: AppSpacing.xs + 2),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: scheme.onSurface),
          ),
        ),
        if (trailing case final t?)
          Text(
            t,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primary),
          ),
      ],
    );
  }
}

class _NoGroups extends StatelessWidget {
  const _NoGroups();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: AppRadii.mdAll),
      child: Row(
        children: [
          IconDisc(Iconsax.people, color: scheme.onSurfaceVariant, size: 36),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              'Make a group with family or friends first. Only they are told.',
              style: TextStyle(fontSize: 13, height: 1.35, color: scheme.onSurface),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              GoRouter.of(context).go(Routes.groups);
            },
            child: const Text('Open groups'),
          ),
        ],
      ),
    );
  }
}

/// How a check-in works, as three small illustrated steps.
class CheckInSteps extends StatelessWidget {
  const CheckInSteps({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget step(IconData icon, String n, String text, Color color) => Expanded(
      child: Container(
        padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
        decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: AppRadii.mdAll),
        child: Column(
          children: [
            IconDisc(icon, color: color, size: 34),
            const SizedBox(height: AppSpacing.sm),
            Text(
              n,
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: color),
            ),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, height: 1.3, color: scheme.onSurface),
            ),
          ],
        ),
      ),
    );
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          step(Iconsax.timer_1, 'SET', 'How long the way takes', AppColors.primary),
          const SizedBox(width: AppSpacing.sm),
          step(Iconsax.message_question, 'ASK', 'Saarthi asks: are you safe?', AppColors.info),
          const SizedBox(width: AppSpacing.sm),
          step(Iconsax.people, 'TELL', 'No answer in 5 min? Your group sees you', AppColors.warning),
        ],
      ),
    );
  }
}

/// Home: the running check-in (time left, I'm safe, more time). At night with none running, a small
/// invitation to start one. Nothing otherwise.
class CheckInCard extends StatefulWidget {
  const CheckInCard({super.key});

  @override
  State<CheckInCard> createState() => _CheckInCardState();
}

class _CheckInCardState extends State<CheckInCard> {
  static const _hiddenKey = 'checkin.invite_hidden_until';
  late final AppLifecycleListener _life;
  Timer? _tick;
  DateTime? _inviteHiddenUntil;
  bool _hasGroups = false;

  @override
  void initState() {
    super.initState();
    CheckIns.instance.listen();
    unawaited(CheckIns.instance.refresh());
    unawaited(_loadInvite());
    _life = AppLifecycleListener(onResume: () => unawaited(CheckIns.instance.refresh()));
    _tick = Timer.periodic(const Duration(seconds: 15), (_) {
      final c = CheckIns.instance.current.value;
      if (c == null || !mounted) return;
      final now = DateTime.now();
      // The server moves it on at the deadline and after the grace: read it again then.
      if (!c.missed && now.isAfter(c.tellAt)) unawaited(CheckIns.instance.refresh());
      setState(() {});
    });
  }

  Future<void> _loadInvite() async {
    final prefs = await SharedPreferences.getInstance();
    final hidden = prefs.getInt(_hiddenKey);
    List<GroupModel> groups = const [];
    try {
      groups = await DatabaseService().getAllGroups();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _inviteHiddenUntil = hidden == null ? null : DateTime.fromMillisecondsSinceEpoch(hidden);
      _hasGroups = groups.isNotEmpty;
    });
  }

  Future<void> _hideInvite() async {
    final now = DateTime.now();
    // Until tomorrow at noon: tonight's invitation is gone, tomorrow night's comes back.
    final until = DateTime(now.year, now.month, now.day + (now.hour < 12 ? 0 : 1), 12);
    setState(() => _inviteHiddenUntil = until);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_hiddenKey, until.millisecondsSinceEpoch);
  }

  bool _invite(DateTime now) {
    if (!_hasGroups) return false;
    if (_inviteHiddenUntil case final h? when now.isBefore(h)) return false;
    return now.hour >= 19 || now.hour < 5;
  }

  @override
  void dispose() {
    _life.dispose();
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CheckIn?>(
      valueListenable: CheckIns.instance.current,
      builder: (context, c, _) {
        final now = DateTime.now();
        final Widget child;
        if (c != null) {
          child = Padding(
            padding: const EdgeInsets.only(top: AppSpacing.lg),
            child: CheckInPanel(checkIn: c, now: now),
          );
        } else if (_invite(now)) {
          child = Padding(
            padding: const EdgeInsets.only(top: AppSpacing.lg),
            child: _Invite(onHide: () => unawaited(_hideInvite())),
          );
        } else {
          child = const SizedBox(width: double.infinity);
        }
        return AnimatedSize(
          duration: AppLayout.motion(context, AppMotion.medium),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: child,
        );
      },
    );
  }
}

class _Invite extends StatelessWidget {
  const _Invite({required this.onHide});

  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: AppRadii.lgAll,
      child: InkWell(
        borderRadius: AppRadii.lgAll,
        onTap: () => unawaited(showCheckInSheet(context)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.xs, AppSpacing.md),
          child: Row(
            children: [
              IconDisc(Iconsax.moon, color: AppColors.primary, size: 38),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Heading back late?',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: scheme.onSurface),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Walk me home: your group is told only if you miss the check-in',
                      style: TextStyle(fontSize: 12.5, height: 1.3, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Not tonight',
                onPressed: onHide,
                icon: Icon(Iconsax.close_circle, size: 20, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The running check-in, apart from loading, so it can be drawn anywhere (Home, the SOS screen).
class CheckInPanel extends StatefulWidget {
  const CheckInPanel({super.key, required this.checkIn, required this.now});

  final CheckIn checkIn;
  final DateTime now;

  @override
  State<CheckInPanel> createState() => _CheckInPanelState();
}

class _CheckInPanelState extends State<CheckInPanel> {
  String? _busy; // 'safe' or 'more'

  Future<void> _do(String what) async {
    if (_busy != null) return;
    setState(() => _busy = what);
    try {
      if (what == 'safe') {
        final c = widget.checkIn;
        await CheckIns.instance.safe();
        if (mounted) {
          _say(
            context,
            c.ride != null
                ? 'Glad you arrived. ${c.groupWords} knows.'
                : c.missed
                ? '${c.groupWords} now knows you are safe.'
                : 'Glad you are safe. Check-in ended.',
          );
        }
      } else {
        await CheckIns.instance.more(10);
      }
    } on ChatV2Exception catch (e) {
      if (mounted) _say(context, e.message);
    } catch (_) {
      if (mounted) _say(context, 'No connection. Try again in a moment.');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = widget.checkIn;
    final now = widget.now;
    final asking = !c.missed && !now.isBefore(c.deadline);
    final tone = c.missed ? AppColors.error : (asking ? AppColors.warning : AppColors.primary);
    final left = c.deadline.difference(now);
    final toTell = c.tellAt.difference(now);

    final ride = c.ride;
    final String title;
    final String sub;
    if (ride != null) {
      final where = ride.to.isNotEmpty ? ride.to : null;
      if (c.missed) {
        title = 'Your group can see where you are';
        sub =
            '${c.groupWords} was told${c.toldAt == null ? '' : ' at ${checkInClock(c.toldAt!)}'}. Tap I arrived to tell them.';
      } else if (asking) {
        title = where == null ? 'Did you reach?' : 'Did you reach $where?';
        final mins = math.max(1, (toTell.inSeconds / 60).ceil());
        sub = 'No answer in $mins min and ${c.groupWords} is told.';
      } else {
        title = where == null ? 'Arrive by ${checkInClock(c.deadline)}' : 'Reach $where by ${checkInClock(c.deadline)}';
        sub = c.live
            ? '${c.groupWords} can see you until you arrive'
            : 'Tells ${c.groupWords} only if you do not arrive';
      }
    } else if (c.missed) {
      title = 'Your group can see where you are';
      sub =
          '${c.groupWords} was told${c.toldAt == null ? '' : ' at ${checkInClock(c.toldAt!)}'}. Tap I\'m safe to tell them.';
    } else if (asking) {
      title = 'Are you safe?';
      final mins = math.max(1, (toTell.inSeconds / 60).ceil());
      sub = 'No answer in $mins min and ${c.groupWords} sees where you are.';
    } else {
      title = 'Check in by ${checkInClock(c.deadline)}';
      sub = c.note.isNotEmpty ? c.note : 'Tells ${c.groupWords} only if you do not answer';
    }

    return Container(
      decoration: BoxDecoration(
        color: c.missed ? AppColors.error.withValues(alpha: 0.08) : scheme.surfaceContainer,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: tone.withValues(alpha: 0.45)),
      ),
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(c.missed ? Iconsax.danger : (ride != null ? Iconsax.car : Iconsax.routing_2), size: 15, color: tone),
              const SizedBox(width: AppSpacing.xs),
              Text(
                c.missed ? 'CHECK-IN MISSED' : (ride != null ? 'RIDE CHECK' : 'WALK ME HOME'),
                style: TextStyle(fontSize: 10.5, letterSpacing: 0.6, fontWeight: FontWeight.w700, color: tone),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              _Ring(
                progress: c.missed || asking ? 1 : c.progress(now),
                color: tone,
                child: c.missed
                    ? Icon(Iconsax.location, color: tone, size: 22)
                    : asking
                    ? Icon(Iconsax.message_question, color: tone, size: 22)
                    : _Minutes(left),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: scheme.onSurface),
                    ),
                    if (ride != null && ride.plate.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Row(
                        children: [
                          PlateBadge(plate: ride.plate, kind: ride.kind, small: true),
                          const SizedBox(width: AppSpacing.sm),
                          Flexible(
                            child: Text(
                              ride.kindWord,
                              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, height: 1.3, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _busy == null ? () => unawaited(_do('safe')) : null,
                  icon: _busy == 'safe'
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Iconsax.tick_circle, size: 18),
                  label: Text(c.ride != null ? 'I arrived' : "I'm safe"),
                  style: FilledButton.styleFrom(
                    backgroundColor: c.missed ? AppColors.error : null,
                    foregroundColor: c.missed ? Colors.white : null,
                  ),
                ),
              ),
              if (!c.missed) ...[
                const SizedBox(width: AppSpacing.sm),
                OutlinedButton.icon(
                  onPressed: _busy == null ? () => unawaited(_do('more')) : null,
                  icon: _busy == 'more'
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Iconsax.add, size: 18),
                  label: const Text('10 min'),
                  style: OutlinedButton.styleFrom(foregroundColor: scheme.primary),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _Minutes extends StatelessWidget {
  const _Minutes(this.left);

  final Duration left;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mins = math.max(0, (left.inSeconds / 60).ceil());
    final big = mins >= 60 ? '${mins ~/ 60}:${(mins % 60).toString().padLeft(2, '0')}' : '$mins';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          big,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, height: 1, color: scheme.onSurface),
        ),
        Text(mins >= 60 ? 'h' : 'min', style: TextStyle(fontSize: 10, height: 1.2, color: scheme.onSurfaceVariant)),
      ],
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring({required this.progress, required this.color, required this.child});

  final double progress;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 54,
      height: 54,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox.expand(
            child: CircularProgressIndicator(
              // The ring empties as the time runs out.
              value: 1 - progress,
              strokeWidth: 4,
              strokeCap: StrokeCap.round,
              color: color,
              backgroundColor: color.withValues(alpha: 0.15),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

/// Rebuilds every 15 seconds, so minutes left stay true.
class _Clocked extends StatefulWidget {
  const _Clocked({required this.builder});

  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  State<_Clocked> createState() => _ClockedState();
}

class _ClockedState extends State<_Clocked> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, DateTime.now());
}

/// "Walk me home" as a screen (from chat, the offline assistant, a notification or a link): the running
/// check-in, or the form to start one.
class CheckInScreen extends StatefulWidget {
  const CheckInScreen({super.key});

  @override
  State<CheckInScreen> createState() => _CheckInScreenState();
}

class _CheckInScreenState extends State<CheckInScreen> {
  @override
  void initState() {
    super.initState();
    CheckIns.instance.listen();
    unawaited(CheckIns.instance.refresh());
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'Walk me home',
      bodyBuilder: (context, inset) => ValueListenableBuilder<CheckIn?>(
        valueListenable: CheckIns.instance.current,
        builder: (context, c, _) {
          final pad = EdgeInsets.fromLTRB(AppSpacing.lg, inset.top, AppSpacing.lg, AppSpacing.xxl);
          if (c == null) {
            return CheckInForm(
              header: false,
              padding: pad,
              onStarted: (c) => _say(context, 'Saarthi checks on you at ${checkInClock(c.deadline)}.'),
            );
          }
          return _Clocked(
            builder: (context, now) => ListView(
              padding: pad,
              children: [
                CheckInPanel(checkIn: c, now: now),
                const SizedBox(height: AppSpacing.xl),
                const CheckInSteps(),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The SOS screen's way in: start a check-in, or see the running one.
class WalkMeHomeTile extends StatelessWidget {
  const WalkMeHomeTile({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<CheckIn?>(
      valueListenable: CheckIns.instance.current,
      builder: (context, c, _) {
        if (c != null) {
          return _Clocked(
            builder: (context, now) => CheckInPanel(checkIn: c, now: now),
          );
        }
        return Material(
          color: scheme.surfaceContainer,
          borderRadius: AppRadii.lgAll,
          child: InkWell(
            borderRadius: AppRadii.lgAll,
            onTap: () => unawaited(showCheckInSheet(context)),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                children: [
                  IconDisc(Iconsax.routing_2, color: AppColors.primary, size: 40),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Walk me home',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: scheme.onSurface),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Not an emergency yet? Saarthi checks on you and tells your group if you do not answer.',
                          style: TextStyle(fontSize: 12.5, height: 1.3, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  Icon(Iconsax.arrow_right_3, size: 18, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
