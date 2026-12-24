import 'package:iconsax/iconsax.dart';

import '../../features/chat/ui/chat_sections.dart';
import '../shell/shell_tabs.dart';
import 'spots.dart';
import 'tour.dart';

const _safety = TourStop(
  Spots.safety,
  title: 'How safe it is here',
  text: 'One number for where you are. Tap it to see why.',
  hand: TourHand.tap,
  live: true,
  grace: Duration(seconds: 4), // the first one is worked out while the app starts
);
const _tickets = TourStop(
  Spots.tickets,
  title: 'Bring your tickets',
  text: 'A photo or PDF is enough. Saarthi puts them in your days.',
  hand: TourHand.tap,
);
const _today = TourStop(
  Spots.today,
  title: 'Today, hour by hour',
  text: 'What is on, what comes next and when to leave.',
);
const _journey = TourStop(
  Spots.journey,
  title: 'Your days on the map',
  text: 'Tap here, then pick a day to see its way.',
  hand: TourHand.tap,
);

/// The other section of Chat slides in first.
const _section = Duration(milliseconds: 1200);

/// The tour as a new traveller sees it: what matters most in each tab, nothing that explains itself.
List<TourChapter> appTour() => [
  const TourChapter(
    tab: ShellTabs.home,
    title: 'Home',
    icon: Iconsax.home_2,
    loading: 'Checking how safe it is here',
    stops: [
      _safety,
      TourStop(
        Spots.actions,
        title: 'What you may need now',
        text: 'Call 112, share your place, ask Saarthi. It changes with the day.',
      ),
      TourStop(
        Spots.sos,
        title: 'In danger, press SOS',
        text: 'It works without internet too: phones nearby pass it on.',
      ),
    ],
  ),
  TourChapter(
    tab: ShellTabs.chat,
    title: 'Chat',
    icon: Iconsax.message_text_1,
    loading: 'Opening your chat',
    stops: [
      TourStop(
        Spots.ask,
        title: 'Ask Saarthi anything',
        text: 'Places, trains, prices, your plan. Type, speak or send a photo.',
        grace: _section,
        before: () => ChatSections.current.value = ChatSection.saarthi,
      ),
      TourStop(
        Spots.chatPage,
        title: 'Swipe to your messages',
        text: 'They are right beside Saarthi, one swipe away.',
        hand: TourHand.swipe,
        time: const Duration(milliseconds: 5500),
        grace: _section,
        before: () => ChatSections.current.value = ChatSection.saarthi,
      ),
      TourStop(
        Spots.messages,
        title: 'Messages, always',
        text: 'Your groups and the people you travel with.',
        points: const [
          (Iconsax.wifi, 'With internet: there at once'),
          (Iconsax.bluetooth, 'Without: over Bluetooth to people nearby'),
        ],
        grace: _section,
        before: () => ChatSections.current.value = ChatSection.messages,
      ),
    ],
  ),
  const TourChapter(
    tab: ShellTabs.trip,
    title: 'Trip',
    icon: Iconsax.routing_2,
    loading: 'Looking for your trip',
    empty: TourStop(
      Spots.noTrip,
      title: 'No trip yet',
      text: 'Share a ticket or add a place, and your days appear here.',
    ),
    stops: [_tickets, _today],
  ),
  const TourChapter(
    tab: ShellTabs.map,
    title: 'Map',
    icon: Iconsax.map_1,
    loading: 'Loading the map',
    stops: [
      _journey,
      TourStop(
        Spots.near,
        title: 'The nearest first',
        text: 'Food, medicine, a toilet, a bus: what is closest to you.',
        hand: TourHand.tap,
      ),
      TourStop(
        Spots.mapPage,
        title: 'Add any spot',
        text: 'Hold a place on the map to put it in your trip.',
        hand: TourHand.hold,
      ),
    ],
  ),
];

/// What comes later, one at a time, when it is in front of the traveller: stops of the tour that had nothing to show
/// yet, and small things that are easily missed.
List<TourStop> appTips() => const [
  _safety,
  TourStop(
    Spots.alerts,
    title: 'There is more than one',
    text: 'Swipe sideways to see each alert.',
    hand: TourHand.swipe,
    live: true,
  ),
  TourStop(
    Spots.explore,
    title: 'Good at this hour',
    text: 'Tap a place for its photos, its story and the way there.',
    hand: TourHand.tap,
    live: true,
  ),
  TourStop(
    Spots.answer,
    title: 'Too long, or too short?',
    text: 'Tap Shorter or More, and Saarthi writes it again.',
    hand: TourHand.tap,
    live: true,
  ),
  TourStop(
    Spots.sources,
    title: 'Where it comes from',
    text: 'Tap to see what Saarthi looked up for this answer.',
    hand: TourHand.tap,
    live: true,
  ),
  TourStop(
    Spots.question,
    title: 'Change your question',
    text: 'Hold it to copy it, or to edit and ask again.',
    hand: TourHand.hold,
    live: true,
  ),
  TourStop(
    Spots.tickets,
    title: 'More tickets go here',
    text: 'A photo or PDF is enough. Saarthi puts them in your days.',
    hand: TourHand.tap,
    live: true,
  ),
  _today,
  TourStop(
    Spots.tripItem,
    title: 'Plans change',
    text: 'Tap a line to move it, edit it or take it out.',
    hand: TourHand.tap,
    live: true,
  ),
  TourStop(
    Spots.journey,
    title: 'Your days on the map',
    text: 'Tap here, then pick a day to see its way.',
    hand: TourHand.tap,
    live: true,
  ),
  TourStop(
    Spots.mapTime,
    title: 'How it will be tonight',
    text: 'Open this and pick an hour: the zones change with it.',
    hand: TourHand.tap,
    live: true,
  ),
  TourStop(
    Spots.placeTour,
    title: 'Saarthi can show you around',
    text: 'The guided tour tells the story as you walk.',
    hand: TourHand.tap,
    live: true,
  ),
];
