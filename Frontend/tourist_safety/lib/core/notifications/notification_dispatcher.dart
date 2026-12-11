/// Routes local-notification taps: registered actions (by action id or payload) run their
/// handler; any other payload is an app route opened by the router. Taps that arrive before
/// the router is ready are held and delivered once it is.
class NotificationDispatcher {
  final Map<String, void Function()> _actions = {};
  void Function(String? route)? _routeHandler;
  final List<String> _pending = [];

  void onAction(String id, void Function() handler) => _actions[id] = handler;

  void setRouteHandler(void Function(String? route) handler) {
    _routeHandler = handler;
    final pending = List.of(_pending);
    _pending.clear();
    for (final route in pending) {
      handler(route);
    }
  }

  void dispatch({required String? actionId, required String? payload}) {
    final action = (actionId != null ? _actions[actionId] : null) ?? (payload != null ? _actions[payload] : null);
    if (action != null) {
      action();
      return;
    }
    if (payload == null || payload.isEmpty) return;
    final handler = _routeHandler;
    if (handler == null) {
      _pending.add(payload);
    } else {
      handler(payload);
    }
  }
}
