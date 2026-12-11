import 'package:intl/intl.dart';

import '../data/chat_models.dart';
import 'widgets/voice_bubble.dart' show voiceClock;

/// One line for the conversation list and notifications.
String previewOf(ChatMessage m, {required String meId, required bool group}) {
  final p = previewParts(m, meId: meId, group: group);
  return p.who == null ? p.text : '${p.who}: ${p.text}';
}

/// The last message for the list: who said it (null when it goes without saying: a direct
/// chat's other person, a note) and what.
({String? who, String text}) previewParts(
  ChatMessage m, {
  required String meId,
  required bool group,
}) {
  final text = switch (m.kind) {
    ChatKind.voice =>
      'Voice message (${voiceClock(Duration(milliseconds: m.durationMs ?? 0))})',
    _ => (m.body ?? '').replaceAll(RegExp(r'\s+'), ' ').trim(),
  };
  final who = switch (m.kind) {
    ChatKind.system => null,
    ChatKind.ai => 'Saarthi',
    _ when m.senderId == meId => 'You',
    _ when group => m.senderName ?? 'Someone',
    _ => null,
  };
  return (who: who, text: text);
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

int _daysAgo(int ms, DateTime now) =>
    _day(
      now,
    ).difference(_day(DateTime.fromMillisecondsSinceEpoch(ms))).inHours ~/
    24;

/// The time beside a conversation in the list.
DateFormat _clock(bool use24h) => use24h ? DateFormat.Hm() : DateFormat.jm();

/// The time beside a conversation in the list. [use24h]: pass `MediaQuery.alwaysUse24HourFormatOf(context)`.
String listTime(int ms, DateTime now, {bool use24h = true}) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  final ago = _daysAgo(ms, now);
  if (ago <= 0) return _clock(use24h).format(t);
  if (ago == 1) return 'Yesterday';
  if (ago < 7) return DateFormat('EEE').format(t);
  return t.year == now.year
      ? DateFormat('d MMM').format(t)
      : DateFormat('d MMM y').format(t);
}

/// The separator above a day's messages in a conversation.
String dayHeader(int ms, DateTime now) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  final ago = _daysAgo(ms, now);
  if (ago <= 0) return 'Today';
  if (ago == 1) return 'Yesterday';
  if (ago < 7) return DateFormat('EEEE').format(t);
  return DateFormat('d MMMM y').format(t);
}

/// The time under a message.
String messageTime(int ms, {bool use24h = true}) =>
    _clock(use24h).format(DateTime.fromMillisecondsSinceEpoch(ms));

/// Where [query] appears in [text], ignoring case: (start, end) pairs in order, never overlapping.
List<(int, int)> matchRanges(String text, String query) {
  final q = query.trim();
  if (q.isEmpty) return const [];
  // Lower case keeps the positions unless a letter changes length (rare); then match as typed.
  final lower = text.toLowerCase();
  final same = lower.length == text.length;
  final hay = same ? lower : text;
  final needle = same ? q.toLowerCase() : q;
  final out = <(int, int)>[];
  for (
    var i = hay.indexOf(needle);
    i >= 0;
    i = hay.indexOf(needle, i + needle.length)
  ) {
    out.add((i, i + needle.length));
  }
  return out;
}

/// [text] shown from a little before the first match when the match is further in than [lead]
/// characters, starting at a word, so a long message's match is in view on one or two lines.
String snippetAround(String text, String query, {int lead = 24}) {
  final hits = matchRanges(text, query);
  if (hits.isEmpty || hits.first.$1 <= lead) return text;
  final at = hits.first.$1;
  var start = at - lead;
  final space = text.indexOf(' ', start);
  if (space >= 0 && space < at) start = space + 1;
  return '…${text.substring(start)}';
}
