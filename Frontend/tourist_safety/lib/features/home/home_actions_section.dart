import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../core/device/bluetooth.dart' as bt;
import '../chat/chat_service.dart';
import '../chat/data/chat_models.dart';
import '../chat/ui/chat_view.dart';
import '../chat/ui/messages_section.dart';
import '../emergency/emergency_numbers.dart';
import '../guardian/guardian_providers.dart';
import '../sos/sos_controller.dart';
import 'home_alerts.dart';
import 'quick_actions.dart';
import 'smart_actions.dart';

/// Where Home hears about what may need the user, so it can be tested without a phone.
class HomeSignalSources {
  const HomeSignalSources({
    required this.sos,
    required this.meshLoad,
    required this.meshUpdates,
    required this.chat,
    required this.locationOn,
    required this.locationChanges,
    required this.bluetoothOn,
  });

  final ValueListenable<SosState> sos;
  final Future<MeshInfo> Function() meshLoad;
  final Stream<MeshInfo> meshUpdates;
  final ValueListenable<ChatView?> chat;
  final Future<bool> Function() locationOn;
  final Stream<bool> locationChanges;

  /// Read again whenever the app comes back to the front (no event says it changed).
  final Future<bool> Function() bluetoothOn;

  static final device = HomeSignalSources(
    sos: SosController.instance,
    meshLoad: SaarthiCore.getMeshState,
    meshUpdates: SaarthiCore.events.where((e) => e.mesh != null).map((e) => e.mesh!),
    chat: ChatService.instance.current,
    locationOn: Geolocator.isLocationServiceEnabled,
    locationChanges: Geolocator.getServiceStatusStream().map((s) => s == ServiceStatus.enabled),
    bluetoothOn: bt.bluetoothOn,
  );
}

/// Home's quick actions, rebuilt whenever something that needs the user changes.
class HomeActionsSection extends ConsumerStatefulWidget {
  const HomeActionsSection({
    super.key,
    required this.alerts,
    required this.onAction,
    this.sources,
    this.tripToday = false,
  });

  /// The trip has something planned today.
  final bool tripToday;

  /// Alerts in force where the user is; null while loading.
  final List<HomeAlert>? alerts;
  final Future<void> Function(HomeAction action) onAction;
  final HomeSignalSources? sources;

  @override
  ConsumerState<HomeActionsSection> createState() => _HomeActionsSectionState();
}

class _HomeActionsSectionState extends ConsumerState<HomeActionsSection> {
  late final HomeSignalSources _src = widget.sources ?? HomeSignalSources.device;
  final _subs = <StreamSubscription<Object?>>[];
  StreamSubscription<List<ChatConversation>>? _chatSub;
  late final AppLifecycleListener _life;
  final _rechecks = <Timer>[];

  /// Hints already shown this run: each is said once, however often Home is opened.
  static final _told = <String>{};

  /// After this long without a touch, a note appears about what needs attention.
  static const _pause = Duration(seconds: 1);
  Timer? _idle;
  Timer? _hide;
  String? _hint;

  List<MeshSos> _mesh = const [];
  List<ChatConversation> _conversations = const [];
  bool _locationOn = true;
  bool _bluetoothOn = true;
  String _emergencyNumber = '112';

  @override
  void initState() {
    super.initState();
    _src.sos.addListener(_changed);
    _src.chat.addListener(_watchChat);
    _watchChat();
    _subs
      ..add(_src.meshUpdates.listen((m) => _set(() {
            _mesh = m.sessions;
            _bluetoothOn = m.bluetoothOn;
          }), onError: _ignore))
      ..add(_src.locationChanges.listen((on) => _set(() => _locationOn = on), onError: _ignore));
    unawaited(_src.meshLoad().then((m) => _set(() {
          _mesh = m.sessions;
          _bluetoothOn = m.bluetoothOn;
        }), onError: _ignore));
    unawaited(_readSwitches());
    unawaited(EmergencyNumbers.resolve().then((n) => _set(() => _emergencyNumber = n.general), onError: _ignore));
    // Bluetooth and location are often switched in the quick settings, outside the app.
    _life = AppLifecycleListener(onResume: () => unawaited(_readSwitches()));
    // Any touch, anywhere (scrolling included), starts the pause again and puts a shown note away.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_touched);
    _wait();
  }

  void _touched(PointerEvent e) {
    if (e is! PointerDownEvent && e is! PointerMoveEvent) return;
    if (_hint != null) _set(() => _hint = null);
    _wait();
  }

  void _wait() {
    _idle?.cancel();
    _idle = Timer(_pause, _tell);
  }

  /// Says the first thing that needs the user, once.
  void _tell() {
    final first = _actions.where((a) => a.attention).firstOrNull;
    final text = first == null ? null : hintFor(first);
    if (text == null || !_told.add('${first!.kind}:${first.target}')) return;
    _set(() => _hint = text);
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 7), () => _set(() => _hint = null));
  }

  List<HomeAction> _actions = const [];

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_touched);
    _idle?.cancel();
    _hide?.cancel();
    _life.dispose();
    for (final t in _rechecks) {
      t.cancel();
    }
    _src.sos.removeListener(_changed);
    _src.chat.removeListener(_watchChat);
    unawaited(_chatSub?.cancel());
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
  }

  void _changed() => _set(() {});

  void _set(VoidCallback f) {
    if (mounted) setState(f);
  }

  static void _ignore(Object e) => debugPrint('[home] signal unavailable: $e');

  void _watchChat() {
    unawaited(_chatSub?.cancel());
    final view = _src.chat.value;
    _conversations = const [];
    _chatSub = view?.watchConversations().listen((list) => _set(() => _conversations = list), onError: _ignore);
    _changed();
  }

  Future<void> _readSwitches() async {
    try {
      final [location, bluetooth] = await Future.wait([_src.locationOn(), _src.bluetoothOn()]);
      _set(() {
        _locationOn = location;
        _bluetoothOn = bluetooth;
      });
    } catch (e) {
      _ignore(e);
    }
  }

  /// Some phones switch Bluetooth or location on without a dialog, so the app never comes back
  /// to the front: look again while the switch settles.
  Future<void> _run(HomeAction a) async {
    await widget.onAction(a);
    if (a.kind != HomeActionKind.turnOnBluetooth && a.kind != HomeActionKind.turnOnLocation) return;
    for (final t in _rechecks) {
      t.cancel();
    }
    _rechecks
      ..clear()
      ..addAll([
        for (final ms in const [600, 1500, 4000]) Timer(Duration(milliseconds: ms), () => unawaited(_readSwitches())),
      ]);
  }

  @override
  Widget build(BuildContext context) {
    final guardian = ref.watch(guardianStatusProvider).value;
    final recent = recentConversations(_conversations);
    final group = recent.where((c) => c.kind == ConversationKind.group).firstOrNull;
    final signals = HomeSignals(
      sosOn: _src.sos.value.phase != SosPhase.idle,
      nearbySos: [
        for (final s in _mesh)
          if (!s.own && (s.state == MeshSessionState.active || s.state == MeshSessionState.acked))
            (sid: s.sid, name: s.name),
      ],
      dangerAlerts: [
        for (final a in widget.alerts ?? const <HomeAlert>[])
          if (a.level == AlertLevel.high) (id: a.id, title: a.title),
      ],
      unread: [
        for (final c in recent)
          if (c.unread > 0) (id: c.id, title: c.title, count: c.unread, group: c.kind == ConversationKind.group),
      ],
      locationOn: _locationOn,
      // Unknown yet: ask for nothing.
      protectionOn: guardian?.enabled ?? true,
      bluetoothOff: !_bluetoothOn && (guardian?.enabled ?? false) && (guardian?.scannerEnabled ?? false),
      latestGroup: group == null ? null : (id: group.id, title: group.title),
      hour: DateTime.now().hour,
      tripToday: widget.tripToday,
    );
    _actions = homeActions(signals, emergencyNumber: _emergencyNumber);
    return QuickActions(actions: _actions, onAction: _run, hint: _hint);
  }
}
