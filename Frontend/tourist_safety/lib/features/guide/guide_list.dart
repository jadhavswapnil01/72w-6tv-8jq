import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saarthi_core/saarthi_core.dart' show SaarthiCore;
import 'package:skeletonizer/skeletonizer.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/net/restore_hub.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../utils/app_colors.dart';
import '../ai/rag/city_guides.dart';
import '../ai/rag/city_guides_service.dart';
import '../ai/rag/guide_sync.dart';
import '../ai/ui/model_hub_logic.dart' show sizeLabel;
import 'city_pack.dart';

/// How much of a guide there is. A guide that is still being written is never offered as a download.
enum GuideFill { ready, part, writing }

/// The groups of the list, in their order.
enum GuideGroup {
  phone('On this phone'),
  trip('For your trip'),
  near('Near you'),
  more('More towns');

  const GuideGroup(this.title);

  final String title;
}

/// One town in the list: what the server says about its guide, and what this phone has of it.
@immutable
class GuideListing {
  const GuideListing({
    required this.cityId,
    required this.name,
    this.state,
    this.fill = GuideFill.ready,
    this.sections = 0,
    this.of = 12,
    this.places = 0,
    this.bytes,
    this.version = 0,
    this.have,
    this.legacyName,
    this.legacyVersion = 0,
    this.here = false,
    this.onTrip = false,
    this.km,
    this.level,
    this.doing,
  });

  final int cityId;
  final String name;
  final String? state;
  final GuideFill fill;

  /// Topics written so far, [of] so many.
  final int sections;
  final int of;
  final int places;
  final int? bytes;
  final int version;

  /// The version on this phone, null when it is not here.
  final int? have;

  /// The same guide as passages for answers without internet.
  final String? legacyName;
  final int legacyVersion;
  final bool here;
  final bool onTrip;

  /// How far its centre is, when both positions are known.
  final double? km;

  /// 1 the basics from open data, 2 the whole guide, 3 with walks to listen to; null when the server did not say.
  final int? level;

  /// What is being done on it this minute, in the server's word for it.
  final String? doing;

  bool get onPhone => have != null;
  bool get newer => have != null && version > have!;
  bool get canGet => fill != GuideFill.writing && (!onPhone || newer);
}

const _nearKm = 150.0;

/// What the server is doing on a guide, as somebody waiting for it would say it.
const _doing = {
  'places': 'finding the sights',
  'first': 'finding the way there and help nearby',
  'texts': 'reading about it',
  'search': 'looking for videos',
  'videos': 'watching videos of it',
  'sections': 'writing the topics',
  'cards': 'writing about each sight',
  'arrival': 'preparing your arrival',
  'essentials': 'gathering the essentials',
  'tours': 'preparing the walks',
  'pictures': 'finding pictures',
  'publish': 'almost there',
};

/// The same towns in the same order wherever guides are listed: on this phone (where the traveller is first), those of the
/// trip, those near, then the others. [server] are the rows of `/v2/kb/guides`; without them only the phone's are shown.
List<(GuideGroup, List<GuideListing>)> arrangeGuides({
  required List<Map<String, Object?>> server,
  required List<CityPack> packs,
  List<PlannedGuide> planned = const [],
  (double, double)? here,
}) {
  final rows = {for (final r in server) (r['city_id'] as num).toInt(): r};
  final onPhone = {for (final p in packs) if (p.hasGuide) p.id: p};
  final plan = {for (final (i, p) in planned.indexed) p.cityId: (i, p.reason)};
  final groups = {for (final g in GuideGroup.values) g: <GuideListing>[]};
  final ids = {...onPhone.keys, ...rows.keys};
  double? away(int id) {
    final lat = (rows[id]?['lat'] as num?)?.toDouble() ?? onPhone[id]?.lat, lng = (rows[id]?['lng'] as num?)?.toDouble() ?? onPhone[id]?.lng;
    return here == null || lat == null || lng == null ? null : distanceKm(here.$1, here.$2, lat, lng);
  }

  // A town's guide may reach over the villages around it: they are in one town, the nearest.
  final around = [
    for (final id in ids)
      if (plan[id]?.$2 == 'here' || (here != null && (onPhone[id]?.covers(here.$1, here.$2) ?? false))) id,
  ]..sort((a, b) => (away(a) ?? double.infinity).compareTo(away(b) ?? double.infinity));
  for (final id in ids) {
    final (r, pack) = (rows[id], onPhone[id]);
    final km = away(id), reason = plan[id]?.$2, isHere = id == around.firstOrNull;
    final legacy = (r?['legacy'] as Map?)?.cast<String, Object?>();
    final item = GuideListing(
      cityId: id,
      name: '${r?['name'] ?? pack?.name ?? ''}',
      state: r?['state'] as String? ?? pack?.state,
      fill: r == null
          ? GuideFill.ready
          : GuideFill.values.asNameMap()['${r['status']}'] ?? GuideFill.writing,
      sections: (r?['sections'] as num?)?.toInt() ?? pack?.sections.length ?? 0,
      of: (r?['of'] as num?)?.toInt() ?? 12,
      // What can be opened here counts, not how far the server has got since.
      places: pack?.places.length ?? (r?['places'] as num?)?.toInt() ?? 0,
      bytes: (r?['bytes'] as num?)?.toInt(),
      version: (r?['version'] as num?)?.toInt() ?? pack?.version ?? 0,
      have: pack?.version,
      legacyName: legacy?['name'] as String?,
      legacyVersion: (legacy?['version'] as num?)?.toInt() ?? 0,
      here: isHere,
      onTrip: reason == 'next' || reason == 'trip',
      km: km,
      level: (r?['level'] as num?)?.toInt(),
      doing: r?['doing'] as String?,
    );
    groups[item.onPhone
            ? GuideGroup.phone
            : item.onTrip
            ? GuideGroup.trip
            : item.here || (km != null && km <= _nearKm)
            ? GuideGroup.near
            : GuideGroup.more]!
        .add(item);
  }
  int first(bool a, bool b) => a == b ? 0 : (a ? -1 : 1);
  int inPlan(GuideListing g) => plan[g.cityId]?.$1 ?? 1 << 20;
  for (final (group, list) in groups.entries.map((e) => (e.key, e.value))) {
    list.sort((a, b) {
      final by = [
        first(a.here, b.here),
        if (group == GuideGroup.phone || group == GuideGroup.trip) inPlan(a).compareTo(inPlan(b)),
        // What can be read comes before what is still being written.
        if (group != GuideGroup.phone) first(a.fill != GuideFill.writing, b.fill != GuideFill.writing),
        if (group == GuideGroup.near) (a.km ?? 0).compareTo(b.km ?? 0),
        a.name.compareTo(b.name),
      ];
      return by.firstWhere((v) => v != 0, orElse: () => 0);
    });
  }
  return [
    for (final e in groups.entries)
      if (e.value.isNotEmpty) (e.key, e.value),
  ];
}

/// Every city guide there is, as one list: used by "City guides" and by the guides tab of On-device AI.
class GuideList extends StatefulWidget {
  const GuideList({super.key, this.padding = EdgeInsets.zero, this.header, this.guides, this.packs, this.position});

  final EdgeInsets padding;

  /// Stands above the list, instead of the usual line.
  final Widget? header;

  /// For tests; the app's own otherwise.
  final CityGuides? guides;
  final Future<List<CityPack>> Function()? packs;
  final Future<(double, double)?> Function()? position;

  @override
  State<GuideList> createState() => GuideListState();
}

class GuideListState extends State<GuideList> with OnNetworkRestored<GuideList> {
  CityGuides get _guides => widget.guides ?? CityGuidesService.instance;
  bool get _own => widget.guides == null;

  List<CityPack>? _packs;
  List<Map<String, Object?>> _server = const [];
  (double, double)? _here;

  /// Why the server's list is not here.
  String? _trouble;
  final _busy = <int>{};
  final _failed = <int, String>{};
  Timer? _look;

  @override
  void initState() {
    super.initState();
    _guides.packsChanged.addListener(_readPhone);
    unawaited(refresh());
    unawaited(
      (widget.position ?? _lastPosition)().then((p) {
        if (mounted && p != null) setState(() => _here = p);
      }),
    );
    // What the trip needs comes by itself: a quiet look, on the usual rules.
    if (_own) unawaited(CityGuidesService.sync.run().then((_) => _readPhone()));
  }

  @override
  void dispose() {
    _guides.packsChanged.removeListener(_readPhone);
    _look?.cancel();
    super.dispose();
  }

  @override
  void onNetworkRestored() => unawaited(refresh());

  static Future<(double, double)?> _lastPosition() async {
    try {
      final at = await SaarthiCore.getLastEstimate();
      return at == null ? null : (at.lat, at.lon);
    } catch (_) {
      return null;
    }
  }

  Future<void> _readPhone() async {
    final packs = await (widget.packs ?? CityPacks.instance.onPhone)();
    if (mounted) setState(() => _packs = packs);
  }

  /// Reads the list anew. [look]: someone pulled it down, so what the trip needs is fetched now as well.
  Future<void> refresh({bool look = false}) async {
    if (look && _own) {
      try {
        await CityGuidesService.sync.run(force: true);
      } catch (_) {
        // the list says what is missing
      }
    }
    await _readPhone();
    List<Map<String, Object?>>? rows;
    String? trouble;
    try {
      rows = await _guides.listing();
    } catch (e) {
      debugPrint('[guides] the list did not come: $e');
      trouble = PackProblem.of(e);
    }
    if (!mounted) return;
    setState(() {
      _server = rows ?? _server;
      _trouble = trouble;
    });
    _look?.cancel();
    if (_own && _server.any((r) => r['doing'] != null || r['status'] == 'writing')) {
      _look = Timer(const Duration(seconds: 25), _lookAgain);
    }
  }

  /// While a guide is being written the list follows it, as long as somebody is looking.
  void _lookAgain() {
    if (!mounted) return;
    final seen =
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        TickerMode.valuesOf(context).enabled &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (seen) {
      unawaited(refresh());
    } else {
      _look = Timer(const Duration(seconds: 25), _lookAgain);
    }
  }

  /// One button brings both: the guide to read, and its passages for answers without internet.
  Future<void> _get(GuideListing g) async {
    if (!_busy.add(g.cityId)) return;
    setState(() => _failed.remove(g.cityId));
    String? why;
    try {
      if (await _guides.downloadPack(g.cityId, have: g.have ?? 0) == null) why = PackProblem.notMade;
      if (why == null && g.legacyName != null) {
        try {
          await _guides.download(GuideInfo(city: g.legacyName!, version: g.legacyVersion, sizeBytes: 0));
        } catch (e) {
          debugPrint('[guides] passages of ${g.name} did not come: $e'); // the next look brings them
        }
      }
    } catch (e) {
      debugPrint('[guides] ${g.name} did not come: $e');
      why = PackProblem.of(e);
    }
    await _readPhone();
    if (!mounted) return;
    setState(() {
      _busy.remove(g.cityId);
      if (why != null) _failed[g.cityId] = why;
    });
  }

  Future<void> _remove(GuideListing g) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove the ${g.name} guide?'),
        content: const Text('It is no longer there without internet. You can get it again at any time.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (yes != true) return;
    await _guides.removePack(g.cityId);
    if (g.legacyName case final name?) await _guides.remove(name);
    await _readPhone();
  }

  @override
  Widget build(BuildContext context) {
    final packs = _packs;
    if (packs == null) {
      return ListView(
        padding: widget.padding,
        children: [
          ?widget.header,
          Skeletonizer(
            child: Column(
              children: [
                for (var i = 0; i < 4; i++)
                  const _GuideRow(GuideListing(cityId: 0, name: 'City name', state: 'Tamil Nadu', sections: 9, places: 84)),
              ],
            ),
          ),
        ],
      );
    }
    final groups = arrangeGuides(
      server: _server,
      packs: packs,
      planned: _own ? CityGuidesService.sync.planned : const [],
      here: _here,
    );
    final quiet = TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary);
    return ListView(
      padding: widget.padding,
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        widget.header ?? Text('They work without internet. Guides for your trip come by themselves.', style: quiet),
        const SizedBox(height: AppSpacing.md),
        if (_trouble case final why?) _Notice(why, onRetry: refresh),
        if (groups.isEmpty && _trouble == null) const _Nothing(),
        for (final (group, list) in groups) ...[
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.sm),
            child: Semantics(
              header: true,
              child: Text(group.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
          ),
          for (final g in list)
            _GuideRow(
              g,
              key: ValueKey(g.cityId),
              busy: _busy.contains(g.cityId),
              failed: _failed[g.cityId],
              onOpen: g.onPhone ? () => context.push(Routes.cityGuide(g.cityId)) : null,
              onGet: () => _get(g),
              onRemove: () => _remove(g),
            ),
        ],
      ],
    );
  }
}

class _GuideRow extends StatelessWidget {
  const _GuideRow(this.g, {super.key, this.busy = false, this.failed, this.onOpen, this.onGet, this.onRemove});

  final GuideListing g;
  final bool busy;
  final String? failed;
  final VoidCallback? onOpen;
  final VoidCallback? onGet;
  final VoidCallback? onRemove;

  String get _line {
    if (failed case final why?) return why;
    if (busy) return 'Coming to your phone';
    if (g.fill == GuideFill.writing && !g.onPhone) return 'First pages in a few minutes, they come by themselves';
    return [
      if (g.newer) 'Newer version',
      if (g.sections > 0) '${g.sections} of ${g.of} topics',
      if (g.places > 0) '${g.places} places',
      if (!g.onPhone && (g.bytes ?? 0) > 0) sizeLabel(g.bytes!),
    ].map((x) => x.replaceAll(' ', '\u00A0')).join('  ·  '); // a line breaks between them, never within one
  }

  /// Being worked on this minute: what comes next is already on its way.
  String? get _now => switch (_doing[g.doing]) {
    final what? => '${g.level == null || g.level == 0 ? 'Being written' : 'Growing'}: $what',
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final writing = g.fill == GuideFill.writing && !g.onPhone;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: scheme.surfaceContainer,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(
            color: g.onPhone ? AppColors.primary.withValues(alpha: 0.35) : scheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
            child: Row(
              children: [
                _Fill(writing ? 0 : (g.of == 0 ? 0 : g.sections / g.of), writing: writing, strong: g.onPhone),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(g.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                          if (g.here)
                            const _Tag('You are here')
                          else if (g.onTrip && g.onPhone)
                            const _Tag('On your trip'),
                          if (g.level == 1) const _Tag('First pages', quiet: true),
                          if (g.level == 3) const _Tag('With walks', icon: Iconsax.headphone, quiet: true),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _line,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.35,
                          color: failed == null ? AppColors.textSecondary : AppColors.error,
                        ),
                      ),
                      if (_now case final now? when failed == null && !busy)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Row(
                            children: [
                              Icon(Iconsax.edit_2, size: 13, color: AppColors.primary),
                              const SizedBox(width: AppSpacing.xs + 1),
                              Expanded(
                                child: SwapFade(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    now,
                                    key: ValueKey(now),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.primaryDark,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                if (busy)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: AppSpacing.md),
                    child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4)),
                  )
                else if (g.canGet)
                  FilledButton.tonal(
                    onPressed: onGet,
                    child: Text(failed != null ? 'Try again' : (g.newer ? 'Update' : 'Get')),
                  ),
                if (g.onPhone && !busy)
                  PopupMenuButton<void>(
                    tooltip: 'More for ${g.name}',
                    icon: Icon(Iconsax.more, size: 20, color: AppColors.textSecondary),
                    itemBuilder: (context) => [
                      PopupMenuItem<void>(onTap: onRemove, child: const Text('Remove from this phone')),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// How full a guide is, drawn as a ring around the book.
class _Fill extends StatelessWidget {
  const _Fill(this.value, {required this.writing, required this.strong});

  final double value;
  final bool writing;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final quiet = Theme.of(context).colorScheme.outlineVariant;
    final color = writing ? AppColors.textSecondary : AppColors.primary;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 46,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CircularProgressIndicator(
              value: value.clamp(0, 1).toDouble(),
              strokeWidth: 3,
              strokeCap: StrokeCap.round,
              color: color,
              backgroundColor: quiet.withValues(alpha: 0.45),
            ),
            Center(
              child: IconDisc(
                writing ? Iconsax.edit_2 : Iconsax.book_1,
                color: strong || !writing ? color : AppColors.textSecondary,
                size: 34,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {this.icon, this.quiet = false});

  final String text;
  final IconData? icon;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final color = quiet ? AppColors.textSecondary : AppColors.primaryDark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 2),
      decoration: BoxDecoration(
        color: (quiet ? AppColors.textSecondary : AppColors.primary).withValues(alpha: 0.12),
        borderRadius: AppRadii.pillAll,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 11, color: color), const SizedBox(width: 3)],
          Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
        ],
      ),
    );
  }
}

/// The list of all towns did not come: what is on the phone still works.
class _Notice extends StatelessWidget {
  const _Notice(this.why, {required this.onRetry});

  final String why;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(Iconsax.wifi_square, size: 18, color: AppColors.textSecondary),
      const SizedBox(width: AppSpacing.sm),
      Expanded(
        child: Text(
          '$why. Other towns show again when Saarthi answers.',
          style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
      ),
      TextButton(onPressed: onRetry, child: const Text('Try again')),
    ],
  );
}

class _Nothing extends StatelessWidget {
  const _Nothing();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
    child: Column(
      children: [
        const IconDisc(Iconsax.book_1, size: 64, iconSize: 28),
        const SizedBox(height: AppSpacing.lg),
        const Text('No guides yet', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Add places to your trip: their guides are written and come before you arrive.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.textSecondary),
        ),
      ],
    ),
  );
}
