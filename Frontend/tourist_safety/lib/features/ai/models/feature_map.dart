// NEW FILE -> lib/features/ai/models/feature_map.dart
//
// Maps what a model can do (caps, language ability, context) to what Saarthi does with it.
// `live` = the app uses it today; otherwise it shows as "Soon" so the chips stop being
// decoration. Flip `live` to true as each feature ships.
// Works for catalogue models AND Hugging Face downloads (their caps come from the repo's
// chat template and tags, see the hf_search_service patch).

import 'package:flutter/foundation.dart';

import 'model_entry.dart';
import 'model_profile.dart';

enum AppFeature {
  offlineChat,
  cityGuides,
  hindi,
  longGuides,
  thinkHarder,
  translateSign,
  voiceQuestions,
  inAppActions,
}

@immutable
class FeatureStatus {
  const FeatureStatus(
    this.feature,
    this.label,
    this.detail, {
    required this.live,
  });

  final AppFeature feature;
  final String label;
  final String detail;
  final bool live;
}

/// Features shipping today. Everything else is listed as "Soon".
const _live = {
  AppFeature.offlineChat,
  AppFeature.cityGuides,
  AppFeature.hindi,
  AppFeature.longGuides,
};

List<FeatureStatus> featuresFor(ModelEntry e, [TierOverrides? rules]) {
  final p = profileOf(e, rules);
  FeatureStatus f(AppFeature a, String label, String detail) =>
      FeatureStatus(a, label, detail, live: _live.contains(a));
  return [
    f(
      AppFeature.offlineChat,
      'Offline answers',
      'Ask Saarthi anything when there is no signal.',
    ),
    f(
      AppFeature.cityGuides,
      'City guide answers',
      'Uses the downloaded guide for where you are.',
    ),
    if (p.hindi >= 2)
      f(
        AppFeature.hindi,
        'Hindi and other Indian languages',
        'Replies in the language you write in.',
      ),
    if ((p.contextMax ?? 0) >= 4096)
      f(
        AppFeature.longGuides,
        'Longer guide passages',
        'Fits more of a guide into one answer.',
      ),
    if (e.caps.contains(ModelCap.thinking))
      f(
        AppFeature.thinkHarder,
        'Think harder',
        'Slower, more careful answers for hard questions.',
      ),
    if (e.caps.contains(ModelCap.vision))
      f(
        AppFeature.translateSign,
        'Read signs and menus',
        'Point the camera at text and get it translated.',
      ),
    if (e.caps.contains(ModelCap.audio))
      f(
        AppFeature.voiceQuestions,
        'Ask by voice',
        'Speak your question instead of typing.',
      ),
    if (e.caps.contains(ModelCap.tools))
      f(
        AppFeature.inAppActions,
        'Do things in the app',
        'Call 112, share your location, open a route.',
      ),
  ];
}

String hindiLabel(ModelProfile p) => switch (p.hindi) {
  2 => 'good',
  1 => 'basic',
  _ => 'weak',
};
