import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/model_entry.dart';

/// Which backend (CPU or GPU) the assistant's model runs on, with protection against a driver that
/// kills the process.
///
/// CPU is always the default: on some phones the GPU path crashes the whole process (the Poco X3
/// SIGSEGV that also stops the guardian). GPU is opt-in (a settings toggle calls [setAllowGpu]) and
/// guarded by a marker: before a non-CPU backend is opened, `ai_backend_pending` records which
/// phone, model and backend is about to be tried; it is cleared when the model produced its first
/// answer or was unloaded cleanly. If the app starts and finds the marker still there, the last
/// attempt never finished (a native crash), so that combination is put on the deny list and CPU is
/// used from then on. A false alarm (the user swiped the app away mid-answer) only costs speed, and
/// [resetDenied] clears the list.
class BackendPolicy {
  BackendPolicy._();

  static final instance = BackendPolicy._();

  static const _pendingKey = 'ai_backend_pending';
  static const _deniedKey = 'ai_backend_denied';
  static const _allowGpuKey = 'ai_allow_gpu';

  String? _soc;

  /// The attempt this process started and has not finished yet (not a crash, just still going).
  String? _inFlight;

  Future<String> _key(ModelEntry entry, PreferredBackend backend) async {
    _soc ??= (await SaarthiCore.getDeviceStats()).socModel ?? 'unknown';
    return '$_soc|${entry.variantId}|${backend.name}';
  }

  /// The GPU backend if this build of the engine has one, else null.
  static PreferredBackend? get _gpu =>
      PreferredBackend.values.where((b) => b.name == 'gpu').firstOrNull;

  Future<bool> get allowGpu async =>
      (await SharedPreferences.getInstance()).getBool(_allowGpuKey) ?? false;

  Future<void> setAllowGpu(bool on) async =>
      (await SharedPreferences.getInstance()).setBool(_allowGpuKey, on);

  Future<List<String>> denied() async =>
      (await SharedPreferences.getInstance()).getStringList(_deniedKey) ??
      const [];

  Future<void> resetDenied() async =>
      (await SharedPreferences.getInstance()).remove(_deniedKey);

  // Compatibility aliases used by active_model_card.dart and active_model.dart
  Future<bool> gpuOptIn() => allowGpu;
  Future<void> setGpuOptIn(bool on) => setAllowGpu(on);
  Future<void> resetBad() => resetDenied();
  Future<List<String>> badBackends() async {
    final list = await denied();
    return [
      for (final k in list)
        if (k.endsWith('|gpu')) 'gpu',
    ];
  }

  /// Settles a pending marker left by an earlier crashed attempt.
  Future<void> recoverFromCrash() async {
    final prefs = await SharedPreferences.getInstance();
    final left = prefs.getString(_pendingKey);
    if (left != null && left != _inFlight) {
      final list = {...?prefs.getStringList(_deniedKey), left};
      await prefs.setStringList(_deniedKey, list.toList());
      await prefs.remove(_pendingKey);
      debugPrint('[ai] last non-CPU attempt never finished; denied: $left');
    }
  }

  /// The backend to open [entry] with now. Also settles a marker left by a crashed attempt.
  Future<PreferredBackend> choose(
    ModelEntry entry, [
    DeviceStats? device,
    Object? catalog,
  ]) async {
    await recoverFromCrash();
    final prefs = await SharedPreferences.getInstance();
    final gpu = _gpu;
    if (gpu == null || !await allowGpu) return PreferredBackend.cpu;
    final key = await _key(entry, gpu);
    if ((prefs.getStringList(_deniedKey) ?? const []).contains(key))
      return PreferredBackend.cpu;
    return gpu;
  }

  Future<void> beginTrial(ModelEntry entry, PreferredBackend backend) =>
      attempting(entry, backend);

  Future<void> abandonTrial() async {
    _inFlight = null;
    await (await SharedPreferences.getInstance()).remove(_pendingKey);
  }

  /// About to open [entry] on [backend]: leave the marker (a CPU open needs none).
  Future<void> attempting(ModelEntry entry, PreferredBackend backend) async {
    if (backend == PreferredBackend.cpu) return;
    final key = await _key(entry, backend);
    _inFlight = key;
    await (await SharedPreferences.getInstance()).setString(_pendingKey, key);
  }

  /// The attempt survived (first answer written, or a clean unload): remove the marker.
  Future<void> confirmed() async {
    _inFlight = null;
    await (await SharedPreferences.getInstance()).remove(_pendingKey);
  }

  /// Opening threw a normal error on [backend]: deny it for this phone and model.
  Future<void> failed(ModelEntry entry, PreferredBackend backend) async {
    if (backend == PreferredBackend.cpu) return;
    final prefs = await SharedPreferences.getInstance();
    final key = await _key(entry, backend);
    await prefs.setStringList(
      _deniedKey,
      {...?prefs.getStringList(_deniedKey), key}.toList(),
    );
    _inFlight = null;
    await prefs.remove(_pendingKey);
  }
}
