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

double _most(Map<String, double>? l, Set<String> of) => l == null ? 0 : of.fold(0.0, (a, k) => math.max(a, l[k] ?? 0));
double _ramp(double v, double from, double to) => ((v - from) / (to - from)).clamp(0.0, 1.0);

bool paper(PhotoFacts p) => _most(p.seen?.labels, _papers) > 0.62;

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

/// How much it shows what the place asks for, from 0 (something else) over 0.5 (cannot tell) to 1.
double shows(PhotoFacts p, Role role) {
  final s = p.seen, l = s?.labels, faces = s?.faces;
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
      final sight = math.max(_most(l, _views), _most(l, _built));
      return (sight * 0.95 + 0.12 - _ramp(face, 0.08, 0.25) * 0.85 - _most(l, _dishes) * 0.5).clamp(0.0, 1.0);
    case Role.person:
      if (big == 0) return math.max(l['Person'] ?? 0, l['Crowd'] ?? 0) * 0.45;
      // Someone in a place, not only a face.
      return (0.72 + 0.28 * (1 - _ramp((face - 0.24).abs(), 0.05, 0.45))).clamp(0.0, 1.0);
    case Role.food:
      return (_most(l, _dishes) * 1.05 - _ramp(face, 0.1, 0.3) * 0.6).clamp(0.0, 1.0);
    case Role.road:
      return (_most(l, _moving) - _ramp(face, 0.15, 0.4) * 0.4).clamp(0.0, 1.0);
    case Role.detail:
      return (math.max(_most(l, _small), _most(l, _dishes) * 0.7) + 0.05 - _ramp(face, 0.08, 0.25) * 0.8).clamp(0.0, 1.0);
    case Role.any:
      return 0.75;
  }
}

/// How much of it is left in a place of [shape] when its edges are cut.
double kept(PhotoFacts p, double shape) => math.min(p.shape, shape) / math.max(p.shape, shape);

/// Everything together.
double fits(PhotoFacts p, Slot slot, [List<String>? why]) {
  final show = shows(p, slot.role), room = kept(p, slot.shape);
  if (slot.role != Role.any && show > 0.7) why?.add(slot.role.label);
  if (slot.item != null && slot.item == p.item) why?.add('Taken there');
  return quality(p, why) * 0.45 +
      show * 0.34 +
      _ramp(room, 0.3, 0.85) * 0.13 +
      (slot.item != null && slot.item == p.item ? 0.3 : 0) -
      math.min(p.used, 4) * 0.03;
}
