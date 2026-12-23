import 'dart:async';
import 'dart:convert';

import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/routes.dart';
import '../../app/theme/app_layout.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../ai/assistant/chat_v2_api.dart';
import '../decisions/decisions.dart';
import '../feedback/helpful_bar.dart';
import '../feedback/thumbs.dart';
import '../map/zone_sheet.dart' show zoneColor;
import '../map/zones_v2.dart' show ZoneLevel;

/// One thing worth the traveller's attention now: a zone near them or on today's stops, the weather
/// turning, or a stop that is closed or hit, with its Plan B.
@immutable
class NowItem {
  const NowItem({required this.kind, required this.icon, required this.title, required this.line, this.level, this.route});

  factory NowItem.fromJson(Map<String, Object?> j) => NowItem(
    kind: '${j['kind'] ?? ''}',
    icon: '${j['icon'] ?? ''}',
    title: '${j['title'] ?? ''}',
    line: '${j['line'] ?? ''}',
    level: ZoneLevel.parse(j['level']),
    route: j['route'] as String?,
  );

  final String kind;
  final String icon;
  final String title;
  final String line;
  final ZoneLevel? level;
  final String? route;
}

/// What `/v2/now` said, kept on the phone for a while so the card survives a dead zone.
@immutable
class NowData {
  const NowData({required this.items, required this.at, this.tempC});

  static const _key = 'now_card_v1';

  /// Older than this, a kept answer is not shown: "rain from 2 pm" is stale by evening.
  static const keep = Duration(hours: 3);

  final List<NowItem> items;
  final DateTime at;
  final num? tempC;

  static NowData? parse(Object? j, {DateTime? at}) {
    if (j is! Map) return null;
    final weather = j['weather'];
    final now = weather is Map ? weather['now'] : null;
    return NowData(
      items: [
        for (final i in (j['items'] as List? ?? const []).whereType<Map>())
          NowItem.fromJson(i.cast<String, Object?>()),
      ].where((i) => i.title.isNotEmpty).toList(),
      at: at ?? DateTime.tryParse('${j['generated_at']}')?.toLocal() ?? DateTime.now(),
      tempC: now is Map ? now['temp_c'] as num? : null,
    );
  }

  static Future<NowData?> fetch() async {
    final at = await SaarthiCore.getLastEstimate().catchError((Object _) => null);
    final j = await ChatV2Api.instance
        .send(
          'GET',
          '/v2/now',
          query: at == null ? null : {'lat': at.lat.toStringAsFixed(4), 'lng': at.lon.toStringAsFixed(4)},
        )
        .timeout(const Duration(seconds: 15));
    final data = parse(j, at: DateTime.now());
    if (data != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode({...(j as Map), 'kept_at': DateTime.now().toIso8601String()}));
    }
    return data;
  }

  static Future<NowData?> kept() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map;
      final at = DateTime.tryParse('${j['kept_at']}');
      if (at == null || DateTime.now().difference(at) > keep) return null;
      return parse(j, at: at);
    } catch (_) {
      return null;
    }
  }
}

/// Home's "Right now": the two or three things that matter in the next hours, each a row with an
/// icon, a title and one line; a tap opens the zone or the Plan B place. Hidden when there is nothing.
class NowCard extends StatefulWidget {
  const NowCard({super.key});

  /// Bumped by Home's pull-to-refresh.
  static final reload = ValueNotifier<int>(0);

  @override
  State<NowCard> createState() => _NowCardState();
}

class _NowCardState extends State<NowCard> {
  static const _stale = Duration(minutes: 15);

  NowData? _data;
  DateTime? _asked;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    NowCard.reload.addListener(_load);
    // A swap Saarthi made or undid changes today's stops.
    Decisions.instance.planChanged.addListener(_load);
    _life = AppLifecycleListener(
      onResume: () {
        if (_asked == null || DateTime.now().difference(_asked!) > _stale) _load();
      },
    );
    unawaited(_start());
  }

  Future<void> _start() async {
    final kept = await NowData.kept();
    if (mounted && kept != null && _data == null) setState(() => _data = kept);
    _load();
  }

  void _load() {
    _asked = DateTime.now();
    unawaited(
      NowData.fetch().then(
        (d) {
          if (mounted && d != null) setState(() => _data = d);
        },
        onError: (Object e) => debugPrint('[now] $e'),
      ),
    );
  }

  @override
  void dispose() {
    NowCard.reload.removeListener(_load);
    Decisions.instance.planChanged.removeListener(_load);
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return AnimatedSize(
      duration: AppLayout.motion(context, AppMotion.medium),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: d == null || d.items.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(padding: const EdgeInsets.only(top: AppSpacing.lg), child: NowPanel(data: d)),
    );
  }
}

/// The card itself, apart from loading, so it can be drawn from any [NowData].
class NowPanel extends StatelessWidget {
  const NowPanel({super.key, required this.data});

  final NowData data;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final temp = data.tempC;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xs),
            child: Row(
              children: [
                Icon(Iconsax.clock, size: 15, color: AppColors.primary),
                const SizedBox(width: AppSpacing.xs),
                Text(
                  'RIGHT NOW',
                  style: TextStyle(fontSize: 10.5, letterSpacing: 0.6, fontWeight: FontWeight.w700, color: AppColors.primary),
                ),
                const Spacer(),
                HelpfulBar(
                  place: SmartPlace.now,
                  subject: data.items.map((i) => i.title).join('.'),
                  size: 16,
                  shown: () => {
                    'at': data.at.toIso8601String(),
                    'items': [for (final i in data.items) {'kind': i.kind, 'title': i.title, 'line': i.line}],
                  },
                ),
                if (temp != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 3),
                    decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: AppRadii.pillAll),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.thermostat_outlined, size: 13, color: AppColors.textSecondary),
                        const SizedBox(width: 2),
                        Text(
                          '${temp.round()}°',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          for (final (i, item) in data.items.indexed) ...[
            if (i > 0) Divider(height: 1, indent: 64, color: scheme.outlineVariant.withValues(alpha: 0.4)),
            _NowRow(item: item),
          ],
          const SizedBox(height: AppSpacing.xs),
        ],
      ),
    );
  }
}

class _NowRow extends StatelessWidget {
  const _NowRow({required this.item});

  final NowItem item;

  Color get _color => switch (item.kind) {
    'zone' => zoneColor(item.level),
    'plan_b' => AppColors.primary,
    _ => AppColors.warningText,
  };

  @override
  Widget build(BuildContext context) {
    final route = item.route;
    final canOpen = route != null && Routes.isKnown(route.split('?').first);
    return Semantics(
      button: canOpen,
      label: '${item.title}. ${item.line}',
      excludeSemantics: true,
      child: InkWell(
        onTap: canOpen ? () => context.push(route) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm + 2, AppSpacing.md, AppSpacing.sm + 2),
          child: Row(
            children: [
              IconDisc(cardIcon(item.icon), color: _color, size: 36),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5, height: 1.3, fontWeight: FontWeight.w600),
                    ),
                    if (item.line.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        item.line,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, height: 1.3, color: AppColors.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              if (canOpen) ...[
                const SizedBox(width: AppSpacing.xs),
                Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textSecondary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
