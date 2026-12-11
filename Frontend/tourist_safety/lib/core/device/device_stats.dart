import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:saarthi_core/saarthi_core.dart';

/// Live device stats from the native core (RAM, storage, battery, BLE). Re-read on each watch.
final deviceStatsProvider = FutureProvider.autoDispose<DeviceStats>((ref) => SaarthiCore.getDeviceStats());

const int _gibBytes = 1 << 30;

double gib(int bytes) => bytes / _gibBytes;

const List<double> _soldRamSizes = [1, 1.5, 2, 3, 4, 6, 8, 10, 12, 16, 18, 20, 24, 32];

/// The RAM size the phone was sold with. Android reports less (kernel and modem carve-outs),
/// e.g. ~5.6 GB on a 6 GB phone, so round up to the next size phones ship with.
double nominalRamGb(int totalRamBytes) {
  final reported = gib(totalRamBytes);
  for (final size in _soldRamSizes) {
    if (reported <= size) return size;
  }
  return reported.ceilToDouble();
}

enum BatteryLevel { unknown, charging, critical, low, ok }

class BatteryAdvice {
  const BatteryAdvice(this.level, this.text, this.fraction);

  final BatteryLevel level;
  final String text;

  /// 0..1 for progress bars.
  final double fraction;
}

/// How the battery affects safety, for the score details and tracking screens.
BatteryAdvice batteryAdvice(int percent, {required bool charging}) {
  if (percent < 0) return const BatteryAdvice(BatteryLevel.unknown, 'Unknown', 0);
  final fraction = percent / 100;
  if (charging) return BatteryAdvice(BatteryLevel.charging, '$percent% - Charging', fraction);
  if (percent <= 15) return BatteryAdvice(BatteryLevel.critical, '$percent% - Charge soon', fraction);
  if (percent <= 30) return BatteryAdvice(BatteryLevel.low, '$percent% - Low', fraction);
  return BatteryAdvice(BatteryLevel.ok, '$percent%', fraction);
}
