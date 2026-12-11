import 'model_entry.dart';

/// Sampling settings for one family of models. Starting points taken from each vendor's published
/// recommendations, nudged a little lower in temperature because Saarthi answers safety questions;
/// the measured speeds and answer quality on real phones should drive later tuning.
class ModelPreset {
  const ModelPreset({
    required this.temperature,
    this.topK,
    this.topP,
    this.answerTokens = 512,
  });

  final double temperature;
  final int? topK;
  final double? topP;

  /// Output budget for a plain (non-reasoning) answer.
  final int answerTokens;
}

const _default = ModelPreset(temperature: 0.4, topK: 40, topP: 0.9);

/// Matched on pieces of `ModelType.name` (lower case), so a model type this build does not know,
/// or one named differently, falls back to [_default] instead of failing.
const _byFragment = <(String, ModelPreset)>[
  (
    'functiongemma',
    ModelPreset(temperature: 0.2, topK: 40, topP: 0.9, answerTokens: 256),
  ),
  ('gemma', ModelPreset(temperature: 0.5, topK: 64, topP: 0.95)),
  // Qwen advises against greedy decoding; 0.6-0.7 with top-k 20 is its non-thinking recommendation.
  ('qwen', ModelPreset(temperature: 0.6, topK: 20, topP: 0.8)),
  ('deepseek', ModelPreset(temperature: 0.6, topP: 0.95)),
  ('llama', ModelPreset(temperature: 0.5, topK: 40, topP: 0.9)),
  ('phi', ModelPreset(temperature: 0.5, topK: 40, topP: 0.9)),
];

ModelPreset presetFor(ModelEntry entry) {
  final type = entry.modelType.name.toLowerCase();
  for (final (fragment, preset) in _byFragment) {
    if (type.contains(fragment)) return preset;
  }
  return _default;
}
