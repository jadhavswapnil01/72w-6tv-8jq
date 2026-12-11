import '../../../core/net/connectivity_service.dart';
import '../../../core/net/outbox_net_guard.dart';
import '../data/chat_models.dart';
import 'chat_transport_selector.dart';

/// Sends each message the way that works now: the backend over a usable internet link, else phones nearby.
///
/// - A message already offered nearby (or already acknowledged) waits for the internet instead of being
///   put on the air again.
/// - When the internet attempt itself fails at the network level ([SendOutcome.offline]) the message goes
///   nearby at once instead of waiting for the next probe: the route follows what just happened, not what
///   was true a few seconds ago.
/// - Every internet attempt is reported to [guard]: two failures within 20 s route chat nearby for 60 s.
class RoutingSender implements ChatSender {
  RoutingSender({
    required this.net,
    required this.online,
    required this.nearby,
    OutboxNetGuard? guard,
  }) : guard = guard ?? OutboxNetGuard();

  final NetState Function() net;
  final Future<SendOutcome> Function(ChatMessage) online;
  final Future<SendOutcome> Function(ChatMessage) nearby;
  final OutboxNetGuard guard;

  @override
  Future<SendOutcome> send(ChatMessage message) async {
    final onTheAir =
        message.state == DeliveryState.nearby ||
        message.state == DeliveryState.delivered ||
        message.state == DeliveryState.read;
    if (ChatTransportSelector.select(net(), guardBlocked: guard.blocked) ==
        ChatRoute.internet) {
      final r = await online(message);
      switch (r) {
        case SendOutcome.offline || SendOutcome.retryLater:
          guard.failed();
        case SendOutcome.sent || SendOutcome.refused:
          guard.succeeded(); // the server answered
        case SendOutcome.queuedNearby || SendOutcome.waitForNetwork:
          break;
      }
      if (r != SendOutcome.offline) return r;
    }
    if (onTheAir) return SendOutcome.waitForNetwork;
    return nearby(message);
  }
}
