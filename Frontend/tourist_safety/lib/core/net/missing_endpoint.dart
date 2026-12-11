import 'package:http/http.dart' as http;

/// Remembers that the server has no such endpoint (an older backend), so the app stops asking:
/// but only when the server itself said so, and only for a while.
///
/// A 404 is not proof. The tunnel's edge answers 404 while the backend is unreachable
/// (ngrok's ERR_NGROK_3200), and a proxy may too. Taking that as "no endpoint" for the life of
/// the process switched read receipts off on two phones after one network blip (2026-12-11).
class MissingEndpoint {
  MissingEndpoint({this.recheckAfter = const Duration(minutes: 15)});

  final Duration recheckAfter;
  DateTime? _missingSince;

  /// False while a recent reply showed the endpoint is missing; true again after [recheckAfter].
  bool get worthAsking {
    final since = _missingSince;
    if (since == null) return true;
    if (DateTime.now().difference(since) < recheckAfter) return false;
    _missingSince = null;
    return true;
  }

  /// Looks at a reply: true when it shows the server lacks the endpoint (the caller then skips
  /// the call quietly), false for anything else, including a 404 from in between.
  bool missingIn(http.Response r) {
    if (!isServerMissing(r)) return false;
    _missingSince = DateTime.now();
    return true;
  }

  /// 405, or the backend's own 404 for an unknown route: FastAPI answers `{"detail":"Not Found"}`.
  static bool isServerMissing(http.Response r) {
    if (r.statusCode == 405) return true;
    if (r.statusCode != 404) return false;
    if (r.headers.containsKey('ngrok-error-code')) return false;
    final body = r.body.replaceAll(' ', '');
    return body == '{"detail":"NotFound"}';
  }
}
