import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';

import '../../app/routes.dart';
import '../../app/shell/saarthi_top_bar.dart';
import '../../app/theme/tokens.dart';
import '../../services/database_service.dart';
import '../../utils/app_colors.dart';
import 'alert_style.dart';
import 'home_alerts.dart';

Future<HomeAlert?> _fromPhone(String id) async {
  final row = await DatabaseService().getGeofenceById(id);
  return row == null ? null : HomeAlert.fromRow(row);
}

/// One alert (`/alerts/:alertId`), from what the phone has saved.
class AlertDetailScreen extends StatelessWidget {
  const AlertDetailScreen({super.key, required this.alertId, this.load, this.now});

  final String alertId;
  final Future<HomeAlert?> Function(String id)? load;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top + AppBars.gap + AppBars.topHeight + AppSpacing.lg;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          Positioned.fill(
            child: FutureBuilder<HomeAlert?>(
              future: (load ?? _fromPhone)(alertId),
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) return const SizedBox.shrink();
                final a = snap.data;
                final ended = a == null || !a.activeAt((now ?? DateTime.now)().toUtc());
                return ended ? _Ended(top: top) : _Body(alert: a, top: top);
              },
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SaarthiTopBar(
              title: 'Alert',
              leading: IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => context.canPop() ? context.pop() : context.go(Routes.home),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.alert, required this.top});

  final HomeAlert alert;
  final double top;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final a = alert;
    final color = a.color(scheme);
    final when = DateFormat('d MMM, HH:mm');
    return ListView(
      padding: EdgeInsets.fromLTRB(AppSpacing.xl, top, AppSpacing.xl, AppSpacing.xxxl),
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.xs),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: AppRadii.pillAll),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(a.icon, size: 16, color: color),
                const SizedBox(width: AppSpacing.xs),
                Text(a.label, style: theme.textTheme.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w700)),
              ]),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Text(a.title, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpacing.xs),
        Text(a.fromAuthority ? 'Issued by the local authority' : 'From news and reports near you',
            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
        if (a.summary.isNotEmpty && a.summary != 'Issued by the local authority') ...[
          const SizedBox(height: AppSpacing.lg),
          Text(a.summary, style: theme.textTheme.bodyLarge?.copyWith(height: 1.5)),
        ],
        const SizedBox(height: AppSpacing.xl),
        if (a.city != null && a.city!.isNotEmpty) _Fact(icon: Iconsax.location, label: 'Place', value: placeName(a.city!)),
        if (a.past)
          const _Fact(icon: Iconsax.tick_circle, label: 'Now', value: 'It is over; usual care is enough')
        else ...[
          if (a.radius != null && a.radius! > 0)
            _Fact(icon: Iconsax.radar_2, label: 'Area', value: 'About ${a.radius} m around the spot'),
          if (a.issued != null) _Fact(icon: Iconsax.clock, label: 'Issued', value: when.format(a.issued!.toLocal())),
          if (a.expires != null) _Fact(icon: Iconsax.timer_1, label: 'Until', value: when.format(a.expires!.toLocal())),
        ],
        const SizedBox(height: AppSpacing.xl),
        FilledButton.icon(
          onPressed: () => context.go(Routes.map),
          icon: const Icon(Iconsax.map_1, size: 18),
          label: const Text('Show on map'),
        ),
      ],
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        children: [
          Icon(icon, size: 20, color: scheme.onSurfaceVariant),
          const SizedBox(width: AppSpacing.md),
          SizedBox(width: 64, child: Text(label, style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant))),
          Expanded(child: Text(value, style: theme.textTheme.bodyLarge)),
        ],
      ),
    );
  }
}

class _Ended extends StatelessWidget {
  const _Ended({required this.top});

  final double top;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(AppSpacing.xl, top + AppSpacing.xxxl, AppSpacing.xl, AppSpacing.xxxl),
      children: [
        Icon(Iconsax.shield_tick, size: 48, color: theme.colorScheme.primary),
        const SizedBox(height: AppSpacing.lg),
        Text('This alert has ended', textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
        const SizedBox(height: AppSpacing.sm),
        Text('It is no longer active, or it was removed by the authority that issued it.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: AppSpacing.xl),
        Center(child: FilledButton.tonal(onPressed: () => context.go(Routes.home), child: const Text('Back to home'))),
      ],
    );
  }
}
