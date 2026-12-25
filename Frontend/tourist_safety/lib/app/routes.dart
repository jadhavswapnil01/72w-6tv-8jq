/// Every route of the app (design D6). Deep links (`saarthi://<route>`), FCM `data.route`
/// and notification payloads are validated against [Routes.isKnown].
abstract final class Routes {
  static const splash = '/splash';
  static const welcome = '/welcome';
  static const login = '/login';
  static const register = '/register';

  static const home = '/home';
  static const map = '/map';
  static const groups = '/groups';
  static const chat = '/chat';
  static const assistant = '/assistant';
  static const sos = '/sos';

  /// Home, with its share-location choices open (the notification's "Share location").
  static const shareLocation = '/share-location';

  /// "Walk me home": a check-in timer that tells a group only when it is missed.
  static const checkIn = '/checkin';

  /// Ride check: the vehicle's plate and where it goes, for a group (a check-in for a cab or auto).
  static const ride = '/ride';

  /// Help: the number to call, helplines, the nearest hospital or police, what to do when something is lost
  /// (`?about=passport` opens one of those).
  static const help = '/help';

  /// Place reminders: "remind me when I reach ..." (the reminder's notification opens it too).
  static const reminders = '/reminders';
  static const sosCountdown = '/sos/countdown';

  /// SOS heard nearby over Bluetooth, and the scanner's state.
  static const mesh = '/sos/mesh';
  static const models = '/models';
  static const saarthiSettings = '/settings/saarthi';
  static const settings = '/settings';
  static const settingsStorage = '/settings/storage';
  static const settingsDeveloper = '/settings/developer';

  /// The developer section: only for the accounts the server names, and never opened by a link.
  static const dev = '/settings/dev';
  static const devAnswers = '$dev/answers';
  static const devSaid = '$dev/said';
  static const devJobs = '$dev/jobs';
  static const devModels = '$dev/models';
  static const devErrors = '$dev/errors';
  static const devGuides = '$dev/guides';
  static const devSwitches = '$dev/switches';
  static String devAnswer(String id) => '$devAnswers/${_seg(id)}';
  static String devCase(String key) => '$devSaid/${_seg(key)}';
  static String devJob(String name) => '$devJobs/${_seg(name)}';
  static String devGuide(String town) => '$devGuides/${_seg(town)}';
  static String devGuideSection(String town, String slug) => '${devGuide(town)}/sections/${_seg(slug)}';
  static String devGuideRaw(String town, String what) => '${devGuide(town)}/raw/${_seg(what)}';

  /// "What Saarthi thinks you like".
  static const settingsTaste = '/settings/taste';
  static const settingsSafety = '/settings/safety';
  static const settingsPermissions = '/settings/permissions';
  static const settingsPrivacy = '/settings/privacy';
  static const settingsEmergencyProfile = '/settings/emergency-profile';
  static const profile = '/profile';

  /// The update page ("new version" notification, Settings > Check for updates).
  static const update = '/update';
  static const medical = '/medical';

  /// The offline city guides on the phone, and one of them.
  static const cityGuides = '/guides';
  static String cityGuide(int cityId) => '/guides/$cityId';
  static String guidePlace(int cityId, int placeId) =>
      '/guides/$cityId/places/$placeId';

  /// What a traveller needs in the first hour in a city (Home's arrival card, the arrival notification).
  static String arrival(int cityId) => '/arrival/$cityId';

  /// Saarthi as a guide at a museum, fort, temple or other sight: the tour, read aloud.
  static String tour(int placeId) => '/tour/$placeId';

  /// The tour, read aloud from the welcome on (the "Listen" button of a place notification).
  static String tourListen(int placeId) => '/tour/$placeId/listen';

  /// A walk past some sights of a town, with a story at each.
  static String walk(int cityId, int walkId) => '/walk/$cityId/$walkId';

  /// Ready trip plans: of a town, else of where they are. One of them.
  static const plans = '/plans';
  static String plansOf(int? cityId, [String? name]) => Uri(
    path: plans,
    queryParameters: cityId == null && name == null ? null : {if (cityId != null) 'city': '$cityId', 'name': ?name},
  ).toString();
  /// [day]: "2026-12-29", the day it is looked at for.
  static String plan(int planId, [String? day]) => '/plans/$planId${day == null ? '' : '?day=$day'}';

  /// A trip, a day or a place as a story, a post or a film (opened with `extra: MakerArgs`; a link names the trip).
  static const flex = '/flex';

  /// What Saarthi is making, or just made, of a wish.
  static const flexMaking = '/flex?making=1';

  /// The trip as a book of pages (`extra: MakerArgs` or `Wish`; a link names the trip).
  static const flexBook = '/flex/book';
  static String flexOf(String trip) => Uri(path: flex, queryParameters: {'trip': trip}).toString();

  /// The trip: journeys, stays and places by day, with what needs a look.
  static const trip = '/trip';

  /// Reads tickets, bookings, photos, notes and voice notes into the trip (shared files arrive as `extra`).
  static const tripImport = '/trip/import';

  /// One risk zone (an area alert tapped in the notification shade).
  static String zone(int zoneId) => '/zones/$zoneId';

  /// Edit the user's own profile (nested under [profile]; opened with `extra: EditProfileArgs`,
  /// so it is not a deep link and is not listed in [isKnown]).
  static const profileEdit = '/profile/edit';
  static const join = '/join';

  /// The camera for a group's invite code, with "from a photo" and "paste a link" beside it.
  static const scan = '/scan';

  /// First-run protection setup (not a deep link).
  static const protectionSetup = '/setup';

  /// "Make Saarthi yours": interests, pace, food, budget, who with (once after the first sign-in).
  static const travelStyle = '/setup/you';

  static String group(String id) => '/groups/${_seg(id)}';
  static String groupLive(String groupId, String sessionId) =>
      '/groups/${_seg(groupId)}/live/${_seg(sessionId)}';

  /// The group's live map: everyone sharing with the group, and the way to share your own.
  static String groupMap(String groupId) => '/groups/${_seg(groupId)}/map';
  static String conversation(String id) => '/chat/${_seg(id)}';
  static String meshSos(String sidHex) => '/sos/mesh/${_seg(sidHex)}';
  static String alert(String id) => '/alerts/${_seg(id)}';

  /// Another person's profile. [name] and [conversation] are hints from where the user came
  /// from (the chat title, the direct conversation); the page works without them.
  static String person(String id, {String? name, String? conversation}) {
    final query = <String, String>{
      if (name != null && name.isNotEmpty) 'name': name,
      if (conversation != null && conversation.isNotEmpty) 'c': conversation,
    };
    final base = '/people/${_seg(id)}';
    return query.isEmpty ? base : '$base?${Uri(queryParameters: query).query}';
  }

  static String groupSettings(String groupId) =>
      '/groups/${_seg(groupId)}/settings';

  /// Bottom-bar tabs, in order.
  static const tabs = [home, chat, trip, map];

  /// Routes reachable while signed out.
  static const public = {welcome, login, register};

  static int tabIndexOf(String path) => tabs.indexOf(path);
  static bool isPublic(String path) => public.contains(path);

  /// Reachable signed in or out, never redirected: updating must work on the Welcome screen too.
  static const open = {update};
  static bool isOpen(String path) => open.contains(path);

  static final List<RegExp> _patterns = [
    RegExp(
      r'^/(home|map|groups|chat|assistant|sos|models|settings|profile|medical|welcome|login|register|join|scan|share-location|update|trip|checkin|ride|help|reminders|flex|flex/book)$',
    ),
    RegExp(
      r'^/settings/(storage|safety|permissions|privacy|emergency-profile|taste)$',
    ),
    RegExp(r'^/groups/[^/]+$'),
    RegExp(r'^/groups/[^/]+/live/[^/]+$'),
    RegExp(r'^/groups/[^/]+/map$'),
    RegExp(r'^/groups/[^/]+/settings$'),
    RegExp(r'^/people/[^/]+$'),
    RegExp(r'^/chat/[^/]+$'),
    RegExp(r'^/alerts/[^/]+$'),
    RegExp(r'^/guides(/[0-9]+)?$'),
    RegExp(r'^/guides/[0-9]+/places/[0-9]+$'),
    RegExp(r'^/zones/[0-9]+$'),
    RegExp(r'^/trip/import$'),
    RegExp(r'^/arrival/[0-9]+$'),
    RegExp(r'^/tour/[0-9]+(/listen)?$'),
    RegExp(r'^/walk/[0-9]+/[0-9]+$'),
    RegExp(r'^/plans(/[0-9]+)?$'),
    RegExp(r'^/sos/(countdown|mesh(/[0-9a-fA-F]{8})?)$'),
  ];

  static bool isKnown(String path) => _patterns.any((p) => p.hasMatch(path));

  static String _seg(String s) => Uri.encodeComponent(s);
}
