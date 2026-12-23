// lib/features/near/near_list.dart
//
// The places of one kind nearest to where the traveller is now, looked up when the list is shown: used by Help and by
// Home's meal button.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/location/app_location.dart';
import '../../core/location/location_service.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/loading_skeleton.dart';
import '../ai/assistant/assistant_screen.dart';
import '../location/location_switch.dart';
import '../onboarding/travel_style.dart';
import 'near.dart';
import 'near_row.dart';

/// A kind of place another screen wants shown on the map, around the traveller. The map takes it and clears it.
abstract final class NearOnMap {
  static final asked = ValueNotifier<NearKind?>(null);

  static void show(BuildContext context, NearKind kind) {
    asked.value = kind;
    GoRouter.of(context).go(Routes.map);
  }
}

class NearList extends StatefulWidget {
  const NearList({super.key, required this.kind, this.limit = 6});

  final NearKind kind;
  final int limit;

  @override
  State<NearList> createState() => _NearListState();
}

class _NearListState extends State<NearList> {
  NearFound? _found;
  String? _problem;

  /// Location is off or not allowed.
  bool _noPlace = false;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  @override
  void didUpdateWidget(NearList old) {
    super.didUpdateWidget(old);
    if (old.kind != widget.kind) unawaited(_look());
  }

  Future<void> _look({bool ask = false}) async {
    final run = ++_run;
    bool gone() => !mounted || run != _run;
    setState(() {
      _found = null;
      _problem = null;
      _noPlace = false;
    });
    if (ask) {
      if (!await LocationSwitch.instance.turnOn() || gone()) {
        if (!gone()) setState(() => _noPlace = true);
        return;
      }
      await LocationService.instance.grant(request: true);
    }
    final at = await AppLocation.here();
    if (gone()) return;
    if (at == null) {
      setState(() => _noPlace = true);
      return;
    }
    try {
      final found = await NearApi.instance.find(widget.kind, at.lat, at.lon, limit: widget.limit);
      if (!gone()) setState(() => _found = found);
    } on NearException catch (e) {
      if (!gone()) setState(() => _problem = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final k = widget.kind, found = _found;
    final Widget body;
    if (_noPlace) {
      body = _Note(
        icon: Iconsax.location_slash,
        text: 'Turn on Location to see what is near you.',
        action: 'Turn on',
        onTap: () => unawaited(_look(ask: true)),
      );
    } else if (_problem case final p?) {
      body = _Note(icon: Iconsax.cloud_cross, text: p, action: 'Try again', onTap: () => unawaited(_look()));
    } else if (found == null) {
      body = LoadingSkeleton(
        child: Column(
          children: [
            for (var i = 0; i < 3; i++)
              NearRow(
                place: const NearPlace(
                  name: 'Name of the place',
                  lat: 0,
                  lng: 0,
                  metres: 400,
                  walkMin: 6,
                  openNow: true,
                ),
                icon: k.icon,
                color: k.color,
              ),
          ],
        ),
      );
    } else if (found.places.isEmpty) {
      body = _Note(
        icon: k.icon,
        text: 'Nothing found close to you.',
        action: 'Search Maps',
        onTap: () => unawaited(
          launchUrl(
            Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': '${k.label} near me'}),
            mode: LaunchMode.externalApplication,
          ),
        ),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, p) in found.places.indexed) ...[
            if (i > 0) Divider(height: 1, indent: 60, color: scheme.outlineVariant.withValues(alpha: 0.4)),
            NearRow(place: p, icon: k.icon, color: k.color),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.sm + 2),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: NearCredit(found.credit ?? 'From the city guide'),
            ),
          ),
        ],
      );
    }
    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: AnimatedSize(
        duration: AppMotion.medium,
        curve: AppMotion.enter,
        alignment: Alignment.topCenter,
        child: body,
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text, required this.action, required this.onTap});

  final IconData icon;
  final String text;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
    child: Row(
      children: [
        IconDisc(icon, color: AppColors.textSecondary, size: 36),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 13.5, height: 1.35, color: AppColors.textPrimary)),
        ),
        TextButton(onPressed: onTap, child: Text(action)),
      ],
    ),
  );
}

/// Behind Home's "Find breakfast" (lunch, dinner): the places themselves, with what the traveller eats chosen first.
Future<void> showMealCard(BuildContext context, String meal) =>
    showQuickCard<void>(context, builder: (_) => MealCard(meal: meal));

class MealCard extends StatefulWidget {
  const MealCard({super.key, required this.meal});

  /// "breakfast", "lunch" or "dinner".
  final String meal;

  @override
  State<MealCard> createState() => _MealCardState();
}

class _MealCardState extends State<MealCard> {
  static const _kinds = [NearKind.food, NearKind.veg, NearKind.tea, NearKind.bakery];
  static const _tight = WidgetStatePropertyAll<EdgeInsetsGeometry>(EdgeInsets.symmetric(horizontal: AppSpacing.sm));

  late NearKind _kind = _start();

  static NearKind _start() {
    final diet = TravelStyle.picks.value['diet'] ?? const <String>{};
    return diet.any((d) => d != 'eats everything') ? NearKind.veg : NearKind.food;
  }

  @override
  Widget build(BuildContext context) {
    final meal = widget.meal;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${meal[0].toUpperCase()}${meal.substring(1)} near you',
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          children: [
            for (final k in _kinds)
              ChoiceChip(
                avatar: Icon(k.icon, size: 16, color: k.color),
                label: Text(k == NearKind.food ? 'All food' : k.label),
                showCheckmark: false,
                selected: _kind == k,
                onSelected: (_) {
                  HapticFeedback.selectionClick();
                  setState(() => _kind = k);
                },
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        NearList(kind: _kind, limit: 5),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                style: const ButtonStyle(padding: _tight),
                onPressed: () {
                  Navigator.pop(context);
                  NearOnMap.show(context, _kind);
                },
                icon: const Icon(Iconsax.map_1, size: 17),
                label: const FittedBox(fit: BoxFit.scaleDown, child: Text('On the map')),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: OutlinedButton.icon(
                style: const ButtonStyle(padding: _tight),
                onPressed: () {
                  Navigator.pop(context);
                  AssistantScreen.ask(
                    context,
                    'Where should I have $meal near me?${_kind == NearKind.veg ? ' Vegetarian, please.' : ''}',
                  );
                },
                icon: const Icon(Iconsax.magic_star, size: 17),
                label: const FittedBox(fit: BoxFit.scaleDown, child: Text('Ask Saarthi')),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
