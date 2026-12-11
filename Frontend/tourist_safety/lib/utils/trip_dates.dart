// lib/utils/trip_dates.dart
import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

enum TripPhase {
  undated('No date'),
  upcoming('Upcoming'),
  current('Now'),
  past('Past');

  const TripPhase(this.label);
  final String label;
}

DateTime? _day(Object? v) {
  if (v == null) return null;
  final d = v is DateTime ? v : DateTime.tryParse(v.toString());
  if (d == null) return null;
  return DateUtils.dateOnly(d.isUtc ? d.toLocal() : d);
}

/// Where a destination is in its life: not dated, ahead, happening now, or over.
TripPhase tripPhaseOf(Object? start, Object? end, {DateTime? now}) {
  final s = _day(start);
  if (s == null) return TripPhase.undated;
  final e = _day(end) ?? s;
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  if (today.isBefore(s)) return TripPhase.upcoming;
  if (today.isAfter(e)) return TripPhase.past;
  return TripPhase.current;
}

/// showDateRangePicker that cannot assert: the initial range may lie in the past (editing an old
/// stop), so the first selectable day is widened to include it. Follows the app's light/dark theme.
Future<DateTimeRange?> pickTripDates(
  BuildContext context, {
  DateTimeRange? initial,
  String? helpText,
}) {
  final today = DateUtils.dateOnly(DateTime.now());
  DateTimeRange? init;
  if (initial != null) {
    init = DateTimeRange(start: DateUtils.dateOnly(initial.start), end: DateUtils.dateOnly(initial.end));
  }
  var first = today;
  var last = DateTime(today.year + 5, 12, 31);
  if (init != null) {
    if (init.start.isBefore(first)) first = init.start;
    if (init.end.isAfter(last)) last = init.end;
  }
  return showDateRangePicker(
    context: context,
    firstDate: first,
    lastDate: last,
    initialDateRange: init,
    helpText: helpText,
    builder: (ctx, child) {
      final t = Theme.of(ctx);
      return Theme(
        data: t.copyWith(colorScheme: t.colorScheme.copyWith(primary: AppColors.primary, onPrimary: Colors.white)),
        child: child!,
      );
    },
  );
}

/// The dates to suggest when [city] joins the trip (spec §5.18): a current or future stop in the same city
/// lends its dates; otherwise the trip carries on from the latest end among current and future stops (or
/// today), for 3 days.
DateTimeRange suggestTripDates({
  required List<({String? city, DateTimeRange? dates})> stops,
  String? city,
  DateTime? today,
}) {
  final now = DateUtils.dateOnly(today ?? DateTime.now());
  bool live(DateTimeRange r) => !DateUtils.dateOnly(r.end).isBefore(now);
  final want = city?.trim().toLowerCase();
  if (want != null && want.isNotEmpty) {
    for (final s in stops) {
      final r = s.dates;
      if (r != null && live(r) && s.city?.trim().toLowerCase() == want) {
        return DateTimeRange(start: DateUtils.dateOnly(r.start), end: DateUtils.dateOnly(r.end));
      }
    }
  }
  var start = now;
  for (final s in stops) {
    final r = s.dates;
    if (r == null || !live(r)) continue;
    final end = DateUtils.dateOnly(r.end);
    if (end.isAfter(start)) start = end;
  }
  return DateTimeRange(start: start, end: DateTime(start.year, start.month, start.day + 2));
}

/// Stops by start date (then end date); undated ones last, in the order they were added.
List<T> sortByTripDates<T>(List<T> items, DateTimeRange? Function(T) datesOf) {
  final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])];
  indexed.sort((a, b) {
    final x = datesOf(a.$2), y = datesOf(b.$2);
    if (x == null && y == null) return a.$1.compareTo(b.$1);
    if (x == null) return 1;
    if (y == null) return -1;
    final c = x.start.compareTo(y.start);
    if (c != 0) return c;
    final d = x.end.compareTo(y.end);
    return d != 0 ? d : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// "12 – 14 Jan" (one month), "30 Jan – 2 Feb", with the year when it is not this year.
String formatTripDates(DateTimeRange r, {DateTime? now}) {
  final year = (now ?? DateTime.now()).year;
  String day(DateTime d, {bool month = true}) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return month ? '${d.day} ${months[d.month - 1]}' : '${d.day}';
  }

  final s = r.start, e = r.end;
  final tail = e.year != year ? ' ${e.year}' : '';
  if (DateUtils.isSameDay(s, e)) return '${day(s)}$tail';
  final sameMonth = s.year == e.year && s.month == e.month;
  final head = sameMonth ? day(s, month: false) : '${day(s)}${s.year != e.year ? ' ${s.year}' : ''}';
  return '$head – ${day(e)}$tail';
}

/// How many days a stop lasts ("3 days").
String tripLength(DateTimeRange r) {
  final n = DateUtils.dateOnly(r.end).difference(DateUtils.dateOnly(r.start)).inDays + 1;
  return n == 1 ? '1 day' : '$n days';
}
