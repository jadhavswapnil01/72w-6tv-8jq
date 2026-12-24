import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../services/database_service.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_page.dart';
import 'zone_sheet.dart';
import 'zones_v2.dart';

/// One risk zone, or something good to know, as a page: where an area alert and a card on Home open (`/zones/:id`). Shows
/// the copy on the phone at once, then what the server knows now; says so plainly when the zone has been lifted.
class ZoneScreen extends StatefulWidget {
  const ZoneScreen({super.key, required this.zoneId});

  final int zoneId;

  @override
  State<ZoneScreen> createState() => _ZoneScreenState();
}

class _ZoneScreenState extends State<ZoneScreen> {
  ZoneV2? _zone;
  Map<String, Object?>? _detail;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final store = ZonesV2Store.instance;
    await store.load();
    ZoneV2? zone;
    for (final z in store.zones) {
      if (z.id == widget.zoneId) zone = z;
    }
    if (zone == null) {
      // The map does not keep it; the list on Home does.
      final row = await DatabaseService().getGeofenceById('${widget.zoneId + legacyZoneIdOffset}');
      if (row != null) zone = ZoneV2.fromRow(row);
    }
    if (mounted && zone != null) setState(() => _zone = zone);
    try {
      final d = await store.detail(widget.zoneId);
      if (!mounted) return;
      setState(() {
        // A zone the server no longer has is over, even if the phone still has an old copy.
        _zone = d == null ? null : ZoneV2({...?zone?.json, ...d});
        _detail = d;
        _loading = false;
      });
    } catch (_) {
      // Offline: keep the copy on the phone, if there is one.
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: _zone?.goodToKnow ?? false ? 'Good to know' : 'Risk zone',
    fallbackRoute: Routes.map,
    bodyBuilder: (context, inset) {
      if (_zone case final zone?) {
        return ZoneDetails(zone: zone, detail: _detail, padding: inset);
      }
      if (_loading) return const Center(child: CircularProgressIndicator());
      return ListView(
        padding: inset,
        children: const [_Lifted()],
      );
    },
  );
}

class _Lifted extends StatelessWidget {
  const _Lifted();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xxxl),
    child: Column(
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: AppColors.successText.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(Iconsax.shield_tick, size: 30, color: AppColors.successText),
        ),
        const SizedBox(height: AppSpacing.lg),
        Text(
          'This alert is over',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Saarthi lifted this zone: it ended, or the report turned out wrong. '
          'The map shows what is in force now.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        FilledButton.icon(
          onPressed: () => context.go(Routes.map),
          icon: const Icon(Iconsax.map_1, size: 18),
          label: const Text('Open the map'),
        ),
      ],
    ),
  );
}
