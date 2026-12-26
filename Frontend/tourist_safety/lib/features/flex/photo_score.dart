// lib/features/flex/photo_score.dart
//
// How good a photo is and how well it stands in a place of a template, in plain sums that can be said in words. Small models only
// say what is on it; what is made of that stands here.
import 'dart:math' as math;

import 'photo_facts.dart';
import 'template.dart';

const _views = {
  'Mountain', 'Lake', 'River', 'Beach', 'Waterfall', 'Forest', 'Field', 'Skyline', 'Cliff', 'Canyon', 'Desert', 'Dune', 'Prairie', 'Volcano', //
  'Glacier', 'Jungle', 'Fog', 'Rainbow', 'Storm', 'Sunset', 'Sky', 'Garden', 'Park', 'Farm', 'Reef', 'Pier', 'Cave', 'Dam',
};
const _built = {
  'Monument', 'Temple', 'Palace', 'Castle', 'Ruins', 'Cathedral', 'Church', 'Mosque', 'Building', 'Tower', 'Bridge', 'Lighthouse', 'Museum', //
  'Skyscraper', 'Statue', 'Stairs',
};
const _dishes = {
  'Food', 'Cuisine', 'Fast food', 'Meal', 'Supper', 'Lunch', 'Coffee', 'Cappuccino', 'Juice', 'Bread', 'Vegetable', 'Fruit', 'Cake', 'Pizza', //
  'Bento', 'Couscous', 'Cookie', 'Gelato', 'Pie', 'Pho', 'Sushi', 'Tableware', 'Cutlery', 'Eating', 'Picnic', 'Icing', 'Cup',
};
const _moving = {
  'Vehicle', 'Car', 'Bus', 'Train', 'Motorcycle', 'Bicycle', 'Road', 'Rickshaw', 'Airplane', 'Aircraft', 'Airliner', 'Aviation', 'Boat', 'Van', //
  'Track', 'Asphalt', 'Windshield', 'Cycling', 'Kayak', 'Canoe', 'Sailboat', 'Speedboat', 'Helicopter', 'Backpacking', 'Wheel',
};
const _small = {
  'Flower', 'Petal', 'Textile', 'Jewellery', 'Pattern', 'Statue', 'Bird', 'Insect', 'Butterfly', 'Plant', 'Flora', 'Shell', 'Twig', 'Branch', //
  'Cat', 'Dog', 'Musical instrument', 'Bangle', 'Bracelet', 'Necklace', 'Porcelain', 'Wreath', 'Tile', 'Flowerpot',
};

/// Papers and screens: never chosen by Saarthi, because a name or a number may stand on them.
const _papers = {
  'Receipt',
  'Passport',
  'Screenshot',
  'Web page',
  'Newspaper',
  'Paper',
  'Money',
  'Icon',
  'Document',
  'Whiteboard',
  'Presentation',
  'News',
  'Menu',
};

/// Things to wear, as a shop has them.
const _wear = {'Shoe', 'Sneakers', 'Jeans', 'Denim', 'Jacket', 'Outerwear', 'Shorts', 'Pocket', 'Swimwear', 'Handbag', 'Product'};

/// What each kind is worth where something is asked for.
const _worth = <Role, Map<Kind, double>>{
  Role.wide: {
    Kind.view: 1, Kind.water: 1, Kind.waterfall: 1, Kind.sunset: 1, Kind.monument: 1, Kind.temple: 1, Kind.night: 0.9, //
    Kind.street: 0.5, Kind.boat: 0.5, Kind.flower: 0.3, Kind.crowd: 0.3, Kind.market: 0.3, Kind.road: 0.25, Kind.train: 0.2,
  },
  Role.person: {Kind.people: 1, Kind.crowd: 0.6},
  Role.food: {Kind.food: 1, Kind.drink: 0.9, Kind.market: 0.2},
  Role.road: {Kind.train: 1, Kind.road: 1, Kind.boat: 0.9, Kind.street: 0.3},
  Role.detail: {
    Kind.flower: 1,
    Kind.craft: 1,
    Kind.animal: 0.9,
    Kind.food: 0.6,
    Kind.drink: 0.6,
    Kind.market: 0.5,
    Kind.sign: 0.4,
    Kind.temple: 0.15,
  },
};

double _of(Map<Kind, double> k, Role role) => _worth[role]!.entries.fold(0.0, (s, e) => s + e.value * (k[e.key] ?? 0));

double _most(Map<String, double>? l, Set<String> of) => l == null ? 0 : of.fold(0.0, (a, k) => math.max(a, l[k] ?? 0));
double _ramp(double v, double from, double to) => ((v - from) / (to - from)).clamp(0.0, 1.0);

/// Two models look for them. One is enough, unless the other is sure that it is something else.
bool paper(PhotoFacts p) {
  final k = p.seen?.kinds, sure = k == null ? null : (k[Kind.paper] ?? 0) + (k[Kind.screen] ?? 0);
  // A poster is one also where the picture on it is a view: the phone number of who printed it stands beside.
  return (sure ?? 0) > 0.5 || (_most(p.seen?.labels, _papers) > 0.62 && (sure ?? 1) > 0.04) || (p.seen?.labels?['Poster'] ?? 0) > 0.7;
}

/// A jacket on a rack, a pair of shoes: photographed to compare or to ask at home, no memory of the trip. Woven cloth and patterns are
/// not meant, they are what a place makes.
bool goods(PhotoFacts p) {
  final s = p.seen, k = s?.kinds, l = s?.labels;
  if (k == null || l == null || (s?.faces ?? const []).isNotEmpty) return false;
  final craft = k[Kind.craft] ?? 0;
  if (craft > 0.6) return _most(l, _wear) > 0.6;
  final scene = [Kind.view, Kind.water, Kind.monument, Kind.temple, Kind.street, Kind.road, Kind.market, Kind.sign].fold(0.0, (a, b) => a + (k[b] ?? 0));
  return scene < 0.3 && math.max(l['Shoe'] ?? 0, l['Sneakers'] ?? 0) > 0.8;
}

/// From 0 to 1, whatever it shows. [why] gathers what speaks for it, in words for the traveller.
double quality(PhotoFacts p, [List<String>? why]) {
  final s = p.seen;
  var q = 0.5;
  if (p.liked) {
    q += 0.22;
    why?.add('You marked it');
  }
  if (p.edited) q += 0.08;
  if (p.origin == Origin.received) q -= 0.15;
  if (p.film ? p.width * p.height < 700000 : p.width * p.height > 0 && p.width * p.height < 1200000) q -= 0.15;
  if (p.shutter case final t? when t > 0.07 && !p.film) q -= 0.06;
  if (s == null) return q.clamp(0.0, 1.0);
  final clear = _ramp(s.sharp, 1.2, 6.5);
  q += (clear - 0.5) * 0.5;
  if (clear > 0.75) why?.add('Sharp');
  if (s.bright < 0.16) q -= 0.16;
  if (s.dark > 0.35) q -= 0.14 * _ramp(s.dark, 0.35, 0.8);
  if (s.burnt > 0.12) q -= 0.2 * _ramp(s.burnt, 0.12, 0.5);
  q += (_ramp(s.contrast, 0.25, 0.75) - 0.5) * 0.12 + (_ramp(s.colour, 0.12, 0.55) - 0.5) * 0.14;
  final hour = p.at.hour + p.at.minute / 60;
  if (s.warm > 0.3 && (hour < 8.2 && hour > 5 || hour > 16.4 && hour < 19.2)) {
    q += 0.08;
    why?.add('Golden light');
  }
  final faces = [...?s.faces?.where((f) => f.height > 0.07)];
  if (faces.isNotEmpty) {
    final shut = faces.where((f) => (f.eyes ?? 1) < 0.25).length, smiling = faces.where((f) => (f.smile ?? 0) > 0.6).length;
    if (shut > 0) {
      q -= 0.24 * shut / faces.length + 0.05;
    } else if (faces.any((f) => (f.eyes ?? 0) > 0.7)) {
      why?.add('Eyes open');
    }
    if (smiling > 0) {
      q += 0.1 * smiling / faces.length;
      why?.add(smiling > 1 ? 'Smiles' : 'A smile');
    }
  }
  return q.clamp(0.0, 1.0);
}

/// How much it is a picture of a meal, from 0 to 1.
double atTable(PhotoFacts p) {
  final k = p.seen?.kinds;
  return k != null ? math.max(k[Kind.food] ?? 0, k[Kind.drink] ?? 0) : _most(p.seen?.labels, _dishes);
}

/// How much it shows what the place asks for, from 0 (something else) over 0.5 (cannot tell) to 1.
double shows(PhotoFacts p, Role role) {
  final s = p.seen, l = s?.labels, faces = s?.faces, k = s?.kinds;
  if (role == Role.any) return 0.75;
  if (l == null || faces == null) {
    // Not looked at yet: only what the file itself says.
    return switch (role) {
      Role.wide => p.front ? 0.05 : (p.panorama ? 0.8 : 0.5),
      Role.person => p.front ? 0.9 : 0.45,
      _ => p.front ? 0.05 : 0.45,
    };
  }
  final face = p.largestFace?.height ?? 0, big = faces.where((f) => f.height > 0.08).length;
  switch (role) {
    case Role.wide:
      final near = _ramp(face, 0.08, 0.25) * 0.85;
      if (k != null) return (_of(k, role) + 0.05 - near).clamp(0.0, 1.0);
      final sight = math.max(_most(l, _views), _most(l, _built));
      return (sight * 0.95 + 0.12 - near - _most(l, _dishes) * 0.5).clamp(0.0, 1.0);
    case Role.person:
      // From behind or far away.
      if (big == 0) return k != null ? _of(k, role) * 0.5 : math.max(l['Person'] ?? 0, l['Crowd'] ?? 0) * 0.45;
      // Someone in a place, not only a face; best where there is something to see, least at a table.
      final sight = k != null ? _of(k, Role.wide).clamp(0.0, 1.0) : math.max(_most(l, _views), _most(l, _built)), table = atTable(p);
      final inside = _ramp(k?[Kind.room] ?? 0, 0.1, 0.6) * (1 - sight);
      return (0.54 + 0.22 * (1 - _ramp((face - 0.24).abs(), 0.05, 0.45)) + 0.24 * sight - 0.4 * math.max(_ramp(table, 0.15, 0.6), inside * 0.6)).clamp(
        0.0,
        1.0,
      );
    case Role.food:
      return ((k != null ? _of(k, role) : _most(l, _dishes) * 1.05) - _ramp(face, 0.1, 0.3) * 0.6).clamp(0.0, 1.0);
    case Role.road:
      return ((k != null ? _of(k, role) : _most(l, _moving)) - _ramp(face, 0.15, 0.4) * 0.4).clamp(0.0, 1.0);
    case Role.detail:
      return ((k != null ? _of(k, role) : math.max(_most(l, _small), _most(l, _dishes) * 0.7) + 0.05) - _ramp(face, 0.08, 0.25) * 0.8).clamp(
        0.0,
        1.0,
      );
    case Role.any:
      return 0.75;
  }
}

double _landmark(PhotoFacts p) {
  final k = p.seen?.kinds;
  return k == null ? 0 : ((k[Kind.monument] ?? 0) + (k[Kind.temple] ?? 0) + (k[Kind.waterfall] ?? 0)).clamp(0.0, 1.0);
}

/// The same for a place that also takes something else.
double answers(PhotoFacts p, Slot slot) =>
    slot.or == null ? shows(p, slot.role) : math.max(shows(p, slot.role), shows(p, slot.or!) * 0.9);

/// How much of it is left in a place of [shape] when its edges are cut.
double kept(PhotoFacts p, double shape) => math.min(p.shape, shape) / math.max(p.shape, shape);

/// Everything together.
double fits(PhotoFacts p, Slot slot, [List<String>? why]) {
  final show = answers(p, slot), room = kept(p, slot.shape);
  if (slot.role != Role.any && show > 0.7) why?.add(shows(p, slot.role) >= show ? slot.role.label : slot.or!.label);
  if (slot.item != null && slot.item == p.item) why?.add('Taken there');
  return quality(p, why) * 0.45 +
      show * 0.34 +
      _ramp(room, 0.3, 0.85) * 0.13 +
      (slot.item != null && slot.item == p.item ? 0.3 : 0) +
      (slot.sight ? 0.14 * _landmark(p) : 0) -
      math.min(p.used, 4) * 0.03;
}
