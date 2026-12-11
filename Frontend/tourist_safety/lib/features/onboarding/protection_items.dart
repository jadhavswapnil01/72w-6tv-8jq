import '../../core/permissions/permission_orchestrator.dart';

/// What a need's row offers.
enum NeedAction { none, allow, turnOn, openSettings, waitForLocation }

NeedAction actionFor(Need need, NeedState state, {required bool locationGranted}) {
  if (state == NeedState.granted || state == NeedState.checked) return NeedAction.none;
  if (need == Need.backgroundLocation && !locationGranted) return NeedAction.waitForLocation;
  // Device-location switch: in-app dialog (orchestrator falls back to Settings on a second tap).
  if (need == Need.locationServices) return locationGranted ? NeedAction.turnOn : NeedAction.waitForLocation;
  if (state == NeedState.blocked) return NeedAction.openSettings;
  if (dialogNeeds.contains(need) || need == Need.backgroundLocation) return NeedAction.allow;
  return NeedAction.openSettings;
}

/// Row title and why Saarthi needs it, in the user's terms.
({String title, String body}) needCopy(Need need) => switch (need) {
      Need.notifications => (
          title: 'Notifications',
          body: 'Shows your safety score and alerts you when someone in your group sends an SOS.',
        ),
      Need.location => (
          title: 'Location',
          body: 'Scores the area you are in. In the background Saarthi uses cell towers and Wi-Fi, not GPS, and can still name your area from your network if Location is off.',
        ),
      Need.locationServices => (
          title: 'Device location',
          body: 'Location must be switched on for the score to follow you.',
        ),
      Need.activity => (
          title: 'Physical activity',
          body: 'Refreshes the score when you start moving and rests while you are still, to save battery.',
        ),
      Need.backgroundLocation => (
          title: 'Location all the time',
          body: 'Lets protection place you after the phone restarts, before you open Saarthi.',
        ),
      Need.nearby => (
          title: 'Nearby devices',
          body: 'Sends and relays SOS to Saarthi users nearby, even without internet.',
        ),
      Need.batteryOptimization => (
          title: 'Battery',
          body: 'Lets Saarthi keep running in the background so protection is not stopped.',
        ),
      Need.autostart => (
          title: 'Autostart',
          body: 'This phone stops apps after a restart unless they may start on their own. Turn it on for Saarthi.',
        ),
    };
