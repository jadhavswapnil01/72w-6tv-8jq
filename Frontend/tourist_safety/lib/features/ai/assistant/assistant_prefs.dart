import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How long Saarthi's answers run. Offline, brief ones are quickest and detailed ones use more of the model's room;
/// online it moves every answer one step from the length its question deserves.
enum AnswerStyle {
  brief('Brief', 'A few words. Quickest.', -0.7),
  balanced('Balanced', 'As long as the question needs.', 0),
  detailed('Detailed', 'Fuller answers. Slower on small phones.', 0.7);

  const AnswerStyle(this.label, this.hint, this.length);

  final String label;
  final String hint;

  /// For the server: -1 (as short as it goes) to 1 (as long).
  final double length;
}

/// The length someone likes after one more tap on "Shorter" or "More": three taps the same way in a row change what
/// they get from then on, and older taps count less.
double learnedLength(double before, {required bool longer}) => (before * 0.9 + (longer ? 0.2 : -0.2)).clamp(-1.0, 1.0);

/// Assistant settings that are not about privacy: whether Saarthi may use tools, and answer length.
/// Shown in "Saarthi settings" (from the assistant and from the main settings).
class AssistantPrefs {
  AssistantPrefs._();

  static final instance = AssistantPrefs._();

  static const _toolsKey = 'ai_tools_enabled';
  static const _styleKey = 'ai_answer_style';
  static const _lengthKey = 'ai_answer_length';

  /// Tools (city guide lookup, call a number, open directions) for models that support them.
  final tools = ValueNotifier<bool>(true);
  final style = ValueNotifier<AnswerStyle>(AnswerStyle.balanced);

  /// Learned from "Shorter" and "More" under the answers.
  double _learned = 0;

  Future<void>? _loaded;

  Future<void> load() => _loaded ??= () async {
    final prefs = await SharedPreferences.getInstance();
    _learned = prefs.getDouble(_lengthKey) ?? 0;
    tools.value = prefs.getBool(_toolsKey) ?? true;
    style.value =
        AnswerStyle.values.asNameMap()[prefs.getString(_styleKey)] ??
        AnswerStyle.balanced;
  }();

  Future<void> setTools(bool on) async {
    tools.value = on;
    await (await SharedPreferences.getInstance()).setBool(_toolsKey, on);
  }

  /// Chosen by hand: what was learned from taps starts again.
  Future<void> setStyle(AnswerStyle s) async {
    style.value = s;
    _learned = 0;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_styleKey, s.name);
    await prefs.remove(_lengthKey);
  }

  /// How long this person likes answers: the chosen style and what they tapped since, -1 to 1.
  Future<double> answerLength() async {
    await load();
    return (style.value.length + _learned).clamp(-1.0, 1.0);
  }

  Future<void> tapped({required bool longer}) async {
    await load();
    _learned = learnedLength(_learned, longer: longer);
    await (await SharedPreferences.getInstance()).setDouble(_lengthKey, _learned);
  }
}
