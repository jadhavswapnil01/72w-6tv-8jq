/// Home's quick actions, chosen afresh from what needs the user right now, most urgent first;
/// free places go to the tools a traveller reaches for most.
library;

/// What each action does, in order of priority.
enum HomeActionKind {
  /// The user's own SOS is going out: see it, or cancel it.
  sosActive,

  /// Someone nearby sent an SOS this phone heard.
  sosNearby,

  /// A high-level danger alert where the user is.
  dangerAlert,

  /// New messages in one conversation: open it.
  replyChat,

  /// New messages in several conversations: the Messages list.
  openMessages,

  turnOnLocation,
  resumeProtection,

  /// Bluetooth is off, so SOS from phones nearby is not heard or passed on.
  turnOnBluetooth,

  call112,
  shareLocation,
  askSaarthi,

  /// The latest group chat.
  groupChat,

  /// "Remind me when I reach a place": always one of the tools.
  remindAtPlace,

  /// Evening or night: someone watches the walk home.
  walkHome,

  /// Meal time: the places to eat near here.
  eatNearby,

  /// Something is planned for today.
  tripToday,
}

class HomeAction {
  const HomeAction(this.kind, this.label, {this.target, this.badge = 0});

  final HomeActionKind kind;
  final String label;

  /// The conversation, alert or SOS it opens, or the meal it finds; null for a list or a tool.
  final String? target;

  /// How many (messages, alerts, SOS); 0 shows none.
  final int badge;

  /// Someone may be in danger.
  bool get urgent => kind.index <= HomeActionKind.dangerAlert.index;

  /// Something is waiting for the user (anything but the everyday tools).
  bool get attention => kind.index <= HomeActionKind.turnOnBluetooth.index;
}

typedef UnreadChat = ({String id, String title, int count, bool group});

/// What Home knows right now.
class HomeSignals {
  const HomeSignals({
    this.sosOn = false,
    this.nearbySos = const [],
    this.dangerAlerts = const [],
    this.unread = const [],
    this.locationOn = true,
    this.protectionOn = true,
    this.bluetoothOff = false,
    this.latestGroup,
    this.hour = 12,
    this.tripToday = false,
  });

  /// Local hour of the day, 0 to 23.
  final int hour;

  /// The trip has something planned today.
  final bool tripToday;

  /// The user's own SOS is on.
  final bool sosOn;

  /// SOS from others heard nearby and still on.
  final List<({String sid, String? name})> nearbySos;

  /// High-level alerts in force.
  final List<({String id, String title})> dangerAlerts;

  /// Conversations with unread messages.
  final List<UnreadChat> unread;

  final bool locationOn;
  final bool protectionOn;

  /// Bluetooth is off while the SOS scanner wants it.
  final bool bluetoothOff;

  final ({String id, String title})? latestGroup;
}

/// The actions for [s], at most [max].
List<HomeAction> homeActions(HomeSignals s, {int max = 4, String emergencyNumber = '112'}) {
  final attention = <HomeAction>[
    if (s.sosOn) const HomeAction(HomeActionKind.sosActive, 'SOS is on'),
    if (s.nearbySos case [final one])
      HomeAction(HomeActionKind.sosNearby, one.name == null ? 'SOS nearby' : 'Help ${_first(one.name!)}',
          target: one.sid, badge: 1)
    else if (s.nearbySos.isNotEmpty)
      HomeAction(HomeActionKind.sosNearby, 'SOS nearby', badge: s.nearbySos.length),
    if (s.dangerAlerts case [final one])
      HomeAction(HomeActionKind.dangerAlert, 'Danger alert', target: one.id, badge: 1)
    else if (s.dangerAlerts.isNotEmpty)
      HomeAction(HomeActionKind.dangerAlert, 'Danger alerts', badge: s.dangerAlerts.length),
    if (s.unread case [final one])
      HomeAction(HomeActionKind.replyChat, one.group ? one.title : 'Reply to ${_first(one.title)}',
          target: one.id, badge: one.count)
    else if (s.unread.isNotEmpty)
      HomeAction(HomeActionKind.openMessages, 'New messages', badge: s.unread.fold(0, (n, c) => n + c.count)),
    if (!s.locationOn) const HomeAction(HomeActionKind.turnOnLocation, 'Turn on location'),
    if (!s.protectionOn) const HomeAction(HomeActionKind.resumeProtection, 'Resume protection'),
    if (s.bluetoothOff) const HomeAction(HomeActionKind.turnOnBluetooth, 'Turn on Bluetooth'),
  ];
  final call = HomeAction(HomeActionKind.call112, 'Call $emergencyNumber');
  // Whoever may be in danger, calling for help stays one tap away.
  if (attention.length >= max && attention.any((a) => a.urgent)) return [...attention.take(max - 1), call];

  final unreadIds = {for (final c in s.unread) c.id};
  final tools = <HomeAction>[
    call,
    // Always here, whatever the hour or the place.
    const HomeAction(HomeActionKind.remindAtPlace, 'Remind me at a place'),
    ...contextActions(s),
    const HomeAction(HomeActionKind.shareLocation, 'Share location'),
    const HomeAction(HomeActionKind.askSaarthi, 'Ask Saarthi'),
    if (s.latestGroup case final g? when !unreadIds.contains(g.id))
      HomeAction(HomeActionKind.groupChat, g.title, target: g.id),
  ];
  return [...attention, ...tools].take(max).toList();
}

/// Tools that suit the hour and the day, best first; the list changes as the day goes.
List<HomeAction> contextActions(HomeSignals s) {
  final h = s.hour;
  final meal = switch (h) {
    >= 6 && < 11 => 'breakfast',
    >= 12 && < 15 => 'lunch',
    >= 18 && < 22 => 'dinner',
    _ => null,
  };
  final late = h >= 20 || h < 5;
  return [
    if (late) const HomeAction(HomeActionKind.walkHome, 'Walk me home'),
    if (meal != null) HomeAction(HomeActionKind.eatNearby, 'Find $meal', target: meal),
    if (s.tripToday) const HomeAction(HomeActionKind.tripToday, "Today's plan"),
  ];
}

String _first(String name) {
  final words = name.trim().split(RegExp(r'\s+'));
  return words.first.isEmpty ? name : words.first;
}

/// What to tell the user, after a pause, about an action that needs them; null for everyday tools.
String? hintFor(HomeAction a) => switch (a.kind) {
  HomeActionKind.sosActive => 'Your SOS is on. Tap to see it or cancel it.',
  HomeActionKind.sosNearby => 'Someone near you needs help. Tap to see where.',
  HomeActionKind.dangerAlert => 'Danger reported where you are. Tap to read it.',
  HomeActionKind.replyChat || HomeActionKind.openMessages => 'You have new messages. Tap to read them.',
  HomeActionKind.turnOnLocation => 'Location is off, so your score may be out of date. Tap to turn it on.',
  HomeActionKind.resumeProtection => 'Protection is paused. Tap to switch it back on.',
  HomeActionKind.turnOnBluetooth => 'Bluetooth is off, so SOS from phones nearby is not heard. Tap to turn it on.',
  _ => null,
};
