/// A server time: epoch milliseconds (number or text) or ISO-8601. ISO without a zone is UTC,
/// because the server writes `datetime.utcnow()`.
DateTime? parseServerTime(Object? v) {
  if (v == null) return null;
  if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt(), isUtc: true);
  final s = v.toString().trim();
  final ms = int.tryParse(s);
  if (ms != null) return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  final zoned = RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(s);
  return DateTime.tryParse(zoned ? s : '${s}Z')?.toUtc();
}
