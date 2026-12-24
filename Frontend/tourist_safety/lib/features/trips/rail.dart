// lib/features/trips/rail.dart
//
// A train ticket of the plan as the server works it out (Backend/server/intel/rail): when the chart comes, what cancelling gives back
// and until when. It is kept with the trip, so it also shows without internet.
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import 'trip_plan.dart';

/// Cancelled before [until], [share] percent of the fare comes back, less [flat] rupees a person.
typedef MoneyBack = ({DateTime until, int share, int flat});

@immutable
class RailTicket {
  const RailTicket({this.sms, this.chart, this.lastChart, this.boarding, this.back = const []});

  factory RailTicket.fromJson(Map<String, Object?> j) => RailTicket(
    sms: j['sms'] as String?,
    chart: tripTime(j['chart'] as String?),
    lastChart: tripTime(j['final'] as String?),
    boarding: tripTime(j['boarding'] as String?),
    back: [
      for (final b in (j['back'] as List? ?? const []).whereType<Map>())
        if (tripTime(b['until'] as String?) case final until?)
          (until: until, share: (b['share'] as num?)?.toInt() ?? 0, flat: (b['flat'] as num?)?.toInt() ?? 0),
    ],
  );

  /// What to send to 139; null without a PNR.
  final String? sms;
  final DateTime? chart, lastChart;

  /// Until then the boarding station can be changed.
  final DateTime? boarding;
  final List<MoneyBack> back;

  bool chartMade(DateTime now) => chart != null && !now.isBefore(chart!);
}

/// Something that still works when a ticket does not confirm: a page to book on ([url]) or a question for the chat ([ask]).
@immutable
class RailOption {
  RailOption.of(Map<String, Object?> j)
    : kind = '${j['kind']}',
      icon = '${j['icon']}',
      title = '${j['title']}',
      line = '${j['line']}',
      url = j['url'] as String?,
      ask = j['ask'] as String?;

  final String kind, icon, title, line;
  final String? url, ask;
}

/// Some on the ticket have a place and some wait ("B2 34, WL 3").
bool onlySome(String? seat) => seat != null && RegExp(r'\bWL\b').hasMatch(seat) && RegExp(r'\b(?:[A-Z]{1,2}\d{1,2} \d+|RAC|CNF)\b').hasMatch(seat);

/// The reply of 139 or a copied page, not a plan to import.
bool looksLikeReply(String text) =>
    text.length < 1200 &&
    RegExp(r'\bPNR\b', caseSensitive: false).hasMatch(text) &&
    RegExp(r'\b(?:CNF|RAC|W/?L|CAN|CONFIRMED|WAIT)', caseSensitive: false).hasMatch(text);

/// "today 9:15 am", "tomorrow 8:00 pm", "Thu 8:00 pm", "3 Jan 8:00 pm".
String whenShort(DateTime t, DateTime now, {String between = ' '}) {
  final n = daysBetween(now, t), clock = DateFormat('h:mm a').format(t).toLowerCase();
  final day = switch (n) {
    0 => 'today',
    1 => 'tomorrow',
    -1 => 'yesterday',
    > 1 && < 7 => DateFormat('EEE').format(t),
    _ => DateFormat('d MMM').format(t),
  };
  return '$day$between$clock';
}
