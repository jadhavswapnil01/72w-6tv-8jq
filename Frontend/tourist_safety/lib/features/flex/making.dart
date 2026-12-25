// lib/features/flex/making.dart
//
// What Saarthi makes of a wish from the chat. It goes on while they use the app for something else, and says when it is ready.
import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';

import '../../app/routes.dart';
import '../../core/notifications/app_event.dart';
import '../../core/notifications/app_events.dart';
import '../../core/push/push_channels.dart';
import '../../core/session/session_manager.dart';
import 'maker.dart';
import 'maker_scope.dart';
import 'wish.dart';

class Making extends ChangeNotifier {
  Making._() {
    SessionManager.instance.onWipe('what is being made', _drop);
  }

  static final instance = Making._();
  static const _tag = 'flex.ready';

  MakerArgs? args;
  Maker? maker;

  /// How full the battery is when that matters: low, and not charging.
  int? battery;

  /// How many pages show it right now.
  int _open = 0;
  bool _told = false;
  DateTime? _ready;

  Wish? get wish => args?.wish;

  /// Whether this is the wish that is being made, or was just made. Later there may be new photos: then it is looked at again.
  bool about(Wish w) =>
      maker != null && w.id.isNotEmpty && wish?.id == w.id && (_ready == null || DateTime.now().difference(_ready!) < const Duration(minutes: 30));

  /// Starts, or goes on with the one that is running when it is the same wish.
  Maker begin(MakerArgs a) {
    final now = maker;
    if (now != null && about(a.wish!) && wish!.pace == a.wish!.pace && now.stage != MakerStage.asking) return now;
    _drop();
    args = a;
    _told = false;
    _ready = null;
    battery = null;
    final m = maker = Maker.of(a.scopes[a.at].telling, a.wish!)..addListener(_on);
    unawaited(m.start());
    if (a.wish!.pace == Pace.best) unawaited(_power());
    // Only after the page that asked is built.
    scheduleMicrotask(notifyListeners);
    return m;
  }

  void opened(Maker m) {
    if (!identical(m, maker)) return;
    _open++;
    unawaited(AppEvents.instance.withdraw(_tag));
  }

  /// The page is gone; what was found stays.
  void left(Maker m) {
    if (!identical(m, maker)) return;
    if (--_open <= 0) {
      _open = 0;
      m.rest();
    }
  }

  void _on() {
    final m = maker, w = wish;
    if (m == null || w == null) return;
    if (m.stage == MakerStage.ready && !_told) {
      _told = true;
      _ready = DateTime.now();
      if (w.pace != Pace.now && (_open == 0 || !AppEvents.instance.inForeground)) {
        unawaited(
          AppEvents.instance.emit(
            AppEvent(
              id: _tag,
              kind: AppEventKind.assistant,
              channelId: PushChannels.assistant,
              title: switch (w.kind) {
                'film' => 'Your film is ready',
                'post' => 'Your post is ready',
                _ => 'Your story is ready',
              },
              body: w.label,
              severity: AppEventSeverity.success,
              // Its page is still open underneath: a tap only brings the app back.
              route: _open == 0 ? Routes.flexMaking : null,
            ),
          ),
        );
      }
    }
    notifyListeners();
  }

  Future<void> _power() async {
    try {
      final b = Battery(), state = await b.batteryState;
      if (state == BatteryState.charging || state == BatteryState.full) return;
      final n = await b.batteryLevel;
      if (n >= 20) return;
      battery = n;
      notifyListeners();
    } catch (e) {
      debugPrint('[flex] battery: $e');
    }
  }

  void _drop() {
    final old = maker, shown = _open > 0;
    maker = null;
    args = null;
    _open = 0;
    old?.removeListener(_on);
    // A page that still shows it lets go of it itself.
    if (!shown) old?.dispose();
  }
}
