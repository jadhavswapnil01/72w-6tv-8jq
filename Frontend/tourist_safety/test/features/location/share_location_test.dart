import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/location/share_location.dart';

void main() {
  test('precise text', () {
    expect(
      shareText(lat: 18.52, lon: 73.85, accuracyM: 12, approximate: false, place: 'Shivajinagar, Pune'),
      "I'm near Shivajinagar, Pune: https://maps.google.com/?q=18.52,73.85",
    );
  });

  test('approximate text says so', () {
    expect(
      shareText(lat: 18.52, lon: 73.85, accuracyM: 1700, approximate: true, place: 'Shivajinagar, Pune'),
      "I'm around Shivajinagar, Pune (approx. ±1.7 km): https://maps.google.com/?q=18.52,73.85",
    );
  });

  test('no place name still carries the link', () {
    expect(shareText(lat: 1, lon: 2, accuracyM: 5, approximate: false), "I'm here: https://maps.google.com/?q=1.0,2.0");
  });
}
