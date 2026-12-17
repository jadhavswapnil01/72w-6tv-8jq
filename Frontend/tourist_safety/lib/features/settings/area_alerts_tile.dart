import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/presentation.dart';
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
    builder: (context, on, _) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile(
          key: const ValueKey('area-alerts-switch'),
          value: on,
          onChanged: _loaded ? (v) => unawaited(_alerts.setEnabled(v)) : null,
          title: Text('Area alerts', style: TextStyle(color: AppColors.textPrimary)),
          subtitle: Text(
            on ? 'Trouble near you and at your next stops' : 'Off. The map still shows risk zones',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: AppSpacing.sm),
          child: Align(
            alignment: Alignment.centerLeft,
            child: DetailsLink(
              label: 'How area alerts work',
              icon: Iconsax.info_circle,
              onTap: () => unawaited(showQuickCard<void>(context, builder: (_) => const _HowItWorks())),
            ),
          ),
        ),
      ],
    ),
  );
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('How area alerts work', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      const SizedBox(height: AppSpacing.lg),
      for (final (i, (icon, title, line)) in const [
        (Iconsax.location, 'Your rough area', 'About 500 m, and your next trip stops'),
        (Iconsax.radar_2, 'Saarthi watches', 'News, traffic, police and weather updates'),
        (Iconsax.notification_bing, 'Only what matters', 'At most 3 a day, more only for danger where you are'),
        (Iconsax.trash, 'Then forgotten', 'Your area is kept for a day, never stored'),
      ].indexed)
        _Step(number: i + 1, icon: icon, title: title, line: line, last: i == 3),
    ],
  );
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.icon,
    required this.title,
    required this.line,
    required this.last,
  });

  final int number;
  final IconData icon;
  final String title;
  final String line;
  final bool last;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Column(
          children: [
            IconDisc(icon, size: 40),
            if (!last)
              Expanded(
                child: Container(
                  width: 2,
                  margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  color: AppColors.primary.withValues(alpha: 0.18),
                ),
              ),
          ],
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(top: 2, bottom: last ? 0 : AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(line, style: TextStyle(fontSize: 13.5, height: 1.35, color: AppColors.textSecondary)),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
