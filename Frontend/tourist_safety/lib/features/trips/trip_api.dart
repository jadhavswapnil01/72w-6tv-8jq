import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/location/app_location.dart';
import '../../services/api_service.dart';
import '../../services/database_service.dart';
import '../ai/assistant/chat_v2_api.dart';
import 'rail.dart';
import 'trip_line.dart';
import 'trip_marks.dart';
import 'trip_money.dart';
import 'trip_plan.dart';

/// One of several trips: the plan holds one after the other, and the server cuts them apart and names them after their towns
/// (Backend/server/intel/trips/split.py).
@immutable
class TripBrief {
  const TripBrief({
    required this.id,
    required this.title,
    this.named = false,
    this.closed = false,
    this.from,
    this.to,
    this.items = const {},
    this.visits = 0,
    this.done = 0,
    this.skipped = 0,
  });

  factory TripBrief.fromJson(Map<String, Object?> j) => TripBrief(
    id: '${j['id']}',
    title: '${j['title'] ?? 'Your trip'}',
    named: j['named'] == true,
    closed: j['state'] == 'closed',
    from: tripDay(j['from'] as String?),
    to: tripDay(j['to'] as String?),
    items: {for (final i in (j['items'] as List? ?? const [])) '$i'},
    visits: (j['visits'] as num?)?.toInt() ?? 0,
    done: (j['done'] as num?)?.toInt() ?? 0,
    skipped: (j['skipped'] as num?)?.toInt() ?? 0,
  );

  final String id, title;

  /// They gave it this name.
  final bool named;

  /// It is over and no longer on the plan.
  final bool closed;
  final DateTime? from, to;
  final Set<String> items;
  final int visits, done, skipped;

  int get days => from == null ? 0 : daysBetween(from!, to ?? from!) + 1;
  bool isOn(DateTime day) => !closed && from != null && !day.isBefore(from!) && !day.isAfter(to ?? from!);
}

/// The trip as the server sees it: the plan, the numbers at the top, and the suggestions.
@immutable
class TripView {
  const TripView({
    required this.plan,
    this.summary = const {},
    this.suggestions = const [],
    this.tipsPending = false,
    this.missing = const [],
    this.rail = const {},
    this.trips = const [],
    this.keptAt,
  });

  factory TripView.fromJson(Map<String, Object?> j, {DateTime? keptAt}) => TripView(
    plan: TripPlan.fromJson(((j['plan'] as Map?) ?? const {}).cast<String, Object?>()),
    summary: ((j['summary'] as Map?) ?? const {}).cast<String, Object?>(),
    suggestions: [
      for (final s in (j['suggestions'] as List? ?? const []).whereType<Map>())
        TripSuggestion.fromJson(s.cast<String, Object?>()),
    ],
    tipsPending: j['tips_pending'] == true,
    missing: [for (final m in (j['missing'] as List? ?? const [])) '$m'],
    rail: {
      for (final MapEntry(:key, :value) in (j['rail'] as Map? ?? const {}).entries)
        if (value is Map) '$key': RailTicket.fromJson(value.cast<String, Object?>()),
    },
    trips: [for (final t in (j['trips'] as List? ?? const []).whereType<Map>()) TripBrief.fromJson(t.cast<String, Object?>())],
    keptAt: keptAt,
  );

  final TripPlan plan;
  final Map<String, Object?> summary;
  final List<TripSuggestion> suggestions;
  final bool tipsPending;

  /// Names that could not be put on the map.
  final List<String> missing;

  /// Train tickets ahead, by item.
  final Map<String, RailTicket> rail;

  /// The trips the plan holds, in their order.
  final List<TripBrief> trips;

  /// Set when this is the copy kept on the phone (no network).
  final DateTime? keptAt;

  TripView withPlan(TripPlan to) =>
      TripView(plan: to, summary: summary, suggestions: suggestions, tipsPending: tipsPending, missing: missing, rail: rail, trips: trips, keptAt: keptAt);

  /// The trip [day] is about: the one they are on, one that ended the day before, the next one, else the last.
  TripBrief? tripOn(DateTime day) =>
      trips.where((t) => t.isOn(day)).firstOrNull ??
      trips.where((t) => t.to != null && daysBetween(t.to!, day) == 1).firstOrNull ??
      trips.where((t) => t.from?.isAfter(day) ?? false).firstOrNull ??
      trips.lastOrNull;

  /// What is on [trip]. What no trip has yet (just added) belongs to the one that is looked at.
  List<TripItem> itemsOf(TripBrief? trip) {
    if (trip == null || trips.length < 2) return plan.items;
    final others = {for (final t in trips) if (t.id != trip.id) ...t.items};
    return [for (final i in plan.items) if (!others.contains(i.id)) i];
  }

  List<TripSuggestion> forItem(String id) => [for (final s in suggestions) if (s.item == id) s];
}

/// Something the plan still lacks, asked in the quickest form that fits: yes or no, one of a few choices, or a
/// longer answer that can be typed, spoken or sent as a photo or a file.
@immutable
class TripQuestion {
  const TripQuestion({required this.id, required this.text, this.kind = 'text', this.options = const [], this.hint});

  factory TripQuestion.fromJson(Map<String, Object?> j) {
    final options = [for (final o in (j['options'] as List? ?? const [])) '$o'];
    final kind = '${j['kind'] ?? ''}';
    return TripQuestion(
      id: '${j['id'] ?? j['text'] ?? ''}',
      text: '${j['text'] ?? ''}',
      kind: kind == 'yes_no' || kind == 'text' || kind == 'choice' ? kind : (options.isEmpty ? 'text' : 'choice'),
      options: options,
      hint: j['hint'] as String?,
    );
  }

  final String id;
  final String text;

  /// yes_no, choice or text.
  final String kind;
  final List<String> options;
  final String? hint;
}

/// What keeping a changed plan would do: one row per item, and the suggestions it would get.
@immutable
class TripPreview {
  const TripPreview({
    required this.plan,
    required this.baseRev,
    required this.changes,
    this.suggestions = const [],
    this.questions = const [],
    this.missing = const [],
    this.heard = const [],
  });

  factory TripPreview.fromJson(Map<String, Object?> j) => TripPreview(
    plan: TripPlan.fromJson(((j['plan'] as Map?) ?? const {}).cast<String, Object?>()),
    baseRev: (j['base_rev'] as num?)?.toInt() ?? 0,
    changes: [
      for (final c in (j['changes'] as List? ?? const []).whereType<Map>()) TripChange.fromJson(c.cast<String, Object?>()),
    ],
    suggestions: [
      for (final s in (j['suggestions'] as List? ?? const []).whereType<Map>())
        TripSuggestion.fromJson(s.cast<String, Object?>()),
    ],
    questions: [
      for (final q in (j['questions'] as List? ?? const []).whereType<Map>())
        TripQuestion.fromJson(q.cast<String, Object?>()),
    ],
    missing: [for (final m in (j['missing'] as List? ?? const [])) '$m'],
    heard: [for (final h in (j['heard'] as List? ?? const [])) '$h'],
  );

  final TripPlan plan;
  final int baseRev;
  final List<TripChange> changes;
  final List<TripSuggestion> suggestions;
  final List<TripQuestion> questions;
  final List<String> missing;

  /// What was said in a voice note, sentence by sentence: they see whether it was understood.
  final List<String> heard;

  List<TripChange> get real => [for (final c in changes) if (c.op != 'same') c];

  TripPreview withSuggestions(List<TripSuggestion> s) =>
      TripPreview(plan: plan, baseRev: baseRev, changes: changes, suggestions: s, questions: questions, missing: missing, heard: heard);
}

/// A file the traveller shares for an import.
@immutable
class TripInput {
  const TripInput({required this.path, required this.mime, required this.name, this.kind = 'file'});

  final String path;
  final String mime;
  final String name;

  /// photo, file, voice.
  final String kind;
}

class TripConflict implements Exception {
  const TripConflict();
}

/// Trips v2 on the server (`/v2/trip`), with the last answer kept on the phone for offline reading.
class TripApi {
  TripApi._();

  static final instance = TripApi._();
  static const _key = 'trip_view_v2';

  /// Bumped after every save, so Home, the map and the trip screen redraw.
  final changed = ValueNotifier<int>(0);

  /// The plan with a change that is on its way to the server: the page draws it at once. Null again when it is kept, or could not be.
  final ahead = ValueNotifier<TripPlan?>(null);

  final _api = ApiService();
  final _chat = ChatV2Api.instance;

  /// [asNow]: without the day it is from, for a page that only draws anew what changed on this phone.
  Future<TripView?> kept({bool asNow = false}) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return null;
      final j = (jsonDecode(raw) as Map).cast<String, Object?>();
      return TripView.fromJson(j, keptAt: asNow ? null : DateTime.tryParse('${j['kept_at']}'));
    } catch (_) {
      return null;
    }
  }

  Future<void> _keep(Object? j) async {
    if (j is! Map) return;
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode({...j, 'money': null, 'kept_at': DateTime.now().toIso8601String()}),
    );
    unawaited(TripLineSync.instance.refresh()); // the always-on notification's next step
  }

  /// Keeps what the server sent, with the marks it does not have yet.
  Future<TripView> _take(Object? sent) async {
    if (sent is Map) await TripMoney.instance.take(sent['money']);
    final j = await TripMarks.instance.onto(sent);
    await _keep(j);
    return TripView.fromJson((j as Map).cast<String, Object?>());
  }

  /// A mark was just set and the kept trip has it: whoever asks now because of that gets this one, without another call.
  DateTime? _marked;
  bool _reached = false;

  Future<TripView> get() async {
    if (_marked case final t? when DateTime.now().difference(t) < const Duration(seconds: 3)) {
      if (await kept(asNow: true) case final v?) return v;
    }
    try {
      final had = (await kept())?.plan.items.length ?? 0;
      // Trips that are over leave the plan; they stay under "Your trips".
      final v = await _take(await _chat.send('GET', '/v2/trip', query: const {'trips': 'true'}));
      _reached = true;
      if (v.plan.items.length < had) unawaited(_syncStops());
      return v;
    } catch (_) {
      _reached = false;
      rethrow;
    }
  }

  /// The server's answer to a mark: the whole trip.
  Future<void> marked(Object? trip) async {
    await _take(trip);
    _marked = DateTime.now();
    changed.value++;
  }

  /// The marks changed on this phone: every screen draws the kept trip with them.
  Future<void> redraw() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw != null) {
      await prefs.setString(_key, jsonEncode(await TripMarks.instance.onto(jsonDecode(raw))));
      unawaited(TripLineSync.instance.refresh());
      if (_reached) _marked = DateTime.now();
    }
    changed.value++;
  }

  /// Keeps [plan] (edited from [rev]). Throws [TripConflict] when the trip changed meanwhile.
  Future<TripView> save(TripPlan plan, {required int rev, bool force = false}) async {
    try {
      final j = await _chat.send('PUT', '/v2/trip', body: {'rev': rev, 'plan': plan.toJson(), 'force': force});
      final view = await _take(j);
      _marked = DateTime.now(); // it is the newest there is: nobody has to ask for it again
      changed.value++;
      unawaited(_syncStops()); // the stops of the profile follow; nobody has to wait for them
      return view;
    } on ChatV2Exception catch (e) {
      if (e.message.contains('changed on another device')) throw const TripConflict();
      rethrow;
    }
  }

  /// Every trip: what is on and to come, then those that are over, the newest first.
  Future<List<TripBrief>> trips() async {
    final j = (await _chat.send('GET', '/v2/trips') as Map).cast<String, Object?>();
    await TripMoney.instance.take(j['money']);
    return [for (final t in (j['trips'] as List? ?? const []).whereType<Map>()) TripBrief.fromJson(t.cast<String, Object?>())];
  }

  /// A trip that is over, to look at.
  Future<TripView> past(String trip) async {
    final j = (await _chat.send('GET', '/v2/trips/$trip') as Map).cast<String, Object?>();
    await TripMoney.instance.take(j['money']);
    return TripView.fromJson(j);
  }

  /// Without a [title] it is named after its towns again.
  Future<void> nameTrip(String trip, String? title) async => _moved(await _chat.send('PUT', '/v2/trips/$trip', body: {'title': title}));

  /// It is over: off the plan, and to be found under "Your trips". [openTrip] takes that back.
  Future<void> closeTrip(String trip) async => _moved(await _chat.send('POST', '/v2/trips/$trip/close'));
  Future<void> openTrip(String trip) async => _moved(await _chat.send('POST', '/v2/trips/$trip/open'));

  /// A trip that is over goes for good.
  Future<void> dropTrip(String trip) async {
    await _chat.send('DELETE', '/v2/trips/$trip');
    await TripMoney.instance.forget(trip);
  }

  Future<void> _moved(Object? view) async {
    await _take(view);
    _marked = DateTime.now();
    unawaited(_syncStops());
    changed.value++;
  }

  Future<TripPreview> preview(TripPlan plan) async {
    final j = await _chat.send('POST', '/v2/trip/preview', body: {'plan': plan.toJson()});
    return TripPreview.fromJson((j as Map).cast<String, Object?>());
  }

  /// Whether the ticket [item] can be looked up, and what still works today when it does not confirm.
  Future<RailWays> rail(String item) async {
    final j = (await _chat.send('GET', '/v2/trip/rail/$item') as Map).cast<String, Object?>();
    return (
      canAsk: j['can_ask'] == true,
      options: [for (final o in (j['options'] as List? ?? const []).whereType<Map>()) RailOption.of(o.cast<String, Object?>())],
    );
  }

  /// What became of a ticket: read from [text] (the reply of 139), else looked up. The trip holds it afterwards.
  Future<RailFound> railCheck({String? item, String? text, String? pnr}) async {
    final j = (await _chat.send('POST', '/v2/trip/rail/check', body: {'item': ?item, 'text': ?text, 'pnr': ?pnr}) as Map).cast<String, Object?>();
    final view = await _take(j['trip']);
    changed.value++;
    return (item: '${j['item']}', state: j['state'] as String?, view: view);
  }

  /// A typed name as a place on the map, or null.
  Future<TripSpot?> resolve(String name, {String? city, String? code, String role = 'visit'}) async {
    try {
      final j = await _chat.send(
        'POST',
        '/v2/trip/resolve',
        body: {'name': name, 'city': ?city, 'code': ?code, 'role': role},
      );
      final s = (j as Map?)?['spot'];
      return s is Map ? TripSpot.fromJson(s.cast<String, Object?>()) : null;
    } on ChatV2Exception {
      return null;
    }
  }

  /// Where the phone is, if the traveller has already allowed location: it lets "from here" and "where I am
  /// staying" in what they share mean something. Never asks for the permission itself.
  Future<({double lat, double lng})?> _where() async {
    final p = await AppLocation.current(LocationNeed.approximate, timeout: const Duration(seconds: 4));
    return p == null ? null : (lat: p.lat, lng: p.lon);
  }

  /// Sends tickets, photos, voice notes and text to be read together (in parts, if there is a lot), with where
  /// the phone is. Returns the job to poll.
  Future<String> startImport({List<TripInput> files = const [], String? text}) =>
      _sendImport('/v2/trip/import', files: files, text: text);

  /// The traveller's answers to a finished import's questions (question id -> answer), plus anything they add.
  /// The server reads them against that import's draft. Returns the new job to poll.
  Future<String> answerImport(
    String job, {
    required Map<String, String> answers,
    List<TripInput> files = const [],
    String? text,
  }) => _sendImport('/v2/trip/import/$job/answer', files: files, text: text, answers: answers);

  Future<String> _sendImport(
    String path, {
    List<TripInput> files = const [],
    String? text,
    Map<String, String>? answers,
  }) async {
    final base = _api.baseUrl.replaceFirst(RegExp(r'/api/?$'), '').replaceFirst(RegExp(r'/$'), '');
    final req = http.MultipartRequest('POST', Uri.parse('$base$path'))
      ..headers.addAll(await _api.getHeaders(includeAuth: true));
    req.headers.remove('Content-Type');
    if (text != null && text.trim().isNotEmpty) req.fields['text'] = text.trim();
    if (answers != null) req.fields['answers'] = jsonEncode(answers);
    final at = await _where();
    if (at != null) {
      req.fields['lat'] = at.lat.toStringAsFixed(5);
      req.fields['lng'] = at.lng.toStringAsFixed(5);
    }
    for (final f in files) {
      final parts = f.mime.split('/');
      req.files.add(
        await http.MultipartFile.fromPath(
          'files',
          f.path,
          filename: f.name,
          contentType: parts.length == 2 ? MediaType(parts[0], parts[1]) : null,
        ),
      );
    }
    final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 90)));
    final body = res.body.isEmpty ? null : jsonDecode(res.body);
    if (res.statusCode >= 400) {
      final detail = body is Map && body['detail'] is String ? body['detail'] as String : null;
      throw ChatV2Exception(
        detail ??
            (res.statusCode == 503
                ? 'Trip import needs the new Saarthi server, which is not running yet.'
                : 'Saarthi could not take these (${res.statusCode}).'),
      );
    }
    return '${(body as Map)['job']}';
  }

  /// The import's state: running (with a step), done (with a preview) or failed (with a message).
  Future<ImportStatus>
  importStatus(
    String job,
  ) async {
    final j = (await _chat.send('GET', '/v2/trip/import/$job') as Map).cast<String, Object?>();
    final r = (j['result'] as Map?)?.cast<String, Object?>();
    return (
      status: '${j['status']}',
      step: j['step'] as String?,
      found: (j['found'] as num?)?.toInt() ?? 0,
      preview: r == null ? null : TripPreview.fromJson({...r, 'base_rev': r['base_rev']}),
      error: j['error'] as String?,
      nothing: r?['nothing'] == true,
      unread: (r?['unread'] as List?)?.length ?? 0,
      detail: j['detail'] as String?,
      flow: j['flow_id'] as String?,
    );
  }

  /// The roads between places: one entry per leg asked, in order, each with the line to draw ([lat, lng] points),
  /// metres, seconds and the mode used. A leg too far to drive has no line.
  Future<List<Map<String, Object?>>> roadLegs(List<Map<String, Object?>> legs) async {
    final j = (await _chat.send('POST', '/v2/trip/roads', body: {'legs': legs}) as Map).cast<String, Object?>();
    return [for (final l in (j['legs'] as List? ?? const []).whereType<Map>()) l.cast<String, Object?>()];
  }

  /// The phone's stop list (Home, the map, alerts) as the server now draws it from the plan.
  Future<void> _syncStops() async {
    try {
      final res = await _api.getItineraryDestinations();
      if (res['success'] != true) return;
      final db = DatabaseService();
      final user = await db.getUserProfile();
      if (user?.id == null) return;
      await db.replaceDestinations(user!.id!, List<Map<String, dynamic>>.from(res['destinations'] ?? const []));
      DatabaseService.profileChanges.value++;
    } catch (e) {
      debugPrint('[trip] stops not synced: $e');
    }
  }
}

typedef RailWays = ({bool canAsk, List<RailOption> options});

/// [state]: confirmed, rac, waitlist, partly, cancelled; null when only the PNR was kept.
typedef RailFound = ({String item, String? state, TripView view});

/// An import's state: running (with a step, and what it is doing now), done (with a preview) or failed.
typedef ImportStatus = ({
  String status,
  String? step,
  int found,
  TripPreview? preview,
  String? error,
  bool nothing,
  int unread,
  String? detail,

  /// How Saarthi read it (its number on the server): goes along with a thumb.
  String? flow,
});

/// The MIME type for a picked file, from its name.
String mimeFor(String path) {
  final p = path.toLowerCase();
  if (p.endsWith('.pdf')) return 'application/pdf';
  if (p.endsWith('.png')) return 'image/png';
  if (p.endsWith('.webp')) return 'image/webp';
  if (p.endsWith('.heic')) return 'image/heic';
  if (p.endsWith('.heif')) return 'image/heif';
  if (p.endsWith('.jpg') || p.endsWith('.jpeg')) return 'image/jpeg';
  if (p.endsWith('.wav')) return 'audio/wav';
  if (p.endsWith('.m4a') || p.endsWith('.aac')) return 'audio/aac';
  if (p.endsWith('.mp3')) return 'audio/mp3';
  if (p.endsWith('.ogg') || p.endsWith('.opus')) return 'audio/ogg';
  if (p.endsWith('.txt') || p.endsWith('.ics') || p.endsWith('.eml')) return 'text/plain';
  return 'application/octet-stream';
}

bool canImport(String path) => mimeFor(path) != 'application/octet-stream' && File(path).existsSync();
