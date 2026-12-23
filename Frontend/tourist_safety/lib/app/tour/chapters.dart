import 'package:iconsax/iconsax.dart';

import '../../features/chat/ui/chat_sections.dart';
import '../shell/shell_tabs.dart';
import 'spots.dart';
import 'tour.dart';

/// The tour as a new traveller sees it: what matters most in each tab, nothing that explains itself.
List<TourChapter> appTour() => [
  const TourChapter(
    tab: ShellTabs.home,
    title: 'Home',
    icon: Iconsax.home_2,
    stops: [
      TourStop(
        Spots.safety,
        title: 'How safe it is here',
        text: 'One number for where you are. Tap it for the reasons.',
        hand: TourHand.tap,
      ),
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
    stops: [
      TourStop(
        Spots.ask,
        title: 'Ask Saarthi anything',
        text: 'Places, trains, prices, your plan. Type, speak or send a photo.',
        before: () => ChatSections.current.value = ChatSection.saarthi,
      ),
      TourStop(
        Spots.chatPage,
        title: 'Swipe to your messages',
        text: 'They are right beside Saarthi. Try it: swipe left here.',
        hand: TourHand.swipe,
        tryIt: true,
        before: () => ChatSections.current.value = ChatSection.saarthi,
      ),
      TourStop(
        Spots.messages,
        title: 'They work without internet',
        text: 'Group messages reach members nearby over Bluetooth.',
        before: () => ChatSections.current.value = ChatSection.messages,
      ),
    ],
  ),
  const TourChapter(
    tab: ShellTabs.trip,
    title: 'Trip',
    icon: Iconsax.routing_2,
    stops: [
      TourStop(
        Spots.tickets,
        title: 'Bring your tickets',
        text: 'A photo or PDF is enough. Saarthi puts them in your days.',
        hand: TourHand.tap,
      ),
      TourStop(
        Spots.today,
        title: 'Today, hour by hour',
        text: 'What is on, what comes next and when to leave.',
      ),
    ],
  ),
  const TourChapter(
    tab: ShellTabs.map,
    title: 'Map',
    icon: Iconsax.map_1,
    stops: [
      TourStop(
        Spots.journey,
        title: 'Your days on the map',
        text: 'Tap here, then pick a day to see its way.',
        hand: TourHand.tap,
      ),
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
