import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How long Saarthi's offline answers run: brief ones are quickest, detailed ones use more of the
/// model's room (and take longer on a small phone).
enum AnswerStyle {
  brief('Brief', 'A few words. Quickest.'),
  balanced('Balanced', 'Short answers with the key facts.'),
  detailed('Detailed', 'Fuller answers. Slower on small phones.');

  const AnswerStyle(this.label, this.hint);

  final String label;
  final String hint;
}

/// Assistant settings that are not about privacy: whether Saarthi may use tools, and answer length.
/// Shown in "Saarthi settings" (from the assistant and from the main settings).
class AssistantPrefs {
  AssistantPrefs._();

  static final instance = AssistantPrefs._();

  static const _toolsKey = 'ai_tools_enabled';
  static const _styleKey = 'ai_answer_style';

  /// Tools (city guide lookup, call a number, open directions) for models that support them.
  final tools = ValueNotifier<bool>(true);
  final style = ValueNotifier<AnswerStyle>(AnswerStyle.balanced);

  Future<void>? _loaded;

  Future<void> load() => _loaded ??= () async {
    final prefs = await SharedPreferences.getInstance();
    tools.value = prefs.getBool(_toolsKey) ?? true;
    style.value =
        AnswerStyle.values.asNameMap()[prefs.getString(_styleKey)] ??
        AnswerStyle.balanced;
  }();

  Future<void> setTools(bool on) async {
    tools.value = on;
    await (await SharedPreferences.getInstance()).setBool(_toolsKey, on);
  }

  Future<void> setStyle(AnswerStyle s) async {
    style.value = s;
    await (await SharedPreferences.getInstance()).setString(_styleKey, s.name);
  }
}
