// lib/features/ai/engine/memory_room.dart
//
// Whether a model finds room in the phone's memory right now. The guardian and the SOS mesh live in the same process: a model must never be
// the reason that Android ends it. So the free memory is looked at before a model is opened, not only what the phone was sold with.
import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:saarthi_core/saarthi_core.dart' show DeviceStats, SaarthiCore;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/model_entry.dart';
import '../models/model_profile.dart' show profileOf;

/// [tight]: with a small window, in which it reads less at a time; that is where most of what it takes beyond its size comes from.
enum MemoryRoom { enough, tight, none }

const _mb = 1 << 20;

/// The window of a model that has little room.
const tightWindow = 1024;

/// Memory of its own that [entry] takes while it reads and writes, in MB. Its file is only mapped: Android can drop those pages and read them
/// again. Measured on 26 December 2026: 0.8B (487 MB) 750 to 960, 1.2B (736 MB) 850 to 1320, 1B on a phone about 900.
int needsMb(ModelEntry entry) => profileOf(entry).peakRamMb ?? (entry.sizeBytes / _mb * 1.05 + 420).round();

/// Free memory on a phone in use is always little, and more of it can be had: Android ends apps in the background for the one in front.
/// [ranOut]: the last time this model was open, Android ended the app for want of memory.
MemoryRoom memoryRoom(ModelEntry entry, DeviceStats device, {bool ranOut = false}) {
  final need = needsMb(entry), free = device.availRamBytes ~/ _mb;
  if (free < need * 0.45 + 120) return MemoryRoom.none;
  return ranOut || free < need * 0.9 + 200 ? MemoryRoom.tight : MemoryRoom.enough;
}

const notEnoughMemoryText =
    'Your phone is short of memory right now, so the model on it cannot start. Close a few other apps and ask again. Your guides, your trip and help near you still answer.';

/// Said instead of trying: an app that runs out of memory is ended, and with it the guardian.
class NotEnoughMemory implements Exception {
  const NotEnoughMemory();
  @override
  String toString() => notEnoughMemoryText;
}

/// Remembers with which model in memory Android had to end the app.
class MemoryWatch {
  MemoryWatch._();

  static final instance = MemoryWatch._();
  static const _channel = MethodChannel('saarthi_core/memory');
  static const _openKey = 'ai_model_in_memory', _outKey = 'ai_ran_out_of_memory';

  Future<void>? _looked;

  /// Once in a run, before the first model is opened: was one in memory when the app ended, and was memory the reason?
  Future<void> look() => _looked ??= () async {
    try {
      final prefs = await SharedPreferences.getInstance(), open = prefs.getString(_openKey);
      if (open == null) return;
      await prefs.remove(_openKey);
      if (await _channel.invokeMethod<bool>('ranOut') ?? false) {
        await prefs.setStringList(_outKey, {...?prefs.getStringList(_outKey), open}.toList());
        debugPrint('[ai] memory ran out with $open open: it gets a smaller window from now on');
      }
    } catch (e) {
      debugPrint('[ai] last ending not known: $e');
    }
  }();

  Future<bool> ranOut(ModelEntry entry) async {
    await look();
    return ((await SharedPreferences.getInstance()).getStringList(_outKey) ?? const []).contains(entry.variantId);
  }

  Future<void> opened(ModelEntry entry) async => (await SharedPreferences.getInstance()).setString(_openKey, entry.variantId);
  Future<void> closed() async => (await SharedPreferences.getInstance()).remove(_openKey);

  /// Lets go of what can be had again, then says how much room there is for [entry]. [also]: what else to free when it does not fit.
  Future<(MemoryRoom, DeviceStats)> make(ModelEntry entry, {Future<void> Function()? also}) async {
    final before = await ranOut(entry);
    var device = await SaarthiCore.getDeviceStats();
    var room = memoryRoom(entry, device, ranOut: before);
    if (room == MemoryRoom.enough) return (room, device);
    PaintingBinding.instance.imageCache.clear();
    if (room == MemoryRoom.none) await also?.call();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    device = await SaarthiCore.getDeviceStats();
    room = memoryRoom(entry, device, ranOut: before);
    debugPrint('[ai] ${device.availRamBytes ~/ _mb} MB free, ${entry.variantId} needs about ${needsMb(entry)}: ${room.name}');
    return (room, device);
  }
}
