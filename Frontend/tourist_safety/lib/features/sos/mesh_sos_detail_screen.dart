import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_page.dart';
import '../map/way_on_map.dart';
import '../mesh/mesh_source.dart';
import '../mesh/mesh_text.dart';

Future<void> _launch(Uri uri) async {
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// One SOS heard over the mesh (route `/sos/mesh/:sid`, also the SOS notification's target):
/// who (group members only), what happened, how far, and how to help.
class MeshSosDetailScreen extends StatefulWidget {
  MeshSosDetailScreen({super.key, required this.sid, MeshSource? source, this.launch = _launch})
      : source = source ?? MeshSource.device;

  final String sid;
  final MeshSource source;
  final Future<void> Function(Uri uri) launch;

  @override
  State<MeshSosDetailScreen> createState() => _MeshSosDetailScreenState();
}

class _MeshSosDetailScreenState extends State<MeshSosDetailScreen> {
  MeshSos? _sos;
  bool _loaded = false;
  ({double lat, double lon})? _here;
  StreamSubscription<MeshInfo>? _sub;

  MeshSource get _src => widget.source;

  @override
  void initState() {
    super.initState();
    _sub = _src.updates.listen(_take);
    unawaited(_src.load().then(_take, onError: (Object e) {
      debugPrint('[mesh] detail not read: $e');
      if (mounted) setState(() => _loaded = true);
    }));
    unawaited(_src.here().then((h) {
      if (mounted) setState(() => _here = h);
    }, onError: (Object _) {}));
  }

  void _take(MeshInfo info) {
    if (!mounted) return;
    setState(() {
      _sos = info.sessions.where((s) => s.sid == widget.sid).firstOrNull;
      _loaded = true;
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = _sos;
    return AppPage(
      title: 'SOS nearby',
      fallbackRoute: Routes.mesh,
      bodyBuilder: (context, inset) => !_loaded
          ? const SizedBox.shrink()
          : s == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Text(
                      'This SOS is no longer nearby.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 15, color: AppColors.textSecondary),
                    ),
                  ),
                )
              : _details(s, inset),
    );
  }

  Widget _details(MeshSos s, EdgeInsets inset) {
    final over = s.state == MeshSessionState.cancelled || s.state == MeshSessionState.cancelAcked;
    final lat = s.lat;
    final lon = s.lon;
    final sent = DateTime.fromMillisecondsSinceEpoch(s.sentAtMs);
    final heardAgo = _src.now().difference(DateTime.fromMillisecondsSinceEpoch(s.lastHeardMs));
    final battery = s.batteryPct;
    return ListView(
      padding: inset,
      children: [
        Text(
          MeshText.headline(s),
          style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(MeshText.status(s), style: TextStyle(fontSize: 14, height: 1.4, color: AppColors.textSecondary)),
        const SizedBox(height: AppSpacing.xl),
        if (s.name != null || s.kind != null) _row(Iconsax.danger, MeshText.kind(s.kind)),
        _row(Iconsax.location, MeshText.where(s, _here)),
        _row(Iconsax.clock, 'Sent ${TimeOfDay.fromDateTime(sent).format(context)} · last heard ${_ago(heardAgo)}'),
        _row(Iconsax.bluetooth_2, s.hop == 0 ? 'Heard directly' : 'Passed on by ${s.hop} ${s.hop == 1 ? 'phone' : 'phones'}'),
        if (battery != null) _row(Iconsax.battery_3full, 'Battery about $battery%'),
        const SizedBox(height: AppSpacing.xxl),
        if (lat != null && lon != null && !over) ...[
          FilledButton.icon(
            onPressed: () => WayOnMap.show(context, MeshText.headline(s), lat: lat, lng: lon, person: true),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: const RoundedRectangleBorder(borderRadius: AppRadii.lgAll),
            ),
            icon: const Icon(Iconsax.routing_2),
            label: const Text('Directions'),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (!over)
          OutlinedButton.icon(
            onPressed: () => unawaited(widget.launch(Uri(scheme: 'tel', path: '112'))),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.error,
              side: BorderSide(color: AppColors.error.withValues(alpha: 0.6)),
              minimumSize: const Size.fromHeight(52),
              shape: const RoundedRectangleBorder(borderRadius: AppRadii.lgAll),
            ),
            icon: const Icon(Iconsax.call),
            label: const Text('Call 112'),
          ),
        if (!s.own && s.relaying && s.state == MeshSessionState.cancelled)
          TextButton(
            onPressed: () => unawaited(_src.stopRelaying(s.sid).catchError((Object _) {})),
            child: const Text('Stop relaying'),
          ),
      ],
    );
  }

  static String _ago(Duration d) => switch (d.inMinutes) {
        < 1 => 'just now',
        1 => '1 min ago',
        < 60 => '${d.inMinutes} min ago',
        _ => '${d.inHours} h ago',
      };

  Widget _row(IconData icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Row(
          children: [
            Icon(icon, size: 20, color: AppColors.textSecondary),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: Text(text, style: TextStyle(fontSize: 15, color: AppColors.textPrimary))),
          ],
        ),
      );
}
