/// One wording for the app and the notification, from the score band; the server's
/// category word is never used (spec §5.7). Same bands as NotificationModel.riskLabel.
String riskLabel(int score) {
  if (score >= 85) return 'Low risk';
  if (score >= 70) return 'Moderate risk';
  if (score >= 50) return 'High risk';
  return 'Very high risk';
}
