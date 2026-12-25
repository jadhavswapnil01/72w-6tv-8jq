// lib/features/feedback/thumbs.dart
//
// What the traveller thinks of the smart things in the app: a thumb up or down, sometimes with a reason. Kept on the
// phone (so a thumb still shows when they come back) and sent to the server once, also when there is no internet yet.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show IconData;
import 'package:iconsax/iconsax.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/pending_ops_service.dart';
import '../ai/assistant/chat_v2_api.dart';

/// One tap on what was wrong.
@immutable
class Reason {
  const Reason(this.id, this.label, this.icon, [this.thanks]);

  final String id;
  final String label;
  final IconData icon;

  /// What happens because of it, where something does at once.
  final String? thanks;
}

/// Where a thumb can stand, with the reasons that fit there.
enum SmartPlace {
  answer('answer', [
    Reason('wrong', 'Not right', Iconsax.close_circle),
    Reason('not_asked', 'Not what I asked', Iconsax.message_question),
    Reason('wrong_place', 'Wrong place', Iconsax.location_cross),
    Reason('old', 'Out of date', Iconsax.clock),
    Reason('too_long', 'Too long', Iconsax.textalign_justifyleft),
    Reason('too_short', 'Too little', Iconsax.minus_cirlce),
  ]),
  near('near', [
    Reason('wrong_place', 'Not near me', Iconsax.location_cross),
    Reason('closed', 'Already closed', Iconsax.clock),
    Reason('not_there', 'Not there any more', Iconsax.shop_remove),
    Reason('not_my_kind', 'Not my kind', Iconsax.heart_slash),
    Reason('missing', 'A closer one is missing', Iconsax.search_status),
  ]),
  zone('zone', [
    Reason('not_for_me', 'Not for me', Iconsax.eye_slash, 'You will get fewer alerts like this.'),
    Reason('too_strict', 'Too careful', Iconsax.shield_slash, 'You will get fewer alerts like this.'),
    Reason('not_true', 'Not true', Iconsax.close_circle, 'Saarthi checks this report again.'),
    Reason('over', 'Over by now', Iconsax.clock, 'Saarthi checks this report again.'),
    Reason('wrong_place', 'Wrong place', Iconsax.location_cross, 'Saarthi checks this report again.'),
  ]),
  score('score', [
    Reason('safer', 'It is safer here', Iconsax.shield_tick),
    Reason('riskier', 'It is riskier here', Iconsax.shield_cross),
    Reason('wrong_place', 'I am not there', Iconsax.location_cross),
    Reason('unclear', 'Not clear why', Iconsax.message_question),
  ]),
  now('now', [
    Reason('not_useful', 'Not useful', Iconsax.eye_slash),
    Reason('knew', 'I knew that', Iconsax.tick_circle),
    Reason('wrong', 'Not right', Iconsax.close_circle),
    Reason('old', 'Too late', Iconsax.clock),
  ]),
  guide('guide', [
    Reason('wrong', 'Not right', Iconsax.close_circle),
    Reason('old', 'Out of date', Iconsax.clock),
    Reason('missing', 'Something is missing', Iconsax.search_status),
    Reason('too_long', 'Too long', Iconsax.textalign_justifyleft),
    Reason('not_my_kind', 'Not my kind', Iconsax.heart_slash),
  ]),
  directions('directions', [
    Reason('slow', 'There is a faster way', Iconsax.timer_1),
    Reason('unsafe', 'Did not feel safe', Iconsax.shield_cross),
    Reason('blocked', 'Road was closed', Iconsax.forbidden_2),
    Reason('wrong_place', 'Wrong end point', Iconsax.location_cross),
    Reason('wrong_time', 'Took much longer', Iconsax.clock),
  ]),
  trip('import', [
    Reason('missing', 'Something is missing', Iconsax.search_status),
    Reason('wrong_time', 'Wrong day or time', Iconsax.calendar_remove),
    Reason('wrong_place', 'Wrong place', Iconsax.location_cross),
    Reason('twice', 'Something is there twice', Iconsax.copy),
    Reason('not_mine', 'Not part of my trip', Iconsax.close_circle),
    Reason('questions', 'Needless questions', Iconsax.message_question),
  ]),
  question('question', [
    Reason('wrong', 'Not right', Iconsax.close_circle),
    Reason('knew', 'I had said it already', Iconsax.tick_circle),
    Reason('old', 'Asked too late', Iconsax.clock),
    Reason('not_useful', 'Not needed', Iconsax.eye_slash),
  ]),
  replan('replan', [
    Reason('too_much', 'Too tight', Iconsax.timer_1),
    Reason('wrong_time', 'Times do not work', Iconsax.clock),
    Reason('missing', 'Left out the wrong one', Iconsax.search_status),
    Reason('closed', 'Closed at that time', Iconsax.shop_remove),
  ]),
  plan('plan', [
    Reason('too_much', 'Too much for a day', Iconsax.timer_1),
    Reason('far', 'Too far apart', Iconsax.location_cross),
    Reason('closed', 'Something is closed', Iconsax.shop_remove),
    Reason('missing', 'The best is missing', Iconsax.search_status),
    Reason('not_my_kind', 'Not my kind', Iconsax.heart_slash),
  ]),
  photoIdea('photo_idea', [
    Reason('not_there', 'Not possible there', Iconsax.location_cross),
    Reason('not_allowed', 'Not allowed there', Iconsax.forbidden_2),
    Reason('wrong_time', 'The light was different', Iconsax.sun_1),
    Reason('not_my_kind', 'Not my kind', Iconsax.heart_slash),
  ]),
  flex('flex', [
    Reason('wrong_photos', 'Wrong photos', Iconsax.gallery_slash),
    Reason('wrong', 'Something is not true', Iconsax.close_circle),
    Reason('not_my_kind', 'Not my style', Iconsax.heart_slash),
    Reason('slow', 'Took too long', Iconsax.timer_1),
  ]);

  const SmartPlace(this.id, this.reasons);

  final String id;
  final List<Reason> reasons;
}

@immutable
class Said {
  const Said({required this.up, this.reason});

  final bool up;
  final String? reason;
}

class Thumbs {
  Thumbs._();

  static final instance = Thumbs._();

  static const _kept = 'feedback.given', _told = 'feedback.told', _op = 'feedback';

  /// How many thumbs the phone remembers; the oldest go first.
  static const _most = 300;

  /// What was said, by [idOf]. Fills once [load] is done.
  final given = ValueNotifier<Map<String, Said>>(const {});
  Future<void>? _loading;

  /// The traveller has read once what a thumb takes along.
  bool get explained => _explained;
  bool _explained = false;

  /// The one id a thumb has, here and on the server: a changed mind, or the same thing seen on another screen, stays
  /// one thumb.
  static String idOf(SmartPlace place, String subject) {
    final id = '${place.id}-$subject';
    if (id.length <= 48 && !id.contains(_odd)) return id;
    var h = 0x811c9dc5; // a long subject, or one with spaces: its start and a number for all of it
    for (final c in subject.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    final start = id.replaceAll(_odd, '-');
    return '${start.substring(0, start.length.clamp(0, 39))}-${h.toRadixString(16)}';
  }

  static final _odd = RegExp(r'[^A-Za-z0-9_.:-]');

  /// Called at start, so thumbs from an earlier run without internet go out as well.
  static void register() => PendingOps.instance.register(_op, (op) async {
    await ChatV2Api.instance.send('POST', '/v2/feedback', body: op.payload);
    return OpResult.done;
  });

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _explained = prefs.getBool(_told) ?? false;
      final j = jsonDecode(prefs.getString(_kept) ?? '{}') as Map;
      given.value = {
        for (final MapEntry(:key, :value) in j.entries)
          if (value case [final bool up, final String? reason]) '$key': Said(up: up, reason: reason),
        ...given.value,
      };
    } catch (e) {
      debugPrint('[feedback] nothing kept: $e');
    }
  }

  Future<void> explain() async {
    if (_explained) return;
    _explained = true;
    try {
      await (await SharedPreferences.getInstance()).setBool(_told, true);
    } catch (e) {
      debugPrint('[feedback] $e');
    }
  }

  /// Keeps and sends one thumb.
  Future<void> give(
    SmartPlace place,
    String subject, {
    required bool up,
    String? reason,
    String? text,
    String? about,
    String? flowId,
    Map<String, Object?>? shown,
  }) async {
    await load();
    final id = idOf(place, subject);
    final all = {...given.value}
      ..remove(id)
      ..[id] = Said(up: up, reason: reason);
    while (all.length > _most) {
      all.remove(all.keys.first);
    }
    given.value = all;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kept, jsonEncode({for (final e in all.entries) e.key: [e.value.up, e.value.reason]}));
      await PendingOps.instance.enqueue(
        _op,
        key: id,
        payload: {
          'id': id,
          'place': place.id,
          'up': up,
          'reason': reason,
          'text': ?text,
          'about': ?about,
          'flow_id': ?flowId,
          'shown': ?_short(shown),
        },
      );
    } catch (e) {
      debugPrint('[feedback] not sent: $e');
    }
  }

  /// The server takes 20,000 letters of what was shown: long texts are cut.
  static Map<String, Object?>? _short(Map<String, Object?>? shown) => shown?.map(
    (k, v) => MapEntry(k, v is String && v.length > 4000 ? v.substring(0, 4000) : v),
  );

  /// Sign-out: the next person starts without them.
  Future<void> clear() async {
    given.value = const {};
    _explained = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kept);
    await prefs.remove(_told);
  }
}
