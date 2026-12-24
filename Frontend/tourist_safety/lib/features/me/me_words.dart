// lib/features/me/me_words.dart
//
// The state in a few words, the same on every screen: an icon, a headline, one line under it.
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../trips/trip_plan.dart' show dayText;
import 'me_state.dart';

String clockWords(DateTime t) => DateFormat('h:mm a').format(t).toLowerCase();

DateTime _dayOf(DateTime t) => DateTime.utc(t.year, t.month, t.day);

/// "2:05 pm", "yesterday 2:05 pm", "Sat 21 Dec, 2:05 pm", seen from [now].
String whenWords(DateTime t, DateTime now) {
  final days = _dayOf(t).difference(_dayOf(now)).inDays;
  return switch (days) {
    0 => clockWords(t),
    -1 => 'yesterday ${clockWords(t)}',
    1 => 'tomorrow ${clockWords(t)}',
    _ => '${dayText(t)}, ${clockWords(t)}',
  };
}

/// The times in a reason ("since 14:05") as the app writes them.
String appTimes(String text) => text.replaceAllMapped(
  RegExp(r'\b([01]\d|2[0-3]):([0-5]\d)\b'),
  (m) => clockWords(DateTime.utc(2000, 1, 1, int.parse(m[1]!), int.parse(m[2]!))),
);

/// "just now", "12 min ago", "3 h ago", "2 days ago".
String agoWords(DateTime t, DateTime now) {
  final d = now.difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 48) return '${d.inHours} h ago';
  return '${d.inDays} days ago';
}

/// "40 min", "2 h 10 min".
String spanWords(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60;
  return h == 0 ? '$m min' : (m == 0 ? '$h h' : '$h h $m min');
}

String sureWords(double sure) => sure >= 0.85 ? 'Very sure' : (sure >= 0.6 ? 'Fairly sure' : 'Not sure');

IconData modeIcon(String? mode) => switch (mode) {
  'flight' || 'air' => Iconsax.airplane,
  'train' || 'metro' => Icons.train_rounded,
  'bus' => Iconsax.bus,
  'ferry' => Iconsax.ship,
  'walk' || 'run' => Icons.directions_walk_rounded,
  'cycle' => Icons.directions_bike_rounded,
  _ => Iconsax.car,
};

@immutable
class MeWords {
  const MeWords(this.icon, this.kicker, this.title, [this.line]);

  /// Null when there is nothing worth a card.
  static MeWords? of(MeState s) {
    final leg = s.leg, town = s.town?.name, to = leg?.to ?? 'the next stop';
    final maybe = s.sure < 0.6;
    String join(Iterable<String?> parts) => parts.nonNulls.join('  ·  ');
    String since(DateTime? t) => t == null ? '' : 'since ${whenWords(t, s.at)}';
    switch (s.phase) {
      case MePhase.none:
        return town == null ? null : MeWords(Iconsax.location, 'NOW', 'In $town', _seen(s));
      case MePhase.before:
        final start = s.next?.start;
        return MeWords(Iconsax.calendar_1, 'BEFORE THE TRIP', appTimes(s.because.firstOrNull?.text ?? 'Your trip is coming up'), start == null ? null : join([s.next!.name, whenWords(start, s.at)]));
      case MePhase.toStation:
        return MeWords(Iconsax.routing_2, 'ON THE WAY', 'To ${leg?.origin ?? 'your departure'}', leg?.start == null ? null : '${leg!.label} leaves ${whenWords(leg.start!, s.at)}');
      case MePhase.waiting:
        return MeWords(modeIcon(leg?.mode), 'WAITING', 'At ${leg?.origin ?? 'your departure'}', leg?.start == null ? null : '${leg!.label} leaves ${whenWords(leg.start!, s.at)}');
      case MePhase.journey:
        if (leg == null || leg.state != 'on') {
          return MeWords(modeIcon(s.movingBy), 'ON THE MOVE', town == null ? 'On the road' : 'Near $town', join([if ((s.movingKmh ?? 0) > 0) 'about ${s.movingKmh} km/h']));
        }
        return MeWords(modeIcon(leg.mode), maybe ? 'PROBABLY ON THE WAY' : 'ON THE WAY', 'To $to', join([leg.label, if (leg.end != null) 'arrives ${whenWords(leg.end!, s.at)}']));
      case MePhase.arriving:
        return MeWords(Iconsax.location_tick, maybe ? 'PROBABLY ARRIVED' : 'ARRIVED', to, leg?.since == null ? null : whenWords(leg!.since!, s.at));
      case MePhase.town:
        return MeWords(Iconsax.buildings, !maybe ? 'NOW' : (s.position == null ? 'BY YOUR PLAN' : 'LAST SEEN'), 'In ${town ?? 'town'}', maybe && s.position != null ? agoWords(s.position!.at, s.at) : _seen(s));
      case MePhase.place:
        final p = s.place;
        if (p == null) return null;
        final plan = maybe && p.since == null;
        return MeWords(Iconsax.location, plan ? 'BY YOUR PLAN' : 'NOW', '${p.near ? 'Near' : 'At'} ${p.name}', join([if (p.since != null) since(p.since), if (town != null && !p.name.contains(town)) town]));
      case MePhase.night:
        final p = s.place ?? s.tonight;
        return MeWords(Iconsax.moon, 'FOR THE NIGHT', p == null ? 'Resting' : '${p.near ? 'Near' : 'At'} ${p.name}', join([if (p?.since != null) since(p!.since), town]));
      case MePhase.over:
        return MeWords(Iconsax.flag, 'TRIP OVER', 'Welcome back', s.because.firstOrNull?.text);
      case MePhase.home:
        return MeWords(Iconsax.home_2, 'NOW', 'At home', null);
      case MePhase.unsure:
        return const MeWords(Iconsax.location_slash, 'NOW', 'Not sure where you are', 'No position for a while');
    }
  }

  static String? _seen(MeState s) {
    final p = s.position;
    if (p == null) return 'No position for a while';
    return s.at.difference(p.at) < const Duration(minutes: 20) ? null : 'last seen ${agoWords(p.at, s.at)}';
  }

  final IconData icon;
  final String kicker, title;
  final String? line;
}

/// A question of Saarthi's and what can be tapped: the word it stands for, and its label.
@immutable
class MeQuestion {
  const MeQuestion(this.ask, this.text, this.answers);

  final MeAsk ask;
  final String text;
  final List<(String, String)> answers;

  /// [name] is the thing on the plan it is about. Null: this version cannot ask it.
  static MeQuestion? of(MeAsk a, String? name) => switch (a.kind) {
    'arrived' => MeQuestion(a, 'Have you arrived?', const [('arrived', 'Yes'), ('aboard', 'Still on the way'), ('missed', 'I did not take it')]),
    'aboard' => MeQuestion(a, name == null ? 'Are you on your way?' : 'Are you on $name?', const [('aboard', 'Yes'), ('missed', 'No')]),
    'ticket' => MeQuestion(a, name == null ? 'Did your ticket confirm?' : 'Did your ticket for $name confirm?', const [('aboard', 'Yes, I am on it'), ('missed', 'No')]),
    'went' when name != null => MeQuestion(a, 'Did you go to $name?', const [('done', 'Yes'), ('skipped', 'Skipped it'), ('later', 'Later today')]),
    'over' => MeQuestion(a, 'Is your trip over?', const [('over', 'Yes'), ('going', 'Still travelling')]),
    _ => null,
  };
}
