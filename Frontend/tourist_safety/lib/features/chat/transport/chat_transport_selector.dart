import '../../../core/net/connectivity_service.dart';

enum ChatRoute { internet, mesh }

/// Which way a message goes right now (spec §5.1): the server whenever it is usable, phones nearby
/// over Bluetooth only when it is not, or when the outbox just failed twice in a row
/// ([guardBlocked], see OutboxNetGuard). A weak or slow mobile link alone is never a reason to use
/// Bluetooth: a slow send still beats one that depends on someone walking by.
abstract final class ChatTransportSelector {
  static ChatRoute select(NetState net, {bool guardBlocked = false}) {
    if (!net.serverUsable || guardBlocked) return ChatRoute.mesh;
    return ChatRoute.internet;
  }
}
