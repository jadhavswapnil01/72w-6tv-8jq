import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_page.dart';
import '../../widgets/loading_skeleton.dart';
import 'mesh_radio_actions.dart';
import 'mesh_radio_status.dart';
import 'mesh_source.dart';
import 'mesh_text.dart';

/// SOS heard nearby over Bluetooth (route `/sos/mesh`), and whether this phone is listening.
/// While it is open the scanner runs at full speed.
class MeshStatusScreen extends StatefulWidget {
  MeshStatusScreen({super.key, MeshSource? source, this.onOpen, this.onFix}) : source = source ?? MeshSource.device;

  final MeshSource source;

  /// Opens one SOS; defaults to its detail screen.
  final void Function(String sid)? onOpen;

  /// Bluetooth or permissions need fixing; defaults to the permissions screen.
  final VoidCallback? onFix;

  @override
  State<MeshStatusScreen> createState() => _MeshStatusScreenState();
}

class _MeshStatusScreenState extends State<MeshStatusScreen> with WidgetsBindingObserver {
  MeshInfo? _info;
  GuardianStatus? _status;
  final _rechecks = <Timer>[];
  ({double lat, double lon})? _here;
  StreamSubscription<MeshInfo>? _sub;

  MeshSource get _src => widget.source;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_src.setVisible(true).catchError((Object _) {}));
    _sub = _src.updates.listen((info) {
      if (mounted) setState(() => _info = info);
    });
    unawaited(_reload());
    unawaited(_src.here().then((h) {
      if (mounted) setState(() => _here = h);
    }, onError: (Object _) {}));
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
      debugPrint('[mesh] status not read: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_src.setVisible(true).catchError((Object _) {}));
      unawaited(_reload());
    } else if (state == AppLifecycleState.paused) {
      unawaited(_src.setVisible(false).catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final t in _rechecks) {
      t.cancel();
    }
    unawaited(_sub?.cancel());
    unawaited(_src.setVisible(false).catchError((Object _) {}));
    super.dispose();
  }

  Future<void> _act(MeshRadioAction a) async {
    if (a == MeshRadioAction.turnOnBluetooth) return _turnOnBluetooth();
    await runMeshRadioAction(a, source: _src, openFix: _fix);
    await _reload();
  }

  /// Some phones switch Bluetooth on without a dialog (the app never leaves the front): look
  /// again while it comes up.
  Future<void> _turnOnBluetooth() async {
    await _src.turnOnBluetooth().catchError((Object _) {});
    for (final t in _rechecks) {
      t.cancel();
    }
    _rechecks
      ..clear()
      ..addAll([for (final ms in const [600, 1500, 4000]) Timer(Duration(milliseconds: ms), () => unawaited(_reload()))]);
  }

  void _open(String sid) => widget.onOpen != null ? widget.onOpen!(sid) : context.push(Routes.meshSos(sid));

  void _fix() => widget.onFix != null ? widget.onFix!() : context.push(Routes.settingsPermissions);

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final sessions = info?.sessions ?? const <MeshSos>[];
    return AppPage(
      title: 'SOS nearby',
      fallbackRoute: Routes.groups,
      onRefresh: _reload,
      bodyBuilder: (context, inset) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: inset,
        children: [
          if (info == null)
            const LoadingSkeleton(child: Bone(height: 72, borderRadius: AppRadii.lgAll))
          else
            _header(info),
          const SizedBox(height: AppSpacing.lg),
          if (info != null && sessions.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
              child: Text(
                'No one nearby has asked for help.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: AppColors.textSecondary),
              ),
            ),
          for (final s in sessions) _tile(s),
        ],
      ),
    );
  }

  Widget _header(MeshInfo info) {
    final s = meshRadioStatus(info, _status);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(Iconsax.radar_2, color: s.ok ? AppColors.success : AppColors.warning),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                const SizedBox(height: AppSpacing.xxs),
                Text(s.body, style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textSecondary)),
              ],
            ),
          ),
          if (s.action != MeshRadioAction.none)
            TextButton(onPressed: () => unawaited(_act(s.action)), child: Text(s.actionLabel!)),
        ],
      ),
    );
  }

  Widget _tile(MeshSos s) {
    final over = s.state == MeshSessionState.cancelled || s.state == MeshSessionState.cancelAcked;
    final color = over
        ? AppColors.success
        : s.state == MeshSessionState.acked
            ? AppColors.warning
            : AppColors.error;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        child: ListTile(
          shape: const RoundedRectangleBorder(borderRadius: AppRadii.lgAll),
          onTap: () => _open(s.sid),
          leading: Icon(over ? Iconsax.shield_tick : Iconsax.danger, color: color),
          title: Text(MeshText.headline(s), style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
          subtitle: Text(
            '${MeshText.kind(s.kind)} · ${MeshText.where(s, _here)}',
            style: TextStyle(color: AppColors.textSecondary),
          ),
          trailing: Icon(Iconsax.arrow_right_3, size: 18, color: AppColors.textSecondary),
        ),
      ),
    );
  }
}
