import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';

import '../../app/routes.dart';
import '../../utils/app_colors.dart';
import 'mesh_radio_actions.dart';
import 'mesh_radio_status.dart';
import 'mesh_source.dart';

/// "SOS nearby": whether this phone is listening (and what to do if not) and how many SOS it hears.
/// Tapping the card opens the list (`/sos/mesh`).
class MeshNearbyCard extends StatefulWidget {
  MeshNearbyCard({super.key, MeshSource? source, this.onOpen, this.onFix}) : source = source ?? MeshSource.device;

  final MeshSource source;

  /// Opens the list; defaults to `/sos/mesh`.
  final VoidCallback? onOpen;

  /// Opens protection setup; defaults to the permissions screen.
  final VoidCallback? onFix;

  @override
  State<MeshNearbyCard> createState() => _MeshNearbyCardState();
}

class _MeshNearbyCardState extends State<MeshNearbyCard> {
  MeshInfo? _info;
  GuardianStatus? _status;
  StreamSubscription<MeshInfo>? _sub;
  late final AppLifecycleListener _life;
  Timer? _recheck;

  MeshSource get _src => widget.source;

  @override
  void initState() {
    super.initState();
    _sub = _src.updates.listen((info) {
      if (!mounted) return;
      setState(() => _info = info);
      unawaited(_readStatus());
    }, onError: (Object _) {});
    // Permissions are changed in system settings, which sends no event: look again on return.
    _life = AppLifecycleListener(onResume: () => unawaited(_reload()));
    unawaited(_reload());
  }

  @override
  void dispose() {
    _life.dispose();
    _recheck?.cancel();
    unawaited(_sub?.cancel());
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final [info as MeshInfo, status as GuardianStatus] = await Future.wait<Object>([_src.load(), _src.status()]);
      if (!mounted) return;
      setState(() {
        _info = info;
        _status = status;
      });
    } catch (e) {
      debugPrint('[mesh] card not read: $e');
    }
  }

  Future<void> _readStatus() async {
    try {
      final s = await _src.status();
      if (mounted) setState(() => _status = s);
    } catch (_) {}
  }

  void _openList() => widget.onOpen != null ? widget.onOpen!() : context.push(Routes.mesh);

  void _openFix() {
    if (!mounted) return;
    widget.onFix != null ? widget.onFix!() : context.push(Routes.settingsPermissions);
  }

  Future<void> _act(MeshRadioAction action) async {
    await runMeshRadioAction(action, source: _src, openFix: _openFix);
    // Some phones switch Bluetooth on without a dialog: look again while it settles.
    _recheck?.cancel();
    _recheck = Timer(const Duration(milliseconds: 1500), () => unawaited(_reload()));
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final s = info == null ? null : meshRadioStatus(info, _status);
    final count = info == null ? 0 : nearbySosCount(info);
    final accent = count > 0
        ? AppColors.error
        : (s?.ok ?? false)
            ? AppColors.success
            : AppColors.warning;
    final title = count > 0 ? '$count SOS nearby' : (s?.title ?? 'SOS nearby');
    final body = count > 0
        ? ((s?.ok ?? false) ? 'Tap to see who needs help.' : '${s!.title}. ${s.body}')
        : (s?.body ?? 'Phones pass an SOS on over Bluetooth, even without internet.');
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _openList,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: count > 0 ? AppColors.error : AppColors.border),
          ),
          child: Row(
            children: [
              Icon(count > 0 ? Iconsax.danger : Iconsax.radar_2, color: info == null ? AppColors.primary : accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: count > 0 ? AppColors.error : AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(body, style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSecondary)),
                  ],
                ),
              ),
              if (s != null && s.action != MeshRadioAction.none)
                TextButton(onPressed: () => unawaited(_act(s.action)), child: Text(s.actionLabel!))
              else
                Icon(Iconsax.arrow_right_3, size: 18, color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
