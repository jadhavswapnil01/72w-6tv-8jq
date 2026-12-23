import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/ui/fold.dart';
import '../../../core/ui/presentation.dart' show InlineExpand;
import '../../../utils/app_colors.dart';
import '../../../utils/theme_manager.dart';
import '../../trips/trip_chat_card.dart';
import '../../emergency/profile_change_card.dart';
import '../../map/shown_route.dart';
import '../../map/trip_roads.dart';
import '../../map/way_on_map.dart';
import '../../near/near.dart';
import '../../near/near_row.dart';
import '../../reminders/did_card.dart';
import 'ask_card.dart';
import 'assistant_language.dart';
import 'build_in.dart';
import 'chat_actions.dart';
import 'chat_v2.dart';
import 'route_card.dart';
import 'voice_io.dart';

/// A card was changed on the phone. [summary] (in words) goes to the server so the next answer
/// knows; null for changes only the phone needs to keep (a ticked checklist item).
typedef CardChanged =
    void Function(Map<String, Object?> card, {String? summary});

/// The server's Material icon names, as Flutter icons (cards never carry emojis).
IconData cardIcon(Object? name) => switch ('$name') {
  'local_hospital' => Icons.local_hospital_outlined,
  'medical_services' => Icons.medical_services_outlined,
  'local_police' => Icons.local_police_outlined,
  'local_pharmacy' => Icons.local_pharmacy_outlined,
  'local_atm' => Icons.local_atm_outlined,
  'wc' => Icons.wc,
  'local_gas_station' => Icons.local_gas_station_outlined,
  'info' => Icons.info_outline,
  'speed' => Icons.speed_outlined,
  'phone_android' => Icons.phone_android_outlined,
  'straighten' => Icons.straighten_outlined,
  'directions_bus' => Icons.directions_bus_outlined,
  'storefront' => Icons.storefront_outlined,
  'temple_hindu' => Icons.temple_hindu_outlined,
  'landscape' => Icons.landscape_outlined,
  'museum' => Icons.museum_outlined,
  'pets' => Icons.pets_outlined,
  'park' => Icons.park_outlined,
  'forest' => Icons.forest_outlined,
  'account_balance' => Icons.account_balance_outlined,
  'attractions' => Icons.attractions_outlined,
  'hotel' => Icons.hotel_outlined,
  'restaurant' => Icons.restaurant_outlined,
  'back_hand' => Icons.back_hand_outlined,
  'front_hand' => Icons.front_hand_outlined,
  'campaign' => Icons.campaign_outlined,
  'currency_rupee' => Icons.currency_rupee,
  'flood' => Icons.flood_outlined,
  'gpp_maybe' => Icons.gpp_maybe_outlined,
  'groups' => Icons.groups_outlined,
  'landslide' => Icons.landslide_outlined,
  'local_fire_department' => Icons.local_fire_department_outlined,
  'masks' => Icons.masks_outlined,
  'nights_stay' => Icons.nights_stay_outlined,
  'traffic' => Icons.traffic_outlined,
  'verified_user' => Icons.verified_user_outlined,
  'warning' => Icons.warning_amber_rounded,
  'thunderstorm' => Icons.thunderstorm_outlined,
  'ac_unit' => Icons.ac_unit,
  'rainy' => Icons.umbrella_outlined,
  'foggy' => Icons.foggy,
  'air' => Icons.air,
  'partly_cloudy_day' => Icons.wb_cloudy_outlined,
  'cloud' => Icons.cloud_outlined,
  'clear_day' => Icons.wb_sunny_outlined,
  'clear_night' => Icons.nightlight_outlined,
  'break' || 'lunch' => Icons.restaurant_outlined,
  'event' => Icons.event_outlined,
  'flight_land' => Icons.flight_land,
  'shopping_bag' => Icons.shopping_bag_outlined,
  'health_and_safety' => Icons.health_and_safety_outlined,
  'handshake' => Icons.handshake_outlined,
  'sell' => Icons.sell_outlined,
  'receipt_long' => Icons.receipt_long_outlined,
  'payments' => Icons.payments_outlined,
  'route' => Icons.route_outlined,
  'alt_route' => Icons.alt_route,
  'location_off' => Icons.location_off_outlined,
  'flight' => Icons.flight_outlined,
  'two_wheeler' => Icons.two_wheeler_outlined,
  'directions_car' => Icons.directions_car_outlined,
  'local_taxi' => Icons.local_taxi_outlined,
  'car_rental' => Icons.car_rental_outlined,
  'electric_rickshaw' => Icons.electric_rickshaw_outlined,
  'subway' => Icons.subway_outlined,
  'directions_boat' => Icons.directions_boat_outlined,
  'event_busy' => Icons.event_busy_outlined,
  // Key points in the city guide (server kb/guide.py POINT_ICONS).
  'schedule' => Icons.schedule,
  'directions_walk' => Icons.directions_walk,
  'train' => Icons.train_outlined,
  'lightbulb' => Icons.lightbulb_outline,
  'call' => Icons.call_outlined,
  'confirmation_number' => Icons.confirmation_number_outlined,
  'checkroom' => Icons.checkroom_outlined,
  'photo_camera' => Icons.photo_camera_outlined,
  'wifi' => Icons.wifi,
  // Guided tours (server kb/tour.py ICONS).
  'church' => Icons.church_outlined,
  'mosque' => Icons.mosque_outlined,
  'castle' => Icons.castle_outlined,
  'palette' => Icons.palette_outlined,
  'history_edu' => Icons.history_edu_outlined,
  'architecture' => Icons.architecture_outlined,
  'menu_book' => Icons.menu_book_outlined,
  'water' => Icons.water_outlined,
  'star' => Icons.star_outline,
  'visibility' => Icons.visibility_outlined,
  'local_florist' => Icons.local_florist_outlined,
  'terrain' => Icons.terrain_outlined,
  'music_note' => Icons.music_note_outlined,
  _ => Icons.place_outlined,
};

String _km(Object? meters) {
  if (meters is! num) return '';
  return meters < 1000
      ? '${(meters / 10).round() * 10} m'
      : '${(meters / 1000).toStringAsFixed(meters < 10000 ? 1 : 0)} km';
}

String? _s(Object? v) => v == null || '$v'.trim().isEmpty ? null : '$v'.trim();

List<Map<String, Object?>> _maps(Object? v) => [
  for (final x in (v as List? ?? const []).whereType<Map>())
    x.cast<String, Object?>(),
];

/// The place a search was asked to look around, or a whole [town]; null when it was around them.
({String name, bool town})? _around(Map<String, Object?> list) {
  final a = list['around'];
  final name = a is Map ? _s(a['name']) : null;
  return name == null ? null : (name: name, town: (a as Map)['town'] == true);
}

/// The answer to a search, not places it only names.
bool _searched(Map<String, Object?> list) => list['credit'] != null || list['kind'] != null;

/// The cards and buttons under an online answer.
class ChatCards extends StatelessWidget {
  const ChatCards({
    super.key,
    required this.cards,
    required this.actions,
    required this.onChanged,
    this.onReply,
    this.showSources = true,
    this.since,
  });

  final List<Map<String, Object?>> cards;
  final List<ChatAction> actions;
  final CardChanged onChanged;

  /// Sends a message as the traveller's own (an answer picked on a question card).
  final ValueChanged<String>? onReply;

  /// False where the answer's deck above the reply already lists them.
  final bool showSources;

  /// When they came, if that was just now: then they build themselves one after the other.
  final DateTime? since;

  @override
  Widget build(BuildContext context) {
    final sources = showSources ? cards.where((c) => c['type'] == 'source_list') : const <Map<String, Object?>>[];
    final shown = [for (final c in cards) if (c['type'] != 'source_list') c];
    final go = _goTo(shown);
    var place = 0;
    Widget part(Widget child) => BuildIn(since: since, place: place++, child: child);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: math.min(MediaQuery.sizeOf(context).width * 0.9, 440),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (go != null) part(_NavCard(place: go.place, title: go.title)),
          for (final c in shown)
            if (!identical(c, go?.card) || c['type'] != 'place_list' || _maps(c['items']).length > 1)
              part(
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: _card(context, c, first: identical(c, go?.card)),
                ),
              ),
          if (actions.isNotEmpty)
            part(
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: ActionButtons(actions: actions, cards: cards),
              ),
            ),
          for (final c in sources) part(_SourceList(card: c)),
        ],
      ),
    );
  }

  /// The place to offer a way to and the card it is on: the first of a list of places, or a single place, unless a route
  /// is already shown. A search for something near says what the first one is.
  static ({NearPlace place, Map<String, Object?> card, String? title})? _goTo(List<Map<String, Object?>> shown) {
    if (shown.any((c) => c['type'] == 'route_compare' || c['type'] == 'fare_check')) return null;
    for (final c in shown) {
      if (c['type'] == 'place_list') {
        final first = _maps(c['items']).firstOrNull;
        if (first == null || _s(first['name']) == null || first['lat'] == null) continue;
        final place = NearPlace.fromJson(first);
        return (place: place, card: c, title: _firstIs(c, place));
      }
      if (c['type'] == 'place_card' && _s(c['name']) != null) return (place: NearPlace.fromJson(c), card: c, title: null);
    }
    return null;
  }

  /// What the first place of a search is to them. Only what is a walk away is called near.
  static String? _firstIs(Map<String, Object?> list, NearPlace p) {
    if (!_searched(list)) return null;
    final around = _around(list);
    if (around != null && around.town) return 'Well rated in ${around.name}';
    if (list['closest'] != false) return around == null ? 'Nearest' : 'Nearest to ${around.name}';
    final m = around == null ? p.metres : p.fromMetres;
    if (m == null) return null;
    if (m <= onFootMetres) return 'Near ${around?.name ?? 'you'}';
    return around == null ? 'A ride away' : 'A ride from ${around.name}';
  }

  /// [first]: the big card above already shows the first place of this card.
  Widget _card(BuildContext context, Map<String, Object?> c, {bool first = false}) =>
      switch (c['type']) {
        'place_card' => _PlaceCard(card: c, cards: cards),
        'place_list' => _PlaceList(card: c, skipFirst: first),
        'map_preview' => _MapPreview(card: c),
        'safety_brief' => _SafetyBrief(card: c),
        'weather_strip' => _WeatherStrip(card: c),
        'day_timeline' => _DayTimeline(card: c, onChanged: onChanged),
        'checklist' => _Checklist(card: c, onChanged: onChanged),
        'phrase_card' => _PhraseCard(card: c),
        'trip_change' => TripChangeCard(card: c, onChanged: onChanged),
        'profile_change' => ProfileChangeCard(card: c, onChanged: onChanged),
        'tour_card' => _TourCard(card: c),
        'fare_check' => FareCheckCard(card: c),
        'route_compare' => RouteCompareCard(card: c),
        'price_check' => PriceCheckCard(card: c),
        'did' => DidCard(card: c, onChanged: onChanged),
        'ask' => AskCard(card: c, onChanged: onChanged, onReply: onReply),
        _ => _Shell(
          child: Text(
            _s(c['fallback']) ?? '',
            style: TextStyle(fontSize: 13.5, color: AppColors.textPrimary),
          ),
        ),
      };
}

/// The way to the place the answer is about: the one card that is always worth having under the reply.
class _NavCard extends StatelessWidget {
  const _NavCard({required this.place, this.title});

  final NearPlace place;

  /// "Nearest", when the answer searched for one.
  final String? title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.sm),
    child: Container(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.09),
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title case final t?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(t, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.primary)),
                  ),
                Text(
                  place.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, height: 1.25, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 3),
                NearFacts(place: place),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          if (place.dial case final d?) ...[
            IconButton.outlined(
              tooltip: 'Call ${place.name}',
              onPressed: () => unawaited(openDialer(d)),
              icon: Icon(Iconsax.call, size: 18, color: AppColors.primary),
              style: IconButton.styleFrom(side: BorderSide(color: AppColors.primary.withValues(alpha: 0.35))),
            ),
            const SizedBox(width: AppSpacing.xs),
          ],
          FilledButton.icon(
            onPressed: () {
              HapticFeedback.selectionClick();
              WayOnMap.near(context, place);
            },
            icon: const Icon(Iconsax.direct_right, size: 17),
            label: const Text('Go'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
          ),
        ],
      ),
    ),
  );
}

/// The frame every card shares: surface, hairline border, rounded corners.
class _Shell extends StatelessWidget {
  const _Shell({required this.child, this.padding, this.accent});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  /// A coloured left edge (safety level).
  final Color? accent;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: AppRadii.lgAll,
      border: Border.all(color: accent ?? AppColors.border),
    ),
    child: Padding(
      padding: padding ?? const EdgeInsets.all(AppSpacing.md),
      child: child,
    ),
  );
}

/// Saarthi's guided tour of a place: what it covers, then "Start the tour".
class _TourCard extends StatelessWidget {
  const _TourCard({required this.card});

  final Map<String, Object?> card;

  @override
  Widget build(BuildContext context) {
    final id = card['place_id'];
    final stops = [for (final s in (card['stops'] as List?) ?? const []) '$s'];
    final meta = [
      if (stops.isNotEmpty) '${stops.length} stops',
      ?_s(card['time_needed']),
      ?_s(card['era']),
    ].join('  ·  ');
    return _Shell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _IconTile(cardIcon(card['icon'])),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'GUIDED TOUR',
                      style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 0.7,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                    Text(
                      _s(card['name']) ?? 'This place',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    if (meta.isNotEmpty)
                      Text(
                        meta,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (_s(card['hook']) case final h?) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              h,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.35,
                color: AppColors.textPrimary,
              ),
            ),
          ],
          if (stops.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            for (final (i, s) in stops.take(4).indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        s,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (stops.length > 4)
              Text(
                'and ${stops.length - 4} more',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
          ],
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: id is num
                  ? () => unawaited(context.push(Routes.tour(id.toInt())))
                  : null,
              icon: const Icon(Iconsax.headphone, size: 18),
              label: Text(
                card['ready'] == true ? 'Start the tour' : 'Prepare the tour',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile(this.icon, {this.color, this.size = 40});

  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.primary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: AppRadii.mdAll,
      ),
      child: Icon(icon, size: size * 0.5, color: c),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text, {this.subtitle});

  final String text;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: AppColors.textPrimary,
        ),
      ),
      if (subtitle != null)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            subtitle!,
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
        ),
    ],
  );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.icon, this.label, this.value);

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.sm),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: AppColors.textSecondary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$label  ',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
                TextSpan(
                  text: value,
                  style: TextStyle(color: AppColors.textPrimary),
                ),
              ],
            ),
            style: const TextStyle(fontSize: 13, height: 1.35),
          ),
        ),
      ],
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text, {required this.warning});

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final c = warning ? AppColors.warningText : AppColors.primary;
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm + 2,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.08),
        borderRadius: AppRadii.mdAll,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            warning ? Iconsax.warning_2 : Iconsax.lamp_on,
            size: 16,
            color: c,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------------------------- places

class _PlaceCard extends StatefulWidget {
  const _PlaceCard({required this.card, required this.cards});

  final Map<String, Object?> card;
  final List<Map<String, Object?>> cards;

  @override
  State<_PlaceCard> createState() => _PlaceCardState();
}

class _PlaceCardState extends State<_PlaceCard> {
  bool _facts = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.card;
    final name = _s(c['name']) ?? 'Place';
    final category = _s(c['category'])?.replaceAll('_', ' ');
    final facts = _maps(c['facts']);
    final tips = [for (final t in (c['tips'] as List? ?? const [])) '$t'];
    final warnings = [
      for (final t in (c['warnings'] as List? ?? const [])) '$t',
    ];
    final phone = _s(c['phone']);
    final rows = <Widget>[
      if (_s(c['hours']) case final v?) _InfoRow(Iconsax.clock, 'Open', v),
      if (_s(c['tickets']) case final v?) _InfoRow(Iconsax.ticket, 'Tickets', v),
      if (_s(c['time_needed']) case final v?) _InfoRow(Iconsax.timer_1, 'Time needed', v),
      if (_s(c['best_time']) case final v?) _InfoRow(Iconsax.sun_1, 'Best time', v),
      if (_s(c['how_to_reach']) case final v?) _InfoRow(Iconsax.bus, 'Getting there', v),
    ];
    final more = (rows.length > 2 ? rows.length - 2 : 0) + tips.length + facts.length;
    return _Shell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _IconTile(cardIcon(c['icon'])),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: _Title(
                  name,
                  subtitle: category == null
                      ? null
                      : '${category[0].toUpperCase()}${category.substring(1)}',
                ),
              ),
            ],
          ),
          if (_s(c['summary']) case final summary?)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm + 2),
              child: InlineExpand(
                text: summary,
                collapsedLines: 2,
                style: TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.textPrimary),
              ),
            ),
          // The first two facts at a glance; the rest, the tips and what Saarthi knows open on a tap.
          for (final r in rows.take(2)) r,
          for (final w in warnings) _Note(w, warning: true),
          if (more > 0) ...[
            const SizedBox(height: AppSpacing.xs),
            InkWell(
              borderRadius: AppRadii.smAll,
              onTap: () => setState(() => _facts = !_facts),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Row(
                  children: [
                    Icon(Iconsax.document_text, size: 16, color: AppColors.primary),
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      _facts ? 'Show less' : 'More about this place',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primary),
                    ),
                    const Spacer(),
                    AnimatedRotation(
                      turns: _facts ? 0.5 : 0,
                      duration: AppMotion.short,
                      child: Icon(Iconsax.arrow_down_1, size: 16, color: AppColors.primary),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: AppMotion.medium,
              curve: AppMotion.standard,
              alignment: Alignment.topCenter,
              child: _facts
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final r in rows.skip(2)) r,
                        for (final t in tips) _Note(t, warning: false),
                        for (final f in facts) _Fact(fact: f),
                      ],
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              _SmallButton(
                icon: Iconsax.routing_2,
                label: 'Directions',
                onTap: () => runChatAction(
                  context,
                  ChatAction(
                    id: 'card',
                    kind: 'open_map',
                    label: 'Directions',
                    params: {'place': name},
                    confirm: false,
                  ),
                  cards: widget.cards,
                ),
              ),
              if (phone != null)
                _SmallButton(
                  icon: Iconsax.call,
                  label: 'Call',
                  onTap: () => runChatAction(
                    context,
                    ChatAction(
                      id: 'card',
                      kind: 'call',
                      label: 'Call',
                      params: {'number': phone},
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.fact});

  final Map<String, Object?> fact;

  @override
  Widget build(BuildContext context) {
    final seen = _s(fact['seen']);
    final n = fact['sources'];
    final disputed = fact['conflicting'] == true;
    final meta = [
      if (seen != null) 'as of $seen',
      if (n is num && n > 1) '$n sources',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                color: disputed ? AppColors.warning : AppColors.textHint,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _s(fact['text']) ?? '',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: AppColors.textPrimary,
                  ),
                ),
                if (meta.isNotEmpty || disputed)
                  Text(
                    [
                      if (disputed) 'Sources disagree',
                      if (meta.isNotEmpty) meta,
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: disputed
                          ? AppColors.warningText
                          : AppColors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SmallButton extends StatelessWidget {
  const _SmallButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: () {
      HapticFeedback.selectionClick();
      onTap();
    },
    icon: Icon(icon, size: 16),
    label: Text(label),
    style: OutlinedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      minimumSize: const Size(0, 36),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      shape: const RoundedRectangleBorder(borderRadius: AppRadii.pillAll),
    ),
  );
}

/// Places near the traveller or named in the answer, a row each: three at once, the rest on a tap.
class _PlaceList extends StatefulWidget {
  const _PlaceList({required this.card, this.skipFirst = false});

  final Map<String, Object?> card;

  /// The big card above shows the first one.
  final bool skipFirst;

  @override
  State<_PlaceList> createState() => _PlaceListState();
}

class _PlaceListState extends State<_PlaceList> {
  static const _short = 3;
  bool _all = false;

  /// "Others near you" stands only over places that are a walk away.
  String _title(List<NearPlace> items) {
    if (!widget.skipFirst) return _s(widget.card['title']) ?? 'Places';
    final around = _around(widget.card);
    if (around != null && around.town) return 'Others in ${around.name}';
    final near = items.every((p) => switch (around == null ? p.metres : p.fromMetres) {
      final m? => m <= onFootMetres,
      null => false,
    });
    if (around != null) return 'Others ${near ? 'near' : 'around'} ${around.name}';
    return near && _searched(widget.card) ? 'Others near you' : 'More places';
  }

  @override
  Widget build(BuildContext context) {
    final icons = _maps(widget.card['items']).skip(widget.skipFirst ? 1 : 0).toList();
    final items = icons.map(NearPlace.fromJson).toList();
    final shown = _all || items.length <= _short + 1 ? items.length : _short;
    final kind = NearKind.of(widget.card['kind']);
    final credit = _s(widget.card['credit']);
    return _Shell(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _title(items),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                  ),
                  if (credit != null) NearCredit(credit),
                ],
              ),
            ),
            AnimatedSize(
              duration: AppMotion.medium,
              curve: AppMotion.standard,
              alignment: Alignment.topCenter,
              child: Column(
                children: [
                  for (var i = 0; i < shown; i++)
                    NearRow(place: items[i], icon: kind?.icon ?? cardIcon(icons[i]['icon']), color: kind?.color),
                ],
              ),
            ),
            if (shown < items.length)
              InkWell(
                onTap: () => setState(() => _all = true),
                child: SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: Center(
                    child: Text(
                      'Show ${items.length - shown} more',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primary),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------- map

class _MapPreview extends StatelessWidget {
  const _MapPreview({required this.card});

  final Map<String, Object?> card;

  static Future<String?>? _style;
  static bool? _styleDark;

  static Future<String?> _loadStyle() {
    final dark = ThemeManager().isDarkMode;
    if (_style == null || _styleDark != dark) {
      _styleDark = dark;
      _style = rootBundle
          .loadString(
            dark ? 'assets/map_style_dark.json' : 'assets/map_style.json',
          )
          .then<String?>((s) => s, onError: (_) => null);
    }
    return _style!;
  }

  List<LatLng> get _points => [
    for (final p in _maps(card['pins']))
      if (p['lat'] is num && p['lng'] is num)
        LatLng((p['lat']! as num).toDouble(), (p['lng']! as num).toDouble()),
  ];

  CameraPosition _camera() {
    final pts = _points;
    final c = (card['center'] as Map?)?.cast<String, Object?>();
    var center = pts.isNotEmpty
        ? LatLng(
            pts.map((p) => p.latitude).reduce((a, b) => a + b) / pts.length,
            pts.map((p) => p.longitude).reduce((a, b) => a + b) / pts.length,
          )
        : const LatLng(20.6, 78.9);
    if (c != null && c['lat'] is num && c['lng'] is num && pts.length < 2) {
      center = LatLng(
        (c['lat']! as num).toDouble(),
        (c['lng']! as num).toDouble(),
      );
    }
    var span = 0.01;
    for (final p in pts) {
      span = math.max(span, (p.latitude - center.latitude).abs() * 2);
      span = math.max(span, (p.longitude - center.longitude).abs() * 2);
    }
    final zoom = (math.log(360 / (span * 1.6)) / math.ln2).clamp(8.0, 15.5);
    return CameraPosition(target: center, zoom: zoom);
  }

  /// On our own map: one place with the way there, or the places of a day in their order.
  void _open(BuildContext context) {
    final stops = <RouteStop>[
      for (final p in _maps(card['pins']))
        if (p['lat'] is num && p['lng'] is num)
          (
            at: LatLng((p['lat']! as num).toDouble(), (p['lng']! as num).toDouble()),
            name: _s(p['label'])?.replaceFirst(RegExp(r'^\d+\.\s*'), '') ?? 'Place',
          ),
    ];
    if (stops.isEmpty) return;
    if (stops.length == 1) {
      final s = stops.single;
      return WayOnMap.show(context, s.name, lat: s.at.latitude, lng: s.at.longitude);
    }
    final day = ShownRoute.day(_s(card['title']) ?? 'The way', stops);
    WayOnMap.route(context, day);
    unawaited(
      TripRoads.instance
          .legs([for (var i = 0; i + 1 < stops.length; i++) (a: stops[i].at, b: stops[i + 1].at)])
          .then((legs) {
            if (identical(ShownRoute.current.value, day)) ShownRoute.current.value = day.onRoads(legs);
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pins = _maps(card['pins']);
    final line = [
      for (final p in (card['line'] as List? ?? const []).whereType<List>())
        if (p.length >= 2 && p[0] is num && p[1] is num)
          LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()),
    ];
    final title = _s(card['title']);
    return _Shell(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 170,
            child: Stack(
              children: [
                FutureBuilder<String?>(
                  future: _loadStyle(),
                  builder: (context, snap) => GoogleMap(
                    initialCameraPosition: _camera(),
                    // A picture of the map, cheap enough to sit in a chat list.
                    liteModeEnabled: true,
                    style: snap.data,
                    mapToolbarEnabled: false,
                    zoomControlsEnabled: false,
                    myLocationButtonEnabled: false,
                    markers: {
                      for (final (i, p) in pins.indexed)
                        if (p['lat'] is num && p['lng'] is num)
                          Marker(
                            markerId: MarkerId('p$i'),
                            position: LatLng(
                              (p['lat']! as num).toDouble(),
                              (p['lng']! as num).toDouble(),
                            ),
                            infoWindow: InfoWindow(title: _s(p['label'])),
                          ),
                    },
                    polylines: {
                      if (line.length >= 2)
                        Polyline(
                          polylineId: const PolylineId('route'),
                          points: line,
                          width: 4,
                          color: AppColors.primary,
                        ),
                    },
                  ),
                ),
                Positioned.fill(
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(onTap: () => _open(context)),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.sm,
              AppSpacing.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title ?? (pins.length == 1 ? 'On the map' : 'The route'),
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _open(context),
                  icon: const Icon(Iconsax.map_1, size: 16),
                  label: Text(pins.length > 1 ? 'Open route' : 'Open map'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------------------------- safety

class _SafetyBrief extends StatelessWidget {
  const _SafetyBrief({required this.card});

  final Map<String, Object?> card;

  static (Color, String, IconData) _look(String level) => switch (level) {
    'danger' => (AppColors.errorText, 'Danger', Iconsax.danger),
    'avoid' => (const Color(0xFFEA580C), 'Best avoided', Iconsax.shield_cross),
    'caution' => (AppColors.warningText, 'Take care', Iconsax.shield_search),
    _ => (AppColors.successText, 'All clear', Iconsax.shield_tick),
  };

  @override
  Widget build(BuildContext context) {
    final (color, label, icon) = _look(_s(card['level']) ?? 'clear');
    final points = _maps(card['points']);
    final zones = _maps(card['zones']);
    return _Shell(
      accent: color.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _IconTile(icon, color: color),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: AppRadii.pillAll,
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: color,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _s(card['headline']) ?? '',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (points.isNotEmpty) const SizedBox(height: AppSpacing.xs),
          for (final p in points)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    cardIcon(p['icon']),
                    size: 17,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      _s(p['text']) ?? '',
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (zones.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Divider(height: 1, color: AppColors.divider),
            for (final z in zones.take(4))
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _look(_s(z['level']) ?? 'caution').$1,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        _s(z['title']) ?? 'Zone',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      [
                        ?_s(z['when']),
                        if (_km(z['distance_m']) case final d when d.isNotEmpty)
                          d,
                      ].join(' · '),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------------------------ weather

class _WeatherStrip extends StatelessWidget {
  const _WeatherStrip({required this.card});

  final Map<String, Object?> card;

  static String _deg(Object? v) => v is num ? '${v.round()}°' : '--';

  static (Color, String) _aqiLook(num aqi) => switch (aqi) {
    <= 50 => (AppColors.successText, 'Good'),
    <= 100 => (const Color(0xFF65A30D), 'Satisfactory'),
    <= 200 => (AppColors.warningText, 'Moderate'),
    <= 300 => (const Color(0xFFEA580C), 'Poor'),
    _ => (AppColors.errorText, 'Very poor'),
  };

  @override
  Widget build(BuildContext context) {
    final now = (card['now'] as Map?)?.cast<String, Object?>() ?? const {};
    final hours = _maps(card['hours']);
    final aqi = (card['aqi'] as Map?)?.cast<String, Object?>();
    final aqiValue = aqi?['aqi'];
    final details = [
      if (now['feels_c'] is num) 'Feels ${_deg(now['feels_c'])}',
      if (now['rain_pct'] is num) 'Rain ${now['rain_pct']}%',
      if (now['wind_kmh'] is num)
        'Wind ${(now['wind_kmh']! as num).round()} km/h',
    ].join(' · ');
    return _Shell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(cardIcon(now['icon']), size: 36, color: AppColors.primary),
              const SizedBox(width: AppSpacing.md),
              Text(
                _deg(now['temp_c']),
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [?_s(now['text']), ?_s(card['place'])].join(', '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    if (details.isNotEmpty)
                      Text(
                        details,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (aqiValue is num) ...[
            const SizedBox(height: AppSpacing.sm),
            Builder(
              builder: (context) {
                final (color, label) = _aqiLook(aqiValue);
                return Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: AppRadii.pillAll,
                      ),
                      child: Text(
                        'Air ${aqiValue.round()} · ${_s(aqi?['category']) ?? label}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: color,
                        ),
                      ),
                    ),
                    if (_s(aqi?['advice']) case final advice?) ...[
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          advice,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
          if (hours.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              height: 78,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: hours.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(width: AppSpacing.xs),
                itemBuilder: (context, i) {
                  final h = hours[i];
                  final hour = h['hour'];
                  final label = hour is num
                      ? MaterialLocalizations.of(context)
                            .formatTimeOfDay(
                              TimeOfDay(hour: hour.toInt() % 24, minute: 0),
                            )
                            .replaceAll(':00', '')
                      : _s(h['time']) ?? '';
                  final rain = h['rain_pct'];
                  return Container(
                    width: 54,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceVariant,
                      borderRadius: AppRadii.mdAll,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 10.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        Icon(
                          cardIcon(h['icon']),
                          size: 18,
                          color: AppColors.textPrimary,
                        ),
                        Text(
                          _deg(h['temp_c']),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        if (rain is num && rain >= 20)
                          Text(
                            '$rain%',
                            style: TextStyle(
                              fontSize: 9.5,
                              color: AppColors.info,
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------------------------- day plan

/// Minutes between two places on the same rules as the server's planner: walk under 1.2 km,
/// otherwise a ride at city speed plus time to find one.
int _travelMinutes(Map<String, Object?> a, Map<String, Object?> b) {
  final la = a['lat'], lo = a['lng'], lb = b['lat'], lob = b['lng'];
  if (la is! num || lo is! num || lb is! num || lob is! num) return 15;
  const r = 6371.0;
  double rad(num d) => d * math.pi / 180;
  final dl = rad(lb - la), dn = rad(lob - lo);
  final h =
      math.pow(math.sin(dl / 2), 2) +
      math.cos(rad(la)) * math.cos(rad(lb)) * math.pow(math.sin(dn / 2), 2);
  final km = 2 * r * math.asin(math.sqrt(h)) * 1.3;
  return km < 1.2 ? (km / 4.5 * 60).round() + 2 : (km / 20 * 60).round() + 8;
}

int? _minutes(Object? hm) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch('${hm ?? ''}');
  return m == null ? null : int.parse(m[1]!) * 60 + int.parse(m[2]!);
}

String _hm(int minutes) {
  final m = minutes % (24 * 60);
  return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
}

/// Times again after the traveller reordered or removed stops: the first stop keeps its start,
/// every stop keeps its length, travel between stops is estimated afresh.
List<Map<String, Object?>> retimeStops(List<Map<String, Object?>> stops) {
  if (stops.isEmpty) return stops;
  var clock = _minutes(stops.first['start']) ?? 9 * 60;
  final out = <Map<String, Object?>>[];
  Map<String, Object?>? prev;
  for (final s in stops) {
    final start0 = _minutes(s['start']), end0 = _minutes(s['end']);
    final length = start0 != null && end0 != null && end0 > start0
        ? end0 - start0
        : 45;
    int? travel;
    String? mode;
    if (prev != null && s['kind'] != 'break' && prev['kind'] != 'break') {
      travel = _travelMinutes(prev, s);
      mode = travel <= 20 ? 'walk' : 'ride';
      clock += travel;
    }
    out.add({
      ...s,
      'start': _hm(clock),
      'end': _hm(clock + length),
      'travel_min': travel,
      'mode': mode,
    });
    clock += length;
    prev = s;
  }
  return out;
}

class _DayTimeline extends StatefulWidget {
  const _DayTimeline({required this.card, required this.onChanged});

  final Map<String, Object?> card;
  final CardChanged onChanged;

  @override
  State<_DayTimeline> createState() => _DayTimelineState();
}

class _DayTimelineState extends State<_DayTimeline> {
  /// A day opens as its first three stops; the rest unfold on a tap.
  static const _peek = 3;
  bool _all = false;

  Map<String, Object?> get card => widget.card;
  CardChanged get onChanged => widget.onChanged;

  Future<void> _edit(BuildContext context) async {
    final stops = _maps(card['stops']);
    final edited = await showModalBottomSheet<List<Map<String, Object?>>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _TimelineEditor(stops: stops),
    );
    if (edited == null) return;
    final names = [for (final s in stops) '${s['name']}'];
    final kept = [for (final s in edited) '${s['name']}'];
    final removed = names.where((n) => !kept.contains(n)).toList();
    final retimed = retimeStops(edited);
    final summary = [
      'Changed the day plan "${card['title'] ?? 'Day plan'}"',
      if (removed.isNotEmpty) 'removed ${removed.join(', ')}',
      'now: ${[for (final s in retimed) '${s['start']} ${s['name']}'].join('; ')}',
    ].join('; ');
    onChanged({...card, 'stops': retimed}, summary: summary);
  }

  @override
  Widget build(BuildContext context) {
    final stops = _maps(card['stops']);
    final notes = [for (final n in (card['notes'] as List? ?? const [])) '$n'];
    return _Shell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _IconTile(Iconsax.calendar_1, size: 36),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: _Title(
                  _s(card['title']) ?? 'Day plan',
                  subtitle: _s(card['date']),
                ),
              ),
              if (card['editable'] == true && stops.length > 1)
                TextButton.icon(
                  onPressed: () => _edit(context),
                  icon: const Icon(Iconsax.edit_2, size: 16),
                  label: const Text('Edit'),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final (i, s) in stops.take(_all ? stops.length : _peek).indexed)
            _TimelineStop(stop: s, last: i == (_all ? stops.length : math.min(_peek, stops.length)) - 1),
          if (stops.length > _peek)
            InkWell(
              borderRadius: AppRadii.smAll,
              onTap: () => setState(() => _all = !_all),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Row(
                  children: [
                    Icon(_all ? Iconsax.arrow_up_2 : Iconsax.arrow_down_1, size: 16, color: AppColors.primary),
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      _all ? 'Show fewer stops' : 'Show all ${stops.length} stops',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primary),
                    ),
                  ],
                ),
              ),
            ),
          if (_all || stops.length <= _peek) for (final n in notes) _Note(n, warning: false),
        ],
      ),
    );
  }
}

class _TimelineStop extends StatelessWidget {
  const _TimelineStop({required this.stop, required this.last});

  final Map<String, Object?> stop;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final isBreak = stop['kind'] == 'break';
    final travel = stop['travel_min'];
    final mode = _s(stop['mode']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (travel is num && travel > 0)
          Padding(
            padding: const EdgeInsets.only(left: 52, bottom: 4),
            child: Row(
              children: [
                Icon(
                  mode == 'walk' ? Icons.directions_walk : Icons.local_taxi,
                  size: 14,
                  color: AppColors.textHint,
                ),
                const SizedBox(width: 4),
                Text(
                  '${travel.round()} min ${mode == 'walk' ? 'walk' : 'by road'}',
                  style: TextStyle(fontSize: 11.5, color: AppColors.textHint),
                ),
              ],
            ),
          ),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 44,
                child: Text(
                  _s(stop['start']) ?? '',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Column(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    margin: const EdgeInsets.only(top: 3),
                    decoration: BoxDecoration(
                      color: isBreak ? AppColors.surface : AppColors.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.primary, width: 2),
                    ),
                  ),
                  if (!last)
                    Expanded(
                      child: Container(
                        width: 2,
                        color: AppColors.primary.withValues(alpha: 0.25),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            cardIcon(isBreak ? 'break' : stop['icon']),
                            size: 15,
                            color: AppColors.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _s(stop['name']) ?? '',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        [
                          if (_s(stop['end']) case final end?) 'until $end',
                          ?_s(stop['note']),
                        ].join(' · '),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TimelineEditor extends StatefulWidget {
  const _TimelineEditor({required this.stops});

  final List<Map<String, Object?>> stops;

  @override
  State<_TimelineEditor> createState() => _TimelineEditorState();
}

class _TimelineEditorState extends State<_TimelineEditor> {
  late final List<Map<String, Object?>> _stops = List.of(widget.stops);

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.75,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.xs,
            ),
            child: Text(
              'Edit the day',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: Text(
              'Drag to change the order, or remove a stop. Times are worked out again.',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Flexible(
            child: ReorderableListView.builder(
              shrinkWrap: true,
              itemCount: _stops.length,
              onReorderItem: (from, to) =>
                  setState(() => _stops.insert(to, _stops.removeAt(from))),
              itemBuilder: (context, i) {
                final s = _stops[i];
                return ListTile(
                  key: ValueKey('${s['name']}-$i'),
                  leading: Icon(
                    cardIcon(s['kind'] == 'break' ? 'break' : s['icon']),
                  ),
                  title: Text(_s(s['name']) ?? ''),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Remove',
                        icon: Icon(
                          Iconsax.trash,
                          size: 18,
                          color: AppColors.errorText,
                        ),
                        onPressed: _stops.length <= 1
                            ? null
                            : () => setState(() => _stops.removeAt(i)),
                      ),
                      ReorderableDragStartListener(
                        index: i,
                        child: const Padding(
                          padding: EdgeInsets.all(AppSpacing.sm),
                          child: Icon(Icons.drag_handle),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context, _stops),
                child: const Text('Save the plan'),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------- checklist and phrases

class _Checklist extends StatelessWidget {
  const _Checklist({required this.card, required this.onChanged});

  final Map<String, Object?> card;
  final CardChanged onChanged;

  @override
  Widget build(BuildContext context) {
    final items = _maps(card['items']);
    final done = items.where((i) => i['done'] == true).length;
    return _Shell(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _IconTile(Iconsax.task_square, size: 36),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: _Title(
                  _s(card['title']) ?? 'Checklist',
                  subtitle: '$done of ${items.length} done',
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          for (final (i, it) in items.indexed)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              visualDensity: VisualDensity.compact,
              value: it['done'] == true,
              title: Text(
                _s(it['text']) ?? '',
                style: TextStyle(
                  fontSize: 13.5,
                  color: it['done'] == true
                      ? AppColors.textSecondary
                      : AppColors.textPrimary,
                  decoration: it['done'] == true
                      ? TextDecoration.lineThrough
                      : null,
                ),
              ),
              onChanged: (v) {
                HapticFeedback.selectionClick();
                final next = [
                  for (final (j, x) in items.indexed)
                    j == i ? {...x, 'done': v ?? false} : x,
                ];
                onChanged({...card, 'items': next});
              },
            ),
        ],
      ),
    );
  }
}

class _PhraseCard extends StatelessWidget {
  const _PhraseCard({required this.card});

  final Map<String, Object?> card;

  static const _locales = {
    'hindi': ('hi', 'hi-IN'),
    'tamil': ('ta', 'ta-IN'),
    'kannada': ('kn', 'kn-IN'),
    'telugu': ('te', 'te-IN'),
    'malayalam': ('ml', 'ml-IN'),
    'marathi': ('mr', 'mr-IN'),
    'bengali': ('bn', 'bn-IN'),
    'gujarati': ('gu', 'gu-IN'),
    'punjabi': ('pa', 'pa-IN'),
    'odia': ('or', 'or-IN'),
    'urdu': ('ur', 'ur-IN'),
    'assamese': ('as', 'as-IN'),
  };

  AssistantLanguage get _language {
    final name = (_s(card['language']) ?? 'Hindi').toLowerCase();
    final hit =
        _locales[name] ??
        _locales.values.where((v) => v.$1 == name).firstOrNull ??
        ('hi', 'hi-IN');
    return AssistantLanguage(
      hit.$1,
      _s(card['language']) ?? 'Hindi',
      speechLocale: hit.$2,
    );
  }

  void _show(BuildContext context) {
    unawaited(
      showDialog<void>(
        context: context,
        useSafeArea: false,
        builder: (ctx) => GestureDetector(
          onTap: () => Navigator.pop(ctx),
          child: Scaffold(
            backgroundColor: AppColors.surface,
            body: SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.xl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.sizeOf(ctx).width - 48,
                          ),
                          child: Text(
                            _s(card['local']) ?? '',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 44,
                              height: 1.3,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xl),
                      Text(
                        _s(card['english']) ?? '',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xxl),
                      Text(
                        'Tap anywhere to close',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textHint,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final local = _s(card['local']) ?? '';
    final translit = _s(card['transliteration']);
    return _Shell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Iconsax.translate, size: 16, color: AppColors.primary),
              const SizedBox(width: AppSpacing.sm),
              Text(
                _s(card['language']) ?? 'Local language',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            local,
            style: TextStyle(
              fontSize: 22,
              height: 1.35,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          if (translit != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                translit,
                style: TextStyle(
                  fontSize: 13,
                  fontStyle: FontStyle.italic,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _s(card['english']) ?? '',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              _SmallButton(
                icon: Iconsax.maximize_4,
                label: 'Show',
                onTap: () => _show(context),
              ),
              _SmallButton(
                icon: Iconsax.volume_high,
                label: 'Read aloud',
                onTap: () => unawaited(
                  VoiceIo.instance.speak(local, language: _language),
                ),
              ),
              _SmallButton(
                icon: Iconsax.copy,
                label: 'Copy',
                onTap: () =>
                    unawaited(Clipboard.setData(ClipboardData(text: local))),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------------- buttons and sources

/// The buttons Saarthi offers.
class ActionButtons extends StatelessWidget {
  const ActionButtons({super.key, required this.actions, this.cards = const []});

  final List<ChatAction> actions;
  final List<Map<String, Object?>> cards;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.sm,
    children: [
      for (final a in actions)
        if (a.kind == 'show_sos')
          FilledButton.icon(
            onPressed: () => runChatAction(context, a, cards: cards),
            icon: Icon(chatActionIcon(a.kind), size: 18),
            label: Text(a.label),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 40),
            ),
          )
        else
          FilledButton.tonalIcon(
            onPressed: () => runChatAction(context, a, cards: cards),
            icon: Icon(chatActionIcon(a.kind), size: 18),
            label: Text(a.label),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
          ),
    ],
  );
}

class _SourceList extends StatelessWidget {
  const _SourceList({required this.card});

  final Map<String, Object?> card;

  @override
  Widget build(BuildContext context) {
    final sources = _maps(card['sources']);
    if (sources.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'Sources',
            style: TextStyle(fontSize: 11.5, color: AppColors.textHint),
          ),
          for (final s in sources)
            ActionChip(
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              avatar: Icon(Iconsax.link_2, size: 14, color: AppColors.primary),
              label: Text(
                _s(s['title']) ?? Uri.tryParse('${s['url']}')?.host ?? 'Source',
                style: TextStyle(fontSize: 11.5, color: AppColors.textPrimary),
                overflow: TextOverflow.ellipsis,
              ),
              onPressed: () {
                final uri = Uri.tryParse('${s['url']}');
                if (uri != null && uri.hasScheme) {
                  unawaited(
                    launchUrl(uri, mode: LaunchMode.externalApplication),
                  );
                }
              },
            ),
        ],
      ),
    );
  }
}

/// A ride's fair price: the trip, the fair range as the headline, a bar that places the quote
/// against fair, a bit high and too high, and up to three things to do.
class FareCheckCard extends StatelessWidget {
  const FareCheckCard({super.key, required this.card});

  final Map<String, Object?> card;

  static IconData _modeIcon(String? m) => switch (m) {
    'taxi' => Icons.local_taxi_outlined,
    'bike_taxi' => Icons.two_wheeler_outlined,
    _ => Icons.electric_rickshaw_outlined,
  };

  static String _modeLabel(String? m) => switch (m) {
    'taxi' => 'Taxi',
    'bike_taxi' => 'Bike taxi',
    _ => 'Auto',
  };

  static (Color, String, IconData)? _verdict(String? v) => switch (v) {
    'fair' => (AppColors.successText, 'Fair price', Icons.check_circle_outline),
    'a_bit_high' => (AppColors.warningText, 'A bit high', Icons.trending_up),
    'too_high' => (AppColors.errorText, 'Too high', Icons.block_outlined),
    'low' => (AppColors.info, 'Lower than usual', Icons.info_outline),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final low = (card['low'] as num?)?.toDouble() ?? 0;
    final high = (card['high'] as num?)?.toDouble() ?? 0;
    final quoted = (card['quoted'] as num?)?.toDouble();
    final km = card['km'];
    final verdict = _verdict(_s(card['verdict']));
    final tips = _maps(card['tips']);
    final basis = [
      ?_s(card['basis']),
      if (card['estimate'] == true) 'estimate',
    ].join(', ');
    return Semantics(
      container: true,
      label: _s(card['fallback']),
      child: _Shell(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    _modeIcon(_s(card['mode'])),
                    color: AppColors.primary,
                    size: 22,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        switch (_s(card['origin'])) {
                          null || 'Here' => 'To ${_s(card['dest']) ?? ''}',
                          final o => '$o to ${_s(card['dest']) ?? ''}',
                        },
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        [
                          _modeLabel(_s(card['mode'])),
                          if (km is num) '$km km',
                          if (card['night'] == true) 'Night fare',
                        ].join(' · '),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Fair price',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      Text(
                        '\u20B9${low.round()} to ${high.round()}',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (verdict != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: verdict.$1.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(verdict.$3, size: 16, color: verdict.$1),
                        const SizedBox(width: 4),
                        Text(
                          verdict.$2,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: verdict.$1,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            if (high > 0) ...[
              const SizedBox(height: AppSpacing.md),
              _FareBar(
                low: low,
                high: high,
                quoted: quoted,
                track: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
            ],
            if (tips.isNotEmpty) const SizedBox(height: AppSpacing.md),
            for (final t in tips)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      cardIcon(t['icon']),
                      size: 16,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        _s(t['text']) ?? '',
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.3,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (basis.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  basis,
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Prices read from a photo of a menu, board or ticket counter: a verdict up top, then each item with its
/// price on a small bar against the usual range there. Flagged items come first.
class PriceCheckCard extends StatefulWidget {
  const PriceCheckCard({super.key, required this.card});

  final Map<String, Object?> card;

  @override
  State<PriceCheckCard> createState() => _PriceCheckCardState();
}

class _PriceCheckCardState extends State<PriceCheckCard> {
  bool _all = false;

  static (Color, String, IconData)? _verdict(String? v) => switch (v) {
    'fair' => (
      AppColors.successText,
      'Prices look fair',
      Icons.check_circle_outline,
    ),
    'a_bit_high' => (
      AppColors.warningText,
      'Some prices are high',
      Icons.trending_up,
    ),
    'too_high' => (
      AppColors.errorText,
      'Overpriced here',
      Icons.block_outlined,
    ),
    _ => null,
  };

  static IconData _kindIcon(String? k) => switch (k) {
    'tickets' => Icons.confirmation_number_outlined,
    'shop' => Icons.storefront_outlined,
    'rates' => Icons.price_change_outlined,
    _ => Icons.restaurant_menu_outlined,
  };

  static int _rank(Map<String, Object?> r) => switch (r['verdict']) {
    'too_high' => 0,
    'a_bit_high' => 1,
    'fair' => 2,
    'low' => 3,
    _ => 4,
  };

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final rows = _maps(card['rows'])
      ..sort((a, b) => _rank(a).compareTo(_rank(b)));
    final verdict = _verdict(_s(card['overall']));
    final tips = _maps(card['tips']);
    final over = (card['over'] as num?)?.round();
    final shown = _all ? rows : rows.take(5).toList();
    final accent = verdict?.$1 ?? AppColors.primary;
    return Semantics(
      container: true,
      label: _s(card['fallback']),
      child: _Shell(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    verdict?.$3 ?? _kindIcon(_s(card['kind'])),
                    color: accent,
                    size: 22,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        verdict?.$2 ?? 'Prices checked',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        [
                          ?_s(card['venue']),
                          '${rows.length} item${rows.length == 1 ? '' : 's'}',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (over != null && over > 0)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '+\u20B9$over',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppColors.errorText,
                        ),
                      ),
                      Text(
                        'over usual',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            if (_s(card['official']) case final official?) ...[
              const SizedBox(height: AppSpacing.sm),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.verified_outlined,
                      size: 16,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Official rate: $official',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.3,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            for (final r in shown) _PriceRow(row: r),
            if (rows.length > 5)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () {
                    if (_all) foldIntoView(context);
                    setState(() => _all = !_all);
                  },
                  child: Text(_all ? 'Show less' : 'Show all ${rows.length}'),
                ),
              ),
            if (tips.isNotEmpty) const SizedBox(height: AppSpacing.sm),
            for (final t in tips)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      cardIcon(t['icon']),
                      size: 16,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        _s(t['text']) ?? '',
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.3,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Text(
              'Usual ranges are estimates for this city',
              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _PriceRow extends StatelessWidget {
  const _PriceRow({required this.row});

  final Map<String, Object?> row;

  @override
  Widget build(BuildContext context) {
    final price = (row['price'] as num?)?.toDouble() ?? 0;
    final low = (row['low'] as num?)?.toDouble();
    final high = (row['high'] as num?)?.toDouble();
    final color = switch (row['verdict']) {
      'too_high' => AppColors.errorText,
      'a_bit_high' => AppColors.warningText,
      'fair' => AppColors.successText,
      _ => AppColors.textSecondary,
    };
    final track = Theme.of(
      context,
    ).colorScheme.outlineVariant.withValues(alpha: 0.4);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _s(row['name']) ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Text(
                '\u20B9${price.round()}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ],
          ),
          if (low != null && high != null && high > 0) ...[
            const SizedBox(height: 4),
            LayoutBuilder(
              builder: (context, box) {
                final end = math.max(high * 1.8, price * 1.08);
                final w = box.maxWidth;
                double at(double v) => (v / end).clamp(0.0, 1.0) * w;
                return SizedBox(
                  height: 10,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        top: 3,
                        bottom: 3,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: track,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      Positioned(
                        left: at(low),
                        width: math.max(2, at(high) - at(low)),
                        top: 3,
                        bottom: 3,
                        child: ColoredBox(
                          color: AppColors.success.withValues(alpha: 0.7),
                        ),
                      ),
                      Positioned(
                        left: (at(price) - 1.5).clamp(0.0, w - 3),
                        width: 3,
                        top: 0,
                        bottom: 0,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 2),
            Text(
              'Usual \u20B9${low.round()}${high.round() > low.round() ? ' to ${high.round()}' : ''}${_s(row['unit']) == null ? '' : ' per ${row['unit']}'}',
              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}

/// Fair (green) from the meter fare to the top of fair, a bit high (amber) up to 1.4 times that, too
/// high (red) beyond, with a pin at the price asked.
class _FareBar extends StatelessWidget {
  const _FareBar({
    required this.low,
    required this.high,
    required this.quoted,
    required this.track,
  });

  final double low;
  final double high;
  final double? quoted;
  final Color track;

  @override
  Widget build(BuildContext context) {
    final start = low * 0.6;
    final end = math.max(high * 1.9, (quoted ?? 0) * 1.08);
    double at(double v) => ((v - start) / (end - start)).clamp(0.0, 1.0);
    final q = quoted;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        Widget band(double from, double to, Color c) => Positioned(
          left: w * at(from),
          width: math.max(0, w * (at(to) - at(from))),
          top: 22,
          height: 8,
          child: ColoredBox(color: c),
        );
        final pinX = q == null ? null : (w * at(q)).clamp(0.0, w);
        final label = q == null ? null : 'Asked \u20B9${q.round()}';
        return SizedBox(
          height: 46,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: 22,
                height: 8,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: track,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              band(low, high, AppColors.success),
              band(high, high * 1.4, AppColors.warning),
              band(high * 1.4, end, AppColors.error.withValues(alpha: 0.85)),
              if (pinX != null && label != null) ...[
                Positioned(
                  left: (pinX - 60).clamp(0.0, math.max(0.0, w - 120)),
                  width: 120,
                  top: 0,
                  child: Text(
                    label,
                    textAlign: pinX < 60
                        ? TextAlign.left
                        : pinX > w - 60
                        ? TextAlign.right
                        : TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                Positioned(
                  left: pinX - 2,
                  top: 17,
                  width: 4,
                  height: 18,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.textPrimary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
              Positioned(
                left: w * at(low),
                top: 33,
                child: Text(
                  '\u20B9${low.round()}',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
