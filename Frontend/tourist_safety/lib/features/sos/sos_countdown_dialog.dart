import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../utils/app_colors.dart';
import 'sos_hold_button.dart';

/// Counts down, then returns true (send). Cancel returns false. The number is announced to screen readers.
Future<bool> showSosCountdown(
  BuildContext context, {
  Duration duration = const Duration(seconds: 5),
  SosHaptics haptics = const DeviceSosHaptics(),
}) async {
  final go = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SosCountdown(duration: duration, haptics: haptics),
  );
  return go == true;
}

class _SosCountdown extends StatefulWidget {
  const _SosCountdown({required this.duration, required this.haptics});

  final Duration duration;
  final SosHaptics haptics;

  @override
  State<_SosCountdown> createState() => _SosCountdownState();
}

class _SosCountdownState extends State<_SosCountdown> {
  late int _left = widget.duration.inSeconds;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (_left <= 1) {
        t.cancel();
        widget.haptics.sent();
        Navigator.pop(context, true);
        return;
      }
      HapticFeedback.selectionClick();
      setState(() => _left--);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Sending SOS'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              liveRegion: true,
              label: 'Sending SOS in $_left seconds. Double tap Cancel to stop.',
              excludeSemantics: true,
              child: Text(
                '$_left',
                style: TextStyle(fontSize: 72, fontWeight: FontWeight.w800, color: AppColors.error),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Authorities, your groups and phones nearby will be alerted.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textSecondary),
            ),
          ],
        ),
        actionsAlignment: MainAxisAlignment.center,
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context, false),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(64), backgroundColor: AppColors.success),
            child: const Text('Cancel', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          ),
          TextButton(
            onPressed: () {
              _timer?.cancel();
              widget.haptics.sent();
              Navigator.pop(context, true);
            },
            child: const Text('Send now'),
          ),
        ],
      ),
    );
  }
}
