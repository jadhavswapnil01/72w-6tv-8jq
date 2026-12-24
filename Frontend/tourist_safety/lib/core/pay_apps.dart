// lib/core/pay_apps.dart
//
// The payment apps on this phone. Saarthi opens one and says what to pay there; it never pays, and never takes something for paid.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

@immutable
class PayApp {
  const PayApp({required this.package, required this.label, required this.icon});

  final String package, label;
  final Uint8List? icon;
}

abstract final class PayApps {
  static const _channel = MethodChannel('saarthi_core/pay');

  static Future<List<PayApp>> all() async {
    try {
      final got = await _channel.invokeListMethod<Map<Object?, Object?>>('apps') ?? const [];
      return [for (final a in got) PayApp(package: '${a['package']}', label: '${a['label']}', icon: a['icon'] as Uint8List?)];
    } catch (e) {
      debugPrint('[pay] apps: $e');
      return const [];
    }
  }

  static Future<bool> open(PayApp app) async {
    try {
      return await _channel.invokeMethod<bool>('open', app.package) ?? false;
    } catch (e) {
      debugPrint('[pay] open: $e');
      return false;
    }
  }

  /// What a payment app reads from the code: whom, how much, what for.
  static String code({required String upi, required String name, required int paise, required String note}) => Uri(
    scheme: 'upi',
    host: 'pay',
    queryParameters: {'pa': upi, 'pn': name, 'am': (paise / 100).toStringAsFixed(2), 'cu': 'INR', 'tn': note},
  ).toString().replaceAll('+', '%20');

  static final _upi = RegExp(r'^[A-Za-z0-9.\-_]{2,50}@[A-Za-z][A-Za-z0-9.\-]{1,20}$');
  static bool isUpi(String text) => _upi.hasMatch(text.trim());
}
