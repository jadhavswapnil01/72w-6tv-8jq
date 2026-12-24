// lib/features/near/near_row.dart
//
// How a place near the traveller is shown everywhere: its name, the way there, whether it is open, call and go.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/place_picture.dart';
import '../../utils/app_colors.dart';
import '../feedback/helpful_bar.dart';
import '../feedback/thumbs.dart';
import '../map/way_on_map.dart';
import 'near.dart';

/// The dialer with the number filled in; nothing is called before the traveller presses the green button there.
Future<bool> openDialer(String number) => launchUrl(Uri(scheme: 'tel', path: number));

/// "180 m, 3 min walk", "Open until 10:30 pm", "4.4" as small signs under a name.
class NearFacts extends StatelessWidget {
  const NearFacts({super.key, required this.place, this.size = 12.5});

  final NearPlace place;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = place;
    final use24h = MediaQuery.maybeAlwaysUse24HourFormatOf(context) ?? false;
    final opening = p.opening(use24h: use24h);
    final open = p.hours == '24/7' ? true : p.openNow;
    final openColor = open == null
        ? AppColors.textSecondary
        : open
        ? AppColors.successText
        : AppColors.errorText;
    IconData by(int metres) => metres <= onFootMetres ? Icons.directions_walk : Iconsax.routing_2;
    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: 2,
      children: [
        if (p.fromWay case final w?) _Fact(by(p.fromMetres!), w, size, AppColors.textPrimary),
        if (p.way case final w?)
          _Fact(by(p.metres!), w, size, p.fromWay == null ? AppColors.textPrimary : AppColors.textSecondary),
        if (opening != null) _Fact(Iconsax.clock, opening, size, openColor),
        if (p.emergency) _Fact(Iconsax.hospital, 'Emergency ward', size, AppColors.errorText),
        if (p.rating case final r?)
          _Fact(
            Iconsax.star1,
            p.ratings == null ? '$r' : '$r (${_count(p.ratings!)})',
            size,
            AppColors.textSecondary,
            iconColor: AppColors.warning,
          ),
        if (p.price case final c?)
          _Fact(
            Iconsax.wallet_3,
            c == 0 ? 'Free' : '\u20b9' * c,
            size,
            AppColors.textSecondary,
            says: const ['Free', 'Cheap', 'Mid-priced', 'Expensive', 'Very expensive'][c.clamp(0, 4)],
          ),
        if (p.why case final w?) _Fact(Iconsax.heart, w, size, AppColors.textPrimary, iconColor: AppColors.primary),
      ],
    );
  }

  /// 940 · 1.2k · 14k
  static String _count(int n) => n < 1000
      ? '$n'
      : n < 9950
      ? '${(n / 1000).toStringAsFixed(1).replaceFirst('.0', '')}k'
      : '${(n / 1000).round()}k';
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.text, this.size, this.color, {this.iconColor, this.says});

  final IconData icon;
  final String text;
  final double size;
  final Color color;
  final Color? iconColor;

  /// For a screen reader, when [text] is only signs.
  final String? says;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: size + 1, color: iconColor ?? color),
      const SizedBox(width: 3),
      Flexible(
        child: Text(
          text,
          semanticsLabel: says,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: size, height: 1.35, fontWeight: FontWeight.w500, color: color),
        ),
      ),
    ],
  );
}

/// One place in a list. The row and its arrow show the way there on our map; the phone, when there is one, opens the
/// dialer.
class NearRow extends StatelessWidget {
  const NearRow({super.key, required this.place, required this.icon, this.color, this.onTap});

  final NearPlace place;
  final IconData icon;
  final Color? color;

  /// Instead of opening the way (the map shows its own card).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = place;
    return InkWell(
      onTap: onTap ?? () => WayOnMap.near(context, p),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm + 2, AppSpacing.xs, AppSpacing.sm + 2),
        child: Row(
          children: [
            SightThumb(p.picture, size: 40, large: p.photos, sign: IconDisc(icon, color: color, size: 40, iconSize: 20)),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  NearFacts(place: p),
                ],
              ),
            ),
            if (p.dial case final d?)
              IconButton(
                tooltip: 'Call ${p.name}',
                visualDensity: VisualDensity.compact,
                onPressed: () => unawaited(openDialer(d)),
                icon: Icon(Iconsax.call, size: 19, color: AppColors.primary),
              ),
            IconButton(
              tooltip: 'Way to ${p.name}',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                HapticFeedback.selectionClick();
                WayOnMap.near(context, p);
              },
              icon: Icon(Iconsax.direct_right, size: 19, color: AppColors.primary),
            ),
          ],
        ),
      ),
    );
  }
}

/// Whose places these are, and whether they were the right ones.
class NearFoot extends StatelessWidget {
  const NearFoot({super.key, required this.kind, required this.found});

  final NearKind kind;
  final NearFound found;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: NearCredit(found.credit ?? 'From the city guide')),
      HelpfulBar(
        place: SmartPlace.near,
        subject: found.flow ?? '${kind.id}-${found.places.map((p) => p.name).join('.')}',
        flowId: found.flow,
        about: kind.id,
        shown: found.flow != null
            ? null
            : () => {
                'kind': kind.id,
                'by': found.source.name,
                'places': [for (final p in found.places) {'name': p.name, 'm': p.metres, 'open': p.openNow}],
              },
      ),
    ],
  );
}

/// Google's name where its places are listed away from its map (its terms ask for it).
class NearCredit extends StatelessWidget {
  const NearCredit(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(fontSize: 12, letterSpacing: 0.1, color: AppColors.textSecondary));
}
