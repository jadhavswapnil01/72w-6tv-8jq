// lib/features/flex/wish.dart
//
// What somebody asked for in their own words ("a 15 second story of today, no faces"), as the chat understood it, and how long they
// can wait for it.
import 'package:flutter/foundation.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart' show IconData;

import 'look.dart';
import 'photo_facts.dart';
import 'photo_score.dart';
import 'template.dart';

/// How much is looked at before Saarthi chooses.
enum Pace {
  now('Now', 'A few seconds', Iconsax.flash_1),
  soon('Look closer', 'A minute or two', Iconsax.search_zoom_in),
  best('The best', 'While you do other things', Iconsax.magic_star);

  const Pace(this.label, this.line, this.icon);

  final String label, line;
  final IconData icon;
}

/// Who may be on it.
enum InIt { any, us, none }

enum Mood { bright, dark, warm, old }

@immutable
class Wish {
  const Wish({
    this.id = '',
    this.kind = 'story',
    this.label = '',
    this.when = '',
    this.places = 0,
    this.names = const [],
    this.trip,
    this.closed = false,
    this.whole = false,
    this.items = const {},
    this.style,
    this.mood,
    this.people = InIt.any,
    this.focus,
    this.seconds,
    this.title,
    this.words,
    this.pace,
  });

  /// From the card of the chat (server: blocks.make_media).
  factory Wish.of(Map<String, Object?> c) {
    String? s(String k) => switch (c[k]) {
      final String v when v.trim().isNotEmpty => v.trim(),
      _ => null,
    };
    return Wish(
      id: s('id') ?? '',
      kind: s('kind') ?? 'story',
      label: s('label') ?? 'Your trip',
      when: s('when') ?? '',
      places: (c['places'] as num?)?.toInt() ?? 0,
      names: [for (final n in c['names'] as List? ?? const []) '$n'],
      trip: s('trip'),
      closed: c['closed'] == true,
      whole: c['whole'] == true,
      items: {for (final i in c['items'] as List? ?? const []) '$i'},
      style: s('style'),
      mood: Mood.values.asNameMap()[s('mood')],
      people: InIt.values.asNameMap()[s('people')] ?? InIt.any,
      focus: switch (s('focus')) {
        'views' => Role.wide,
        'people' => Role.person,
        'food' => Role.food,
        'details' => Role.detail,
        'road' => Role.road,
        _ => null,
      },
      seconds: (c['seconds'] as num?)?.toDouble(),
      title: s('title'),
      words: s('words'),
      pace: Pace.values.asNameMap()[s('pace')],
    );
  }

  final String id, kind, label, when;
  final int places;
  final List<String> names;
  final String? trip;

  /// An earlier trip; the whole of it or some of its [items].
  final bool closed, whole;
  final Set<String> items;

  final String? style;
  final Mood? mood;
  final InIt people;

  /// What the photos should show.
  final Role? focus;
  final double? seconds;
  final String? title, words;

  /// Null: they did not say.
  final Pace? pace;

  bool get film => kind == 'film';
  bool get post => kind == 'post';

  Wish at(Pace p) => Wish(
    id: id,
    kind: kind,
    label: label,
    when: when,
    places: places,
    names: names,
    trip: trip,
    closed: closed,
    whole: whole,
    items: items,
    style: style,
    mood: mood,
    people: people,
    focus: focus,
    seconds: seconds,
    title: title,
    words: words,
    pace: p,
  );

  /// "No faces" is meant: a photo on which nobody looked for faces yet does not count. What they chose themselves always does.
  bool may(PhotoFacts p) {
    if (people != InIt.none || p.id < 0) return true;
    final s = p.seen;
    if (p.front || s?.faces == null) return false;
    double sure(String k) => s!.labels?[k] ?? 0;
    return s!.faces!.every((f) => f.height < 0.035) &&
        sure('Selfie') < 0.5 &&
        sure('Person') < 0.7 &&
        (s.kinds?[Kind.people] ?? 0) + (s.kinds?[Kind.crowd] ?? 0) < 0.5;
  }

  /// What a photo gains because it shows what they asked for.
  double lean(PhotoFacts p) => (people == InIt.us ? 0.18 * shows(p, Role.person) : 0.0) + (focus == null ? 0.0 : 0.24 * shows(p, focus!));

  /// The look of a template that comes closest to the mood.
  int lookOf(Template t) {
    final m = mood;
    if (m == null) return 0;
    double near(Look l) {
      final light = l.ground.computeLuminance(), glow = l.ground.r - l.ground.b;
      return switch (m) {
        Mood.bright => light,
        Mood.dark => 1 - light,
        Mood.warm => glow + (l.wash == warm ? 0.5 : 0),
        Mood.old => glow * 0.3 + (l.wash == faded || l.wash == greys ? 1 : (l.wash == warm ? 0.4 : 0)),
      };
    }

    var best = 0;
    for (var i = 1; i < t.looks.length; i++) {
      if (near(t.looks[i]) > near(t.looks[best])) best = i;
    }
    return best;
  }

  /// In a few words each, for the card: "15 s", "No faces", "Map film".
  List<(IconData, String)> get marks => [
    if (seconds case final s?) (Iconsax.timer_1, '${s.round()} s'),
    if (style case final s?) (templateOf(s).icon, templateOf(s).name),
    if (people == InIt.none) (Iconsax.eye_slash, 'No faces'),
    if (people == InIt.us) (Iconsax.profile_2user, 'With you on it'),
    if (focus case final f? when f != Role.person || people == InIt.any)
      (
        f.icon,
        switch (f) {
          Role.wide => 'Views',
          Role.person => 'People',
          Role.food => 'Food',
          Role.detail => 'Small things',
          Role.road => 'On the way',
          Role.any => 'Anything',
        },
      ),
    if (mood case final m?)
      (
        Iconsax.colorfilter,
        switch (m) {
          Mood.bright => 'Bright',
          Mood.dark => 'Dark',
          Mood.warm => 'Warm',
          Mood.old => 'Like old photos',
        },
      ),
  ];
}
