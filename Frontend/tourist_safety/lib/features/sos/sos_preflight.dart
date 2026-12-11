import '../location/location_switch.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../mesh/mesh_radio_actions.dart';
import '../mesh/mesh_radio_status.dart';
import '../mesh/mesh_source.dart';

class _Problem {
  const _Problem(this.text, this.label, this.fix);

  final String text;
  final String label;
  final Future<void> Function() fix;
}

/// "Is my SOS going to reach anyone?" answered before the user needs it.
class SosPreflight extends StatefulWidget {
  SosPreflight({super.key, MeshSource? source}) : source = source ?? MeshSource.device;

  final MeshSource source;

  @override
  State<SosPreflight> createState() => _SosPreflightState();
}

class _SosPreflightState extends State<SosPreflight> {
  MeshInfo? _info;
  bool _locationOn = true;
  bool _read = false;
  StreamSubscription<MeshInfo>? _sub;
  StreamSubscription<ServiceStatus>? _loc;
  late final AppLifecycleListener _life;

  MeshSource get _src => widget.source;

  @override
  void initState() {
    super.initState();
    _sub = _src.updates.listen((i) {
      if (mounted) setState(() => _info = i);
    }, onError: (Object _) {});
    _loc = Geolocator.getServiceStatusStream().listen((s) {
      if (mounted) setState(() => _locationOn = s == ServiceStatus.enabled);
    }, onError: (Object _) {});
    _life = AppLifecycleListener(onResume: () => unawaited(_reload()));
    unawaited(_reload());
  }

  @override
  void dispose() {
    _life.dispose();
    unawaited(_sub?.cancel());
    unawaited(_loc?.cancel());
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final info = await _src.load();
      final loc = await Geolocator.isLocationServiceEnabled();
      if (!mounted) return;
      setState(() {
        _info = info;
        _locationOn = loc;
        _read = true;
      });
    } catch (e) {
      debugPrint('[sos] preflight not read: $e');
    }
  }

  List<_Problem> _problems(MeshInfo info) {
    final out = <_Problem>[];
    if (!_locationOn) {
      out.add(_Problem(
        'Location is off, so your SOS cannot say where you are.',
        'Turn on',
        () async => LocationSwitch.instance.turnOn().then((_) {}),
      ));
    }
    final relay = sosRelayOf(info);
    final text = switch (relay) {
      SosRelay.bluetoothOff || SosRelay.permission || SosRelay.unsupported || SosRelay.notSetUp => sosRelayProblem(relay),
      _ => null,
    };
    if (text != null) {
      final label = sosRelayFixLabel(relay);
      out.add(_Problem('$text.', label ?? 'Check', () => fixSosRelay(relay)));
    } else if (info.blockedReason != null && !info.serviceRunning) {
      out.add(_Problem('${info.blockedReason}.', 'Fix', () async {
        if (mounted) unawaited(context.push(Routes.settingsPermissions));
      }));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    if (!_read || info == null) return const SizedBox.shrink();
    final problems = _problems(info);
    if (problems.isEmpty) {
      return Row(
        children: [
          Icon(Iconsax.shield_tick, size: 18, color: AppColors.success),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text('Ready: location and Bluetooth relay are working.',
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
          ),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.10),
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.5)),
      ),
      child: Column(
        children: [
          for (final p in problems)
            Row(
              children: [
                Icon(Iconsax.warning_2, size: 18, color: AppColors.warning),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text(p.text, style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textPrimary))),
                TextButton(
                  onPressed: () async {
                    await p.fix();
                    await Future<void>.delayed(const Duration(milliseconds: 1200));
                    await _reload();
                  },
                  child: Text(p.label),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
