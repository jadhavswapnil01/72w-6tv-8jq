import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../utils/app_colors.dart';

class ShakeSosTile extends StatefulWidget {
  const ShakeSosTile({super.key});

  @override
  State<ShakeSosTile> createState() => _ShakeSosTileState();
}

class _ShakeSosTileState extends State<ShakeSosTile> {
  bool? _on;

  @override
  void initState() {
    super.initState();
    unawaited(
      SaarthiCore.getShakeSos().then((v) {
        if (mounted) setState(() => _on = v);
      }, onError: (Object e) => debugPrint('[shake] not read: $e')),
    );
  }

  Future<void> _set(bool on) async {
    setState(() => _on = on);
    try {
      await SaarthiCore.setShakeSos(on);
    } catch (e) {
      debugPrint('[shake] not saved: $e');
      if (mounted) setState(() => _on = !on);
    }
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
    value: _on ?? false,
    onChanged: _on == null ? null : _set,
    title: Text(
      'Shake to send SOS',
      style: TextStyle(color: AppColors.textPrimary),
    ),
    subtitle: Text(
      'Shake the phone hard, even when locked. It buzzes and counts down 10 seconds, and you can cancel. '
      'Works only while protection is on, and uses a little battery.',
      style: TextStyle(color: AppColors.textSecondary),
    ),
  );
}
