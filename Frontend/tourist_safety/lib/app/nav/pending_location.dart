// lib/app/nav/pending_location.dart

/// Where a signed-out visitor was heading (a notification tap, a link, a page open when the
/// session expired). The router remembers it and takes them there after they sign in, instead
/// of Home. Lives in memory only: a closed app forgets it.
abstract final class PendingLocation {
  static String? value;

  /// Forget it (an explicit log out: the next person to sign in must not land on this one's page).
  static void clear() => value = null;
}
