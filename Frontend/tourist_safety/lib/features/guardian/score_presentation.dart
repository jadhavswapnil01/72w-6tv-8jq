import 'package:flutter/painting.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../utils/app_colors.dart';

/// Colour for a score: green from 70 (low or moderate risk), amber 50-69, red below; the notification's tones match.
Color riskColor(int score) {
  if (score >= 70) return AppColors.success;
  if (score >= 50) return AppColors.warning;
  return AppColors.error;
}

/// Accessible text colour for a score label on surface/card backgrounds.
Color riskTextColor(int score) {
  if (score >= 70) return AppColors.successText;
  if (score >= 50) return AppColors.warningText;
  return AppColors.errorText;
}

/// "Updated 5 min ago", or "Offline estimate · 5 min ago" when the server was not reached.
String scoreAgeLabel(SafetyScoreSnapshot score, DateTime now) {
  final ago = agoLabel(score, now);
  return score.source == ScoreSource.offline ? 'Offline estimate · $ago' : 'Updated $ago';
}

/// "just now", "25 min ago", "3 h ago", "2 days ago".
String agoLabel(SafetyScoreSnapshot score, DateTime now) {
  final age = now.difference(DateTime.fromMillisecondsSinceEpoch(score.updatedAtMs));
  final String ago;
  if (age.inMinutes < 1) {
    ago = 'just now';
  } else if (age.inHours < 1) {
    ago = '${age.inMinutes} min ago';
  } else if (age.inDays < 1) {
    ago = '${age.inHours} h ago';
  } else {
    ago = age.inDays == 1 ? '1 day ago' : '${age.inDays} days ago';
  }
  return ago;
}
