// lib/features/dev/console/understanding_page.dart
//
// The developer's own state, as the server works it out and as this phone does by itself: both must say the same.
import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../me/me_card.dart';
import '../../me/me_days_page.dart';
import '../../me/me_state.dart';
import '../../me/me_store.dart';
import '../../me/me_words.dart';
import '../../me/timeline.dart' show indiaClock;
import '../../trips/trip_plan.dart' show dayText;
import 'dev_widgets.dart';

class UnderstandingPage extends StatelessWidget {
  const UnderstandingPage({super.key});

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Understanding',
    load: () async {
      final (server, phone) = await MeStore.instance.both();
      return {'server': server?.toJson(), 'phone': phone?.toJson()};
    },
    builder: (context, d, again) {
      final states = {
        for (final by in const ['server', 'phone'])
          by: switch (d[by]) {
            final Map<String, Object?> j => MeState.fromJson(j),
            _ => null,
          },
      };
      final server = states['server'], phone = states['phone'];
      final same = server != null && phone != null && server.phase == phone.phase && server.place?.name == phone.place?.name;
      return [
        PointLine(
          icon: same ? Iconsax.tick_circle : Iconsax.info_circle,
          color: same ? AppColors.success : AppColors.warning,
          text: same ? 'Server and phone say the same' : 'Server and phone differ, or one of them knows nothing',
        ),
        for (final (by, title) in const [('server', 'The server'), ('phone', 'This phone, by itself')])
          SettingsGroup(
            title: title,
            children: [
              if (states[by] case final s?) ...[
                if (MeWords.of(s) case final w?) Padding(padding: const EdgeInsets.all(AppSpacing.sm), child: MeView(state: s, words: w)),
                for (final d in s.today) ListTile(dense: true, title: Text(d.item), trailing: Text('${d.state}, ${(d.sure * 100).round()} %')),
                DevRow(
                  icon: Iconsax.code_1,
                  title: '${s.phase.wire}, ${(s.sure * 100).round()} % sure',
                  subtitle: [for (final w in s.because) w.text].join('\n'),
                  onTap: () => unawaited(showRaw(context, title, s.toJson())),
                ),
              ] else
                const ListTile(title: Text('Nothing known')),
            ],
          ),
        SettingsGroup(
          children: [
            DevRow(
              icon: Iconsax.calendar_1,
              title: 'Your days',
              subtitle: 'The stays and ways that were noted',
              onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const MeDaysPage())),
            ),
            DevRow(
              icon: Iconsax.video_play,
              title: 'A day once more',
              subtitle: 'What Saarthi thought, wherever it changed',
              onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const ReplayPage())),
            ),
          ],
        ),
      ];
    },
  );
}

/// A real day by the rules of today: each time the state changed, with its reasons.
class ReplayPage extends StatefulWidget {
  const ReplayPage({super.key});

  @override
  State<ReplayPage> createState() => _ReplayPageState();
}

class _ReplayPageState extends State<ReplayPage> {
  int _back = 0;

  @override
  Widget build(BuildContext context) {
    final now = indiaClock(DateTime.now());
    DateTime dayOf(int back) => DateTime.utc(now.year, now.month, now.day - back);
    return DevPage(
      key: ValueKey(_back),
      title: 'A day once more',
      load: () async => {'states': await MeStore.instance.replay(dayOf(_back))},
      builder: (context, d, again) {
        final states = d['states']! as List<MeState>;
        return [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: AppSpacing.sm,
              children: [
                for (var i = 0; i < 8; i++)
                  ChoiceChip(
                    label: Text(switch (i) { 0 => 'Today', 1 => 'Yesterday', _ => dayText(dayOf(i)) }),
                    selected: i == _back,
                    onSelected: (_) => setState(() => _back = i),
                  ),
              ],
            ),
          ),
          SettingsGroup(
            children: [
              for (final s in states)
                DevRow(
                  icon: MeWords.of(s)?.icon ?? Iconsax.minus_cirlce,
                  title: '${clockWords(s.at)}  ${MeWords.of(s)?.title ?? 'Nothing to say'}',
                  subtitle: '${s.phase.wire}, ${(s.sure * 100).round()} %  ${s.because.map((w) => w.text).join(', ')}',
                  onTap: () => unawaited(showRaw(context, clockWords(s.at), s.toJson())),
                ),
            ],
          ),
        ];
      },
    );
  }
}
