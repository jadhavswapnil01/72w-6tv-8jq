// lib/features/trips/money.dart
//
// What a trip costs and who owes whom. Whole paise everywhere, so nothing is lost by rounding. Worked out here, not on the server
// (Backend/server/intel/trips/money.py only keeps it): it has to be there without internet too.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'trip_plan.dart';

/// The traveller among the people of a trip.
const me = 'me';

enum ExpenseKind {
  food('Food', Icons.restaurant_rounded),
  stay('Stay', Icons.hotel_rounded),
  travel('Travel', Icons.directions_bus_rounded),
  sights('Sights', Icons.confirmation_number_rounded),
  shopping('Shopping', Icons.shopping_bag_rounded),
  other('Other', Icons.receipt_long_rounded);

  const ExpenseKind(this.label, this.icon);

  final String label;
  final IconData icon;

  static ExpenseKind parse(Object? v) => values.where((k) => k.name == v).firstOrNull ?? other;

  static final _words = {
    food: RegExp(
      r'\b(?:food|lunch|dinner|breakfast|snacks?|tea|chai|coffee|meals?|thali|water|juice|ice ?cream|restaurant|cafe|dhaba|sweets?|beer|drinks?|groceries)\b',
    ),
    stay: RegExp(r'\b(?:hotel|room|hostel|homestay|resort|lodge|stay|dorm|camp(?:ing)?)\b'),
    travel: RegExp(
      r'\b(?:cab|taxi|auto|rickshaw|bus|train|flight|metro|petrol|diesel|fuel|toll|parking|scooter|bike|car|ferry|boat|uber|ola|rapido|ticket to)\b',
    ),
    sights: RegExp(r'\b(?:entry|entrance|museum|fort|palace|zoo|garden|guide|show|tour|safari|trek(?:king)?|rafting|boating|tickets?)\b'),
    shopping: RegExp(r'\b(?:shopping|souvenirs?|gifts?|clothes|shirt|saree|shoes|market|chocolates?|medicines?|pharmacy)\b'),
  };

  /// What [text] is most likely about; null when nothing says so.
  static ExpenseKind? of(String text) {
    final t = text.toLowerCase();
    return _words.entries.where((e) => e.value.hasMatch(t)).firstOrNull?.key;
  }
}

@immutable
class Person {
  const Person(this.id, this.name, {this.upi});

  factory Person.of(Map<String, Object?> j) => Person('${j['id']}', '${j['name']}', upi: j['upi'] as String?);

  final String id, name;

  /// Where they are paid.
  final String? upi;

  Person payAt(String? upi) => Person(id, name, upi: upi);
  Map<String, Object?> toJson() => {'id': id, 'name': name, 'upi': ?upi};
}

@immutable
class Expense {
  const Expense({
    required this.id,
    required this.paise,
    required this.day,
    this.what = '',
    this.kind = ExpenseKind.other,
    this.by = me,
    this.among = const [],
    this.item,
    this.back = false,
  });

  factory Expense.of(Map<String, Object?> j) => Expense(
    id: '${j['id']}',
    paise: (j['paise'] as num).toInt(),
    day: tripDay(j['day'] as String?) ?? DateTime(2000),
    what: '${j['what'] ?? ''}',
    kind: ExpenseKind.parse(j['kind']),
    by: '${j['by'] ?? me}',
    among: [for (final w in j['among'] as List? ?? const []) '$w'],
    item: j['item'] as String?,
    back: j['back'] == true,
  );

  final String id, what, by;
  final int paise;
  final DateTime day;
  final ExpenseKind kind;

  /// Who shares it; empty: everybody.
  final List<String> among;

  /// The ticket or booking this is the price of.
  final String? item;

  /// [by] paid it back to the one in [among]: nothing was bought.
  final bool back;

  String get name => what.isEmpty ? kind.label : what;

  Map<String, Object?> toJson() => {
    'id': id,
    'what': what,
    'paise': paise,
    'day': wireDay(day),
    'kind': kind.name,
    'by': by,
    'among': among,
    'item': ?item,
    if (back) 'back': true,
  };
}

/// [from] gives [to] this much, and nobody owes anybody any more once all are done.
typedef Settle = ({String from, String to, int paise});

@immutable
class Purse {
  const Purse({this.budget, this.people = const [], this.spent = const [], this.skip = const {}});

  factory Purse.of(Map<String, Object?> j) => Purse(
    budget: (j['budget'] as num?)?.toInt(),
    people: [for (final p in (j['people'] as List? ?? const []).whereType<Map>()) Person.of(p.cast<String, Object?>())],
    spent: [for (final e in (j['spent'] as List? ?? const []).whereType<Map>()) Expense.of(e.cast<String, Object?>())],
    skip: {for (final i in j['skip'] as List? ?? const []) '$i'},
  );

  /// The traveller's own.
  final int? budget;
  final List<Person> people;
  final List<Expense> spent;

  /// Tickets whose price they do not want here.
  final Set<String> skip;

  bool get isEmpty => budget == null && people.isEmpty && spent.isEmpty;

  /// What was bought, without what was only paid back.
  Iterable<Expense> get bought => spent.where((e) => !e.back);
  int get total => bought.fold(0, (n, e) => n + e.paise);

  /// What the traveller has of it, whoever paid.
  int get mine => bought.fold(0, (n, e) => n + (shares(e)[me] ?? 0));

  Map<ExpenseKind, int> get byKind {
    final out = <ExpenseKind, int>{};
    for (final e in bought) {
      if (shares(e)[me] case final n? when n > 0) out[e.kind] = (out[e.kind] ?? 0) + n;
    }
    return Map.fromEntries(out.entries.toList()..sort((a, b) => b.value.compareTo(a.value)));
  }

  String nameOf(String id) => id == me ? 'You' : (people.where((p) => p.id == id).firstOrNull?.name ?? 'Someone');

  /// Who has how much of [e]. What does not divide goes, paise by paise, to the first of them.
  Map<String, int> shares(Expense e) {
    final who = e.among.isEmpty ? [me, for (final p in people) p.id] : e.among;
    final each = e.paise ~/ who.length, rest = e.paise % who.length;
    return {for (final (i, w) in who.indexed) w: each + (i < rest ? 1 : 0)};
  }

  /// What everybody gets (above nothing) or owes (below).
  Map<String, int> get balances {
    final out = <String, int>{};
    for (final e in spent) {
      out[e.by] = (out[e.by] ?? 0) + e.paise;
      shares(e).forEach((w, n) => out[w] = (out[w] ?? 0) - n);
    }
    return out..removeWhere((_, n) => n == 0);
  }

  List<Settle> get settle => settled(balances);

  /// Tickets and bookings of the trip that say what they cost and are not in here yet.
  List<TripItem> offers(Iterable<TripItem> items) {
    final have = {for (final e in spent) ?e.item, ...skip};
    return [
      for (final i in items)
        if ((i.price ?? 0) > 0 && i.status != 'cancelled' && !have.contains(i.id)) i,
    ];
  }
}

/// The fewest payments after which nobody owes anybody. Those whose balances cancel out among themselves settle among themselves: every
/// such circle saves one payment, so the most circles are looked for. That is tried out for up to twelve people; with more, everybody
/// settles in one circle.
List<Settle> settled(Map<String, int> balances) {
  final who = [
    for (final e in balances.entries)
      if (e.value != 0) e.key,
  ]..sort((a, b) => balances[b]!.compareTo(balances[a]!));
  if (who.isEmpty) return const [];
  if (who.length > 12) return _circle(who, balances);
  final all = (1 << who.length) - 1;
  final sum = List.filled(all + 1, 0), most = List.filled(all + 1, 0);
  for (var m = 1; m <= all; m++) {
    final low = m & -m;
    sum[m] = sum[m ^ low] + balances[who[low.bitLength - 1]]!;
    for (var i = 0; i < who.length; i++) {
      if (m & (1 << i) != 0) most[m] = max(most[m], most[m ^ (1 << i)]);
    }
    if (sum[m] == 0) most[m]++;
  }
  final out = <Settle>[];
  var left = all, circle = <String>[];
  while (left != 0) {
    // Back the way the count was found: without this one there are as many circles, less the one that closes here.
    final want = most[left] - (sum[left] == 0 ? 1 : 0);
    if (sum[left] == 0 && circle.isNotEmpty) {
      out.addAll(_circle(circle, balances));
      circle = [];
    }
    final i = [
      for (var i = 0; i < who.length; i++)
        if (left & (1 << i) != 0) i,
    ].firstWhere((i) => most[left ^ (1 << i)] == want);
    circle.add(who[i]);
    left ^= 1 << i;
  }
  return out..addAll(_circle(circle, balances));
}

/// Whoever owes most pays the one who gets most, until nothing is left.
List<Settle> _circle(List<String> who, Map<String, int> balances) {
  final left = {for (final w in who) w: balances[w]!}, out = <Settle>[];
  while (true) {
    final get = left.entries.reduce((a, b) => b.value > a.value ? b : a), owe = left.entries.reduce((a, b) => b.value < a.value ? b : a);
    final n = min(get.value, -owe.value);
    if (n <= 0) return out;
    out.add((from: owe.key, to: get.key, paise: n));
    left[get.key] = get.value - n;
    left[owe.key] = owe.value + n;
  }
}

/// "₹1,245", "₹1,23,456.50".
String rupees(int paise) {
  final whole = (paise.abs() ~/ 100).toString(), part = paise.abs() % 100;
  var head = whole.length > 3 ? whole.substring(0, whole.length - 3) : '', out = whole.length > 3 ? whole.substring(whole.length - 3) : whole;
  while (head.isNotEmpty) {
    final cut = max(0, head.length - 2);
    out = '${head.substring(cut)},$out';
    head = head.substring(0, cut);
  }
  return '${paise < 0 ? '-' : ''}₹$out${part == 0 ? '' : '.${'$part'.padLeft(2, '0')}'}';
}

/// "450", "1,250.5", "₹ 99" in paise; null when that is no amount.
int? paiseOf(String text) {
  final t = text.replaceAll(RegExp(r'[₹,\s]'), ''), m = RegExp(r'^(\d{1,8})(?:\.(\d{0,2}))?$').firstMatch(t);
  if (m == null) return null;
  final n = int.parse(m[1]!) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
  return n == 0 ? null : n;
}
