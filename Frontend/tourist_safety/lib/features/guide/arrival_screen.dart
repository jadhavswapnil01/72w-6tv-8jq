import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_page.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../ai/assistant/chat_v2_api.dart';
import '../emergency/emergency_numbers.dart' as emergency;
import '../map/zone_sheet.dart' show zoneColor;
import '../map/zones_v2.dart';
import 'city_guide_screen.dart' show HelpNearby;
import 'city_pack.dart';
import 'guide_sheets.dart' show callNumber;

/// When Home offers a city's arrival brief: on a trip city, or the first time ever in a city (so a
/// traveller's home town does not greet them every day), until the brief is opened or set aside.
class ArrivalMemory {
  ArrivalMemory._();

  static const _opened = 'arrival_opened_';
  static const _first = 'arrival_first_';
  static const _visit = Duration(days: 7);
  static const _showFor = Duration(hours: 36);

  static Future<bool> offer(int cityId, {required bool onTrip, DateTime? now}) async {
    final at = now ?? DateTime.now();
    try {
      final prefs = await SharedPreferences.getInstance();
      final opened = prefs.getInt('$_opened$cityId');
      if (opened != null && at.difference(DateTime.fromMillisecondsSinceEpoch(opened)) < _visit) return false;
      final first = prefs.getInt('$_first$cityId');
      final since = first == null ? null : at.difference(DateTime.fromMillisecondsSinceEpoch(first));
      if (since != null && since < _showFor) return true;
      // A new visit: only to a city on the trip, unless this is the first time in this city at all.
      if (first != null && (!onTrip || since! < _visit)) return false;
      // The town they are in when the app is new: they have not come from anywhere.
      final came = onTrip || prefs.getKeys().any((k) => k.startsWith(_first));
      await prefs.setInt('$_first$cityId', (came ? at : at.subtract(_showFor)).millisecondsSinceEpoch);
      return came;
    } catch (_) {
      return false;
    }
  }

  /// The brief was opened (or set aside): Home shows the plain guide card for the rest of this visit.
  static Future<void> opened(int cityId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('$_opened$cityId', DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }
}

/// What changes by the hour, from the server when there is a network: the weather now and the
/// zones in force in the next 12 hours.
@immutable
class ArrivalLive {
  const ArrivalLive({this.brief, this.weather, this.zones});

  final ArrivalBrief? brief;
  final Map<String, Object?>? weather;
  final Map<String, Object?>? zones;

  static Future<ArrivalLive?> fetch(int cityId, (double, double)? at) async {
    try {
      final j = await ChatV2Api.instance
          .send(
            'GET',
            '/v2/cities/$cityId/arrival',
            query: at == null ? null : {'lat': at.$1.toStringAsFixed(4), 'lng': at.$2.toStringAsFixed(4)},
          )
          .timeout(const Duration(seconds: 10));
      if (j is! Map) return null;
      final m = j.cast<String, Object?>();
      return ArrivalLive(
        brief: switch (m['brief']) {
          final Map b => ArrivalBrief.fromJson(b.cast<String, Object?>()),
          _ => null,
        },
        weather: (m['weather'] as Map?)?.cast<String, Object?>(),
        zones: (m['zones'] as Map?)?.cast<String, Object?>(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// A zone in force in the next hours, from the server or from the zones on the phone.
typedef _Ahead = ({int id, String title, ZoneLevel level, String label, DateTime? from});

/// The arrival brief (`/arrival/:cityId`): what a traveller needs in the first hour in a city, at a
/// glance. Works from the offline pack; the network adds the weather and the latest zones.
class ArrivalScreen extends StatefulWidget {
  const ArrivalScreen({super.key, required this.cityId, this.pack});

  final int cityId;

  /// The pack when the caller has it already; otherwise it is read from the phone.
  final CityPack? pack;

  @override
  State<ArrivalScreen> createState() => _ArrivalScreenState();
}

class _ArrivalScreenState extends State<ArrivalScreen> {
  CityPack? _pack;
  ArrivalLive? _live;
  (double, double)? _here;
  List<_Ahead> _localAhead = const [];

  /// The phone has synced zones for this city, so an empty list means none (not unknown).
  bool _localKnown = false;
  bool _packLoaded = false;
  bool _liveDone = false;

  @override
  void initState() {
    super.initState();
    unawaited(ArrivalMemory.opened(widget.cityId));
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final at = await SaarthiCore.getLastEstimate();
      if (at != null) _here = (at.lat, at.lon);
    } catch (_) {}
    final pack = widget.pack ?? await CityPacks.instance.load(widget.cityId).catchError((Object _) => null);
    if (!mounted) return;
    setState(() {
      _pack = pack;
      _packLoaded = true;
    });
    if (pack != null) unawaited(_zonesOnPhone(pack));
    final live = await ArrivalLive.fetch(widget.cityId, _here);
    if (mounted) {
      setState(() {
        _live = live;
        _liveDone = true;
      });
    }
  }

  /// Offline: the zones the phone has in this city that apply at some point in the next 12 hours.
  Future<void> _zonesOnPhone(CityPack pack) async {
    final store = ZonesV2Store.instance;
    try {
      await store.load();
    } catch (_) {
      return;
    }
    final (lat, lng) = (pack.lat, pack.lng);
    if (lat == null || lng == null || !store.covers(lat, lng)) return;
    final now = DateTime.now();
    final out = <_Ahead>[];
    for (final z in store.zones) {
      if (!pack.covers(z.center.latitude, z.center.longitude, marginKm: 2)) continue;
      ZoneLevel? peak;
      DateTime? from;
      for (var i = 0; i <= 24; i++) {
        final t = now.add(Duration(minutes: 30 * i));
        final l = z.levelAt(t);
        if (l != null && (peak == null || l.index > peak.index)) {
          peak = l;
          from = i == 0 ? null : t;
        }
      }
      if (peak != null) out.add((id: z.id, title: z.title, level: peak, label: z.categoryLabel, from: from));
    }
    out.sort((a, b) => b.level.index.compareTo(a.level.index));
    if (mounted) {
      setState(() {
        _localAhead = out;
        _localKnown = true;
      });
    }
  }

  ArrivalBrief? get _brief {
    final b = _pack?.arrival;
    if (b != null && !b.isEmpty) return b;
    final l = _live?.brief;
    if (l != null && !l.isEmpty) return l;
    final p = _pack;
    return p == null ? null : _fromSections(p);
  }

  /// Packs made before briefs existed: the key points of the guide's arrival sections.
  static ArrivalBrief _fromSections(CityPack p) {
    List<GuidePoint> of(List<String> slugs, int n) => [
      for (final s in p.sections)
        if (slugs.contains(s.slug)) ...s.points,
    ].take(n).toList();
    return ArrivalBrief(
      firstSteps: of(['getting_around', 'getting_there'], 3),
      watchOut: of(['safety'], 3),
      goodToKnow: of(['practical', 'health'], 3),
    );
  }

  ({Map<String, int> counts, List<_Ahead> top})? get _ahead {
    final z = _live?.zones;
    if (z != null) {
      final counts = {
        for (final MapEntry(:key, :value) in ((z['counts'] as Map?) ?? const {}).entries)
          '$key': (value as num).toInt(),
      };
      final top = <_Ahead>[
        for (final t in ((z['top'] as List?) ?? const []).whereType<Map>())
          if (ZoneLevel.parse(t['level']) case final level?)
            (
              id: (t['id'] as num).toInt(),
              title: '${t['title'] ?? 'Risk zone'}',
              level: level,
              label: '${t['category_label'] ?? ''}',
              from: DateTime.tryParse('${t['from'] ?? ''}')?.toLocal(),
            ),
      ];
      return (counts: counts, top: top);
    }
    if (!_localKnown) return null;
    final counts = <String, int>{};
    for (final a in _localAhead) {
      counts[a.level.name] = (counts[a.level.name] ?? 0) + 1;
    }
    return (counts: counts, top: _localAhead.take(3).toList());
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Arrival brief',
    fallbackRoute: Routes.cityGuide(widget.cityId),
    bodyBuilder: (context, inset) {
      final pack = _pack;
      final brief = _brief;
      if (!_packLoaded || (pack == null && !_liveDone)) {
        return const Center(child: CircularProgressIndicator());
      }
      if (pack == null && brief == null) return ListView(padding: inset, children: const [_NoGuide()]);
      final name = pack?.name ?? 'the city';
      final origin = switch ((_here, pack)) {
        ((final a, final o)?, final p?) when p.covers(a, o, marginKm: 25) => (lat: a, lng: o, centre: false),
        (_, CityPack(lat: final a?, lng: final o?)) => (lat: a, lng: o, centre: true),
        _ => null,
      };
      return ListView(
        padding: inset,
        children: [
          _Hero(name: name, state: pack?.state, headline: brief?.headline ?? ''),
          const SizedBox(height: AppSpacing.lg),
          _NowTiles(weather: _live?.weather, ahead: _ahead, waiting: !_liveDone),
          if (brief != null && brief.firstSteps.isNotEmpty) ...[
            const _Title('First steps', Iconsax.routing_2),
            for (final (i, s) in brief.firstSteps.indexed) _StepCard(n: i + 1, point: s),
          ],
          if (brief != null && brief.fares.isNotEmpty) ...[
            const _Title('Typical prices', Iconsax.money_2),
            GlanceGrid([
              for (final f in brief.fares)
                Glance(cardIcon(f.icon), f.label, f.value, wide: f.value.length > 22 || f.label.length > 17),
            ]),
          ],
          if (brief != null && brief.watchOut.isNotEmpty) ...[
            const _Title('Watch out for', Iconsax.shield_search),
            for (final p in brief.watchOut)
              PointLine(icon: cardIcon(p.icon), text: p.text, color: AppColors.warningText, maxLines: 3),
          ],
          if (_ahead case (:final top, counts: _) when top.isNotEmpty) ...[
            const _Title('Risk areas, next 12 hours', Iconsax.danger),
            _ZoneList(top: top),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DetailsLink(label: 'See them on the map', icon: Iconsax.map_1, onTap: () => context.go(Routes.map)),
            ),
          ],
          if (brief != null && brief.goodToKnow.isNotEmpty) ...[
            const _Title('Good to know', Iconsax.lamp_on),
            for (final p in brief.goodToKnow) PointLine(icon: cardIcon(p.icon), text: p.text, maxLines: 3),
          ],
          const _Title('If something goes wrong', Iconsax.call),
          const _CallRow(),
          if (pack != null && pack.services.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            HelpNearby(pack: pack, origin: origin),
          ],
          if (pack != null) ...[
            const SizedBox(height: AppSpacing.sm),
            FilledButton.tonalIcon(
              onPressed: () => context.push(Routes.cityGuide(pack.id)),
              icon: const Icon(Iconsax.book_1, size: 18),
              label: Text('Open the $name guide'),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
        ],
      );
    },
  );
}

class _Hero extends StatelessWidget {
  const _Hero({required this.name, this.state, required this.headline});

  final String name;
  final String? state;
  final String headline;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        borderRadius: AppRadii.lgAll,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.primary.withValues(alpha: 0.16), scheme.surfaceContainer],
        ),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconDisc(Icons.flight_land_outlined, size: 44),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'WELCOME TO',
                      style: TextStyle(
                        fontSize: 10.5,
                        letterSpacing: 0.8,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                    ),
                    if (state case final s? when s.isNotEmpty)
                      Text(s, style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
          if (headline.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              headline,
              style: TextStyle(fontSize: 15, height: 1.35, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            ),
          ],
        ],
      ),
    );
  }
}

/// Weather now and how many risk areas apply in the next hours, as two tiles.
class _NowTiles extends StatelessWidget {
  const _NowTiles({required this.weather, required this.ahead, required this.waiting});

  final Map<String, Object?>? weather;
  final ({Map<String, int> counts, List<_Ahead> top})? ahead;
  final bool waiting;

  @override
  Widget build(BuildContext context) {
    final now = (weather?['now'] as Map?)?.cast<String, Object?>();
    final tiles = <Glance>[
      if (now != null)
        Glance(
          cardIcon(now['icon']),
          'Weather now',
          [
            if (now['temp_c'] case final num t) '${t.round()}°',
            if (now['text'] case final String s when s.isNotEmpty) s,
          ].join(', '),
        )
      else if (waiting)
        const Glance(Icons.cloud_outlined, 'Weather now', 'Checking')
      else
        const Glance(Icons.cloud_off_outlined, 'Weather now', 'Needs internet'),
      if (weather case final w?)
        if ((w['min_c'], w['max_c']) case (final num lo, final num hi))
          Glance(
            Icons.thermostat_outlined,
            'Next 12 hours',
            [
              '${lo.round()}° to ${hi.round()}°',
              if (w['rain_pct'] case final num r when r >= 30) 'rain ${r.round()}%',
            ].join(', '),
          ),
      if (ahead case (:final counts, top: _))
        _zonesTile(counts)
      else
        Glance(Iconsax.danger, 'Risk areas, 12 h', waiting ? 'Checking' : 'Needs internet'),
    ];
    return GlanceGrid(tiles);
  }

  static Glance _zonesTile(Map<String, int> counts) {
    if (counts.isEmpty) {
      return Glance(Iconsax.shield_tick, 'Risk areas, 12 h', 'None reported', color: AppColors.successText);
    }
    final order = ['danger', 'avoid', 'caution'];
    final top = order.firstWhere(counts.containsKey);
    final words = {'danger': 'danger', 'avoid': 'avoid', 'caution': 'take care'};
    return Glance(
      Iconsax.danger,
      'Risk areas, 12 h',
      [for (final k in order) if (counts[k] case final n?) '$n ${words[k]}'].join(', '),
      color: zoneColor(ZoneLevel.parse(top)),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text, this.icon);

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xl, bottom: AppSpacing.md),
    child: Row(
      children: [
        Icon(icon, size: 18, color: AppColors.primary),
        const SizedBox(width: AppSpacing.sm),
        Text(text, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
      ],
    ),
  );
}

/// One step of getting in and around, as an illustrated card with its number.
class _StepCard extends StatelessWidget {
  const _StepCard({required this.n, required this.point});

  final int n;
  final GuidePoint point;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: AppRadii.mdAll,
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                IconDisc(cardIcon(point.icon), size: 38),
                Positioned(
                  right: -5,
                  bottom: -5,
                  child: Container(
                    width: 18,
                    height: 18,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: scheme.surfaceContainer, width: 2),
                    ),
                    child: Text(
                      '$n',
                      style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: scheme.onPrimary),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  point.text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, height: 1.35, color: AppColors.textPrimary),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ZoneList extends StatelessWidget {
  const _ZoneList({required this.top});

  final List<_Ahead> top;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final loc = MaterialLocalizations.of(context);
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, z) in top.indexed) ...[
            if (i > 0) Divider(height: 1, indent: 56, color: scheme.outlineVariant.withValues(alpha: 0.4)),
            ListTile(
              onTap: () => context.push(Routes.zone(z.id)),
              leading: IconDisc(Iconsax.danger, color: zoneColor(z.level), size: 34),
              title: Text(z.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  z.level.label,
                  if (z.from case final f?) 'from ${loc.formatTimeOfDay(TimeOfDay.fromDateTime(f))}',
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
              trailing: Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}

/// The numbers a traveller in India may need, one tap from the dialer (with a confirmation).
class _CallRow extends StatelessWidget {
  const _CallRow();

  @override
  Widget build(BuildContext context) {
    final india = emergency.EmergencyNumbers.forCountry('IN');
    String? line(String label) => india.lines.where((l) => l.label == label).firstOrNull?.number;
    final calls = <(IconData, String, String)>[
      (Iconsax.call, 'Emergency', india.general),
      if (line('Tourist helpline (24x7)') case final n?) (Iconsax.global, 'Tourist helpline', n),
      if (line('Ambulance') case final n?) (Iconsax.health, 'Ambulance', n),
      if (line('Women helpline') case final n?) (Iconsax.woman, 'Women helpline', n),
    ];
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = AppSpacing.sm;
        final w = (box.maxWidth - gap) / 2;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (i, (icon, label, number)) in calls.indexed)
              SizedBox(
                width: w,
                child: Material(
                  color: i == 0 ? AppColors.error.withValues(alpha: 0.12) : scheme.surfaceContainer,
                  shape: RoundedRectangleBorder(
                    borderRadius: AppRadii.mdAll,
                    side: BorderSide(color: scheme.outlineVariant.withValues(alpha: i == 0 ? 0 : 0.5)),
                  ),
                  child: InkWell(
                    borderRadius: AppRadii.mdAll,
                    onTap: () => callNumber(context, label.toLowerCase(), number),
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Row(
                        children: [
                          IconDisc(icon, size: 30, iconSize: 16, color: i == 0 ? AppColors.errorText : null),
                          const SizedBox(width: AppSpacing.sm + 2),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  number,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: i == 0 ? AppColors.errorText : AppColors.textPrimary,
                                  ),
                                ),
                                Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _NoGuide extends StatelessWidget {
  const _NoGuide();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xxxl),
    child: Column(
      children: [
        const IconDisc(Iconsax.book_1, size: 64),
        const SizedBox(height: AppSpacing.lg),
        Text(
          'This city guide is not on the phone yet',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'It downloads by itself on the next connection.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.xl),
        FilledButton.icon(
          onPressed: () => context.go(Routes.cityGuides),
          icon: const Icon(Iconsax.book_1, size: 18),
          label: const Text('Open city guides'),
        ),
      ],
    ),
  );
}
