import '../../core/location/app_location.dart';

/// The message "Send my location once" shares: a place name when there is one, a map link always, and the
/// accuracy when the position is only approximate.
String shareText({
  required double lat,
  required double lon,
  required double accuracyM,
  required bool approximate,
  String? place,
}) {
  final link = 'https://maps.google.com/?q=$lat,$lon';
  final name = (place == null || place.trim().isEmpty) ? null : place.trim();
  if (approximate) {
    final size = formatAccuracy(accuracyM);
    return name == null
        ? "I'm somewhere around here (approx. $size): $link"
        : "I'm around $name (approx. $size): $link";
  }
  return name == null ? "I'm here: $link" : "I'm near $name: $link";
}
