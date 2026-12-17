import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../utils/app_colors.dart';
import '../alerts/area_alerts.dart';

/// Settings > Safety: area alerts from the server (the alerts engine), on by default.
class AreaAlertsTile extends StatefulWidget {
  const AreaAlertsTile({super.key});

  @override
  State<AreaAlertsTile> createState() => _AreaAlertsTileState();
}

class _AreaAlertsTileState extends State<AreaAlertsTile> {
  final _alerts = AreaAlerts.instance;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(
      _alerts.load().whenComplete(() {
        if (mounted) setState(() => _loaded = true);
      }),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: _alerts.enabled,
    builder: (context, on, _) => SwitchListTile(
      key: const ValueKey('area-alerts-switch'),
      value: on,
      onChanged: _loaded ? (v) => unawaited(_alerts.setEnabled(v)) : null,
      title: Text(
        'Area alerts',
        style: TextStyle(color: AppColors.textPrimary),
      ),
      subtitle: Text(
        on
            ? 'Protests, closures and floods near you and at your next stops. At most 3 a day, '
                  'unless there is danger where you are. Your rough position is kept for a day only.'
            : 'Off. You still see risk zones on the map, but no alerts are sent.',
        style: TextStyle(color: AppColors.textSecondary),
      ),
    ),
  );
}
