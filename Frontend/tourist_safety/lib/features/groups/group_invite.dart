// One place for invite tokens: making one, turning it into a shareable
// link (`saarthi://join?invite_token=...`, which the QR now holds too), reading one back from a
// scanned code or an opened link, sharing it, and explaining errors in words.

import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/foundation.dart';

import '../../services/api_service.dart';

abstract final class GroupInvite {
  /// A new invite token for [groupId] (admins). Call once per dialog, never from a builder.
  static Future<String> create(String groupId) async {
    final r = await ApiService().createGroupInvite(groupId);
    final token = r['invite_token'];
    if (token is! String || token.isEmpty) throw const FormatException('invite: no token in response');
    return token;
  }

  /// What the QR code holds and what is shared. Older scanners read `invite_token=` from it too.
  static String link(String token) => 'saarthi://join?invite_token=${Uri.encodeQueryComponent(token)}';

  /// An invite link anywhere in a text: people copy the whole message ("Join ... on Saarthi: saarthi://join?...").
  static final _link = RegExp(r'invite_token=([A-Za-z0-9_%-]+)');

  /// A token by itself (what older invite codes hold): as long as the server accepts.
  static final _bare = RegExp(r'^[A-Za-z0-9_-]{8,32}$');

  static bool isLink(String text) => _link.hasMatch(text);

  /// The token inside a scanned, pasted or opened [raw] value: a Saarthi link (also inside a longer message), or a
  /// bare token. Null when it is something else.
  static String? tokenFrom(String raw) {
    final found = _link.firstMatch(raw)?.group(1);
    if (found != null) {
      try {
        return Uri.decodeQueryComponent(found);
      } on ArgumentError {
        return null; // a cut-off %-code
      }
    }
    final text = raw.trim();
    return _bare.hasMatch(text) ? text : null;
  }

  /// Android's share sheet with the invite link. False when it could not be opened.
  static Future<bool> share(String groupName, String token) async {
    try {
      await AndroidIntent(
        action: 'action_send',
        type: 'text/plain',
        arguments: {'android.intent.extra.TEXT': 'Join "$groupName" on Saarthi: ${link(token)}'},
      ).launchChooser('Share invite');
      return true;
    } catch (e) {
      debugPrint('[invite] share: $e');
      return false;
    }
  }

  /// A joining error in words for the user.
  static String describeError(Object error) {
    final e = error.toString();
    if (e.contains('already a member')) return 'You are already a member of this group.';
    if (e.contains('expired')) return 'This invite has expired. Ask for a new one.';
    if (e.contains('nvalid')) return 'This is not a valid group invite.';
    if (e.contains('not found')) return 'This invite is no longer valid.';
    if (e.contains('SocketException') || e.contains('TimeoutException') || e.contains('ClientException')) {
      return 'No connection. Check your internet and try again.';
    }
    return 'Could not join the group. Try again in a moment.';
  }
}