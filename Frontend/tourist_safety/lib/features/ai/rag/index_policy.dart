import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:saarthi_core/saarthi_core.dart';

import 'city_guides.dart';

/// Below this charge an automatic indexing run waits for a charger.
const lowBatteryPercent = 20;

/// Free space left after the index, on top of its own size.
const storageMargin = 300 * 1024 * 1024;

/// Whether indexing [passages] passages should wait, or null to go ahead. Used for runs the app
/// starts by itself (after a guide download, at start-up, when the embedder finishes installing);
/// a traveller who taps "Index now" skips it.
///
/// Embedding a guide keeps the CPU busy for a minute or more, so it does not run on low battery
/// or in battery saver unless the phone is charging, and does not start when it would leave the
/// phone short of storage. Anything that cannot be read is treated as fine.
Future<IndexBlock?> indexPolicy(
  int passages, {
  Battery? battery,
  Future<int> Function()? freeStorageBytes,
}) async {
  final b = battery ?? Battery();
  var charging = false;
  try {
    final state = await b.batteryState;
    charging = state == BatteryState.charging || state == BatteryState.full;
  } catch (e) {
    debugPrint('[guides] battery state unreadable: $e');
  }
  if (!charging) {
    try {
      if (await b.isInBatterySaveMode) return IndexBlock.batterySaver;
    } catch (_) {}
    try {
      if (await b.batteryLevel < lowBatteryPercent)
        return IndexBlock.lowBattery;
    } catch (_) {}
  }
  try {
    final free =
        await (freeStorageBytes ??
            () async =>
                (await SaarthiCore.getDeviceStats()).freeStorageBytes)();
    if (free < estimateIndexBytes(passages) + storageMargin)
      return IndexBlock.lowStorage;
  } catch (e) {
    debugPrint('[guides] free storage unreadable: $e');
  }
  return null;
}
