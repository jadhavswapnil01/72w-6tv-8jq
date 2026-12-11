// lib/features/privacy/consent_copy.dart
//
// Consent wording lives in ONE place so registration, the Privacy screen and the final summary
// always say the same thing.
//
// Design rules (India DPDP Act 2023 / DPDP Rules 2025; core obligations apply from 13 May 2027):
//   * every purpose is a separate, unticked-by-default choice (no pre-ticked boxes);
//   * each choice names the data involved and the purpose in plain language;
//   * withdrawing is as easy as giving (same switch, Settings > Privacy & data);
//   * the key names below are kept identical to what the backend already receives, so no API
//     change is needed. Bump [version] whenever the wording changes materially.
//
// !! The text describes INTENDED behaviour. Every sentence marked VERIFY must be checked against
// !! what the backend really does (and the flag must really be enforced server-side), then
// !! reviewed by whoever is accountable for legal/privacy before release.

import 'package:material_ui/material_ui.dart';

class ConsentItem {
  const ConsentItem({
    required this.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.details,
    required this.ifOff,
  });

  final String key;
  final IconData icon;
  final String title;
  final String summary;
  final String details;
  final String ifOff;
}

abstract final class ConsentCopy {
  /// Stored locally (and should be stored by the server) together with a timestamp.
  static const String version = '2026-12-v1';

  static const String keyLocation = 'location_tracking';
  static const String keyPolice = 'share_with_police';
  static const String keyMedical = 'share_with_medical';

  static const List<ConsentItem> items = [
    ConsentItem(
      key: keyLocation,
      icon: Icons.my_location_outlined,
      title: 'Use my location for safety alerts',
      summary:
          'Lets the app compare where you are with danger zones and nearby alerts, and work out '
          'safety scores for the places on your trip.',
      // VERIFY: interval, background use and "not shared" sentence against the backend.
      details:
          'Your device location is read while the app is open and, if you also allow background '
          'location in your phone settings, in the background (about every 30 seconds). It is '
          'sent to our server to match against danger zones and to calculate safety scores for '
          'your itinerary. Other people can only see it if you start live tracking, join a group '
          'that shares location, or trigger SOS.',
      ifOff:
          'You will not get danger-zone warnings or live safety scores. If you trigger SOS, your '
          'location at that moment is still included so help can find you.',
    ),
    ConsentItem(
      key: keyPolice,
      icon: Icons.local_police_outlined,
      title: 'Share my details with police & rescue in an emergency',
      summary:
          'If you trigger SOS, or start live tracking shared with authorities, police and rescue '
          'teams can see who you are and where you are.',
      // VERIFY: list of fields visible on the authority dashboard.
      details:
          'They can see: your name, phone number, profile photo, live location, trip itinerary '
          'and emergency contacts. This is used only to respond to your emergency or to a '
          'tracking session you chose to share.',
      ifOff:
          'Authorities will not receive your personal details with your alerts, which may slow '
          'down their response. Your emergency contacts and groups are not affected.',
    ),
    ConsentItem(
      key: keyMedical,
      icon: Icons.medical_information_outlined,
      title: 'Share my health information with responders',
      summary:
          'The conditions you list and the records you upload can be viewed by medical and rescue '
          'responders handling your emergency.',
      // VERIFY: document analysis behaviour (progress dialog implies server-side analysis).
      details:
          'Includes: the medical conditions you select or type, the documents you upload, and key '
          'facts our system extracts from those documents automatically. You decide what to add '
          'and can remove documents at any time under Medical Records.',
      ifOff: 'Responders will not be shown your medical information.',
    ),
  ];

  /// Every purpose off: nothing is consented to until the person turns it on.
  static Map<String, bool> allOff() => {for (final i in items) i.key: false};

  /// Builds a complete, mutable map from anything (null, partial, server JSON).
  static Map<String, bool> normalise(Object? raw) {
    final out = allOff();
    if (raw is Map) {
      for (final item in items) {
        final v = raw[item.key];
        if (v is bool) out[item.key] = v;
      }
    }
    return out;
  }

  static ConsentItem byKey(String key) => items.firstWhere((i) => i.key == key);
}
