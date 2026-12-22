import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_page.dart';
import '../ai/assistant/chat_cards.dart' show cardIcon;
import '../ai/rag/city_guides_service.dart';
import '../ai/rag/guide_sync.dart' show PackProblem;
import 'city_pack.dart';
import 'essentials_row.dart';
import 'guide_sheets.dart';

/// The traveller's last known position (no new fix is asked for).
Future<(double, double)?> _lastPosition() async {
  try {
    final e = await SaarthiCore.getLastEstimate();
    if (e != null) return (e.lat, e.lon);
  } catch (_) {}
  return null;
}

String _ago(DateTime t) {
  final d = DateTime.now().difference(t.toLocal());
  if (d.inMinutes < 60) return 'just now';
  if (d.inHours < 24) return '${d.inHours} h ago';
  if (d.inDays == 1) return 'yesterday';
  if (d.inDays < 30) return '${d.inDays} days ago';
  final months = (d.inDays / 30).floor();
  return months == 1 ? 'a month ago' : '$months months ago';
}

// ------------------------------------------------------------------------------------ the list

/// The city guides on this phone. They download by themselves for the places on the trip.
class CityGuideListScreen extends StatefulWidget {
  const CityGuideListScreen({super.key});

  @override
  State<CityGuideListScreen> createState() => _CityGuideListScreenState();
}

class _CityGuideListScreenState extends State<CityGuideListScreen> {
  late Future<List<CityPack>> _packs = CityPacks.instance.onPhone();
  (double, double)? _here;
  bool _fetching = false;

  @override
  void initState() {
    super.initState();
    unawaited(_lastPosition().then((p) {
      if (mounted && p != null) setState(() => _here = p);
    }));
    // A guide that arrives while the list is open (or was fetched while Saarthi was closed) appears by itself.
    CityGuidesService.instance.packsChanged.addListener(_reload);
    // What is missing and why is only known after a look: a quiet one, on the usual rules.
    unawaited(CityGuidesService.sync.run());
  }

  @override
  void dispose() {
    CityGuidesService.instance.packsChanged.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _packs = CityPacks.instance.onPhone();
    });
  }

  Future<void> _fetch() async {
    if (_fetching) return;
    setState(() => _fetching = true);
    try {
      await CityGuidesService.sync.run(force: true);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _fetching = false;
      _packs = CityPacks.instance.onPhone();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: 'City guides',
      onRefresh: _fetch,
      bodyBuilder: (context, inset) => ValueListenableBuilder<List<PackProblem>>(
        valueListenable: CityGuidesService.sync.problems,
        builder: (context, problems, _) => _list(context, inset, problems),
      ),
    );
  }

  Widget _list(BuildContext context, EdgeInsets inset, List<PackProblem> problems) => FutureBuilder<List<CityPack>>(
        future: _packs,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done && !snap.hasData) {
            return ListView(
              padding: inset,
              children: [
                Skeletonizer(
                  child: Column(
                    children: [for (var i = 0; i < 3; i++) const _GuideTile.skeleton()],
                  ),
                ),
              ],
            );
          }
          final all = snap.data ?? const <CityPack>[];
          final packs = [for (final p in all) if (p.hasGuide) p];
          final missing = [
            for (final p in all)
              if (!p.hasGuide) PackProblem(p.name, PackProblem.notMade),
            for (final p in problems)
              if (!all.any((x) => x.name == p.city)) p,
          ];
          final here = _here;
          if (here != null) {
            // The city the traveller is in comes first.
            packs.sort((a, b) {
              final ia = a.covers(here.$1, here.$2) ? 0 : 1;
              final ib = b.covers(here.$1, here.$2) ? 0 : 1;
              return ia != ib ? ia - ib : a.name.compareTo(b.name);
            });
          }
          if (packs.isEmpty) {
            return ListView(
              padding: inset,
              physics: const AlwaysScrollableScrollPhysics(),
              children: [_NoGuides(fetching: _fetching, missing: missing, onFetch: _fetch)],
            );
          }
          return ListView(
            padding: inset,
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              Text(
                'They work without internet. Guides for your trip come by themselves.',
                style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary),
              ),
              const SizedBox(height: AppSpacing.md),
              for (final p in packs)
                _GuideTile(
                  pack: p,
                  here: here != null && p.covers(here.$1, here.$2),
                  onTap: () => context.push(Routes.cityGuide(p.id)),
                ),
              if (missing.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Not on this phone yet',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textSecondary),
                ),
                const SizedBox(height: AppSpacing.sm),
                _MissingGuides(problems: missing, fetching: _fetching, onFetch: _fetch),
              ],
              if (_fetching && missing.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(AppSpacing.lg),
                  child: Center(child: CircularProgressIndicator()),
                ),
            ],
          );
        },
      );
}

/// The guides the trip needs that are not here, each with why; one button when trying again can help.
class _MissingGuides extends StatelessWidget {
  const _MissingGuides({required this.problems, required this.fetching, required this.onFetch});

  final List<PackProblem> problems;
  final bool fetching;
  final VoidCallback onFetch;

  static IconData _icon(String reason) => switch (reason) {
    PackProblem.notMade => Iconsax.edit_2,
    PackProblem.offline || PackProblem.noAnswer => Iconsax.wifi_square,
    PackProblem.wifi => Iconsax.wifi,
    PackProblem.later => Iconsax.calendar_1,
    _ => Iconsax.warning_2,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        children: [
          for (final (i, p) in problems.indexed) ...[
            if (i > 0) Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.5)),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.xs, AppSpacing.sm),
              child: Row(
                children: [
                  IconDisc(_icon(p.reason), color: AppColors.textSecondary, size: 36),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (p.city.isNotEmpty)
                          Text(
                            p.city,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                          ),
                        Text(p.reason, style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                      ],
                    ),
                  ),
                  if (p.canRetry)
                    fetching
                        ? const Padding(
                            padding: EdgeInsets.all(AppSpacing.md),
                            child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                          )
                        : TextButton(onPressed: onFetch, child: const Text('Get it')),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _GuideTile extends StatelessWidget {
  const _GuideTile({required CityPack this.pack, required this.onTap, this.here = false});

  const _GuideTile.skeleton() : pack = null, onTap = null, here = false;

  final CityPack? pack;
  final VoidCallback? onTap;
  final bool here;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = pack;
    final subtitle = p == null
        ? 'Tamil Nadu  ·  120 places'
        : [
            ?p.state,
            '${p.places.length} places',
            if (p.generatedAt case final g?) 'updated ${_ago(g)}',
          ].join('  ·  ');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md + 2),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: AppRadii.mdAll,
                  ),
                  child: Icon(Iconsax.book_1, color: AppColors.primary, size: 22),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              p?.name ?? 'City name',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (here) ...[
                            const SizedBox(width: AppSpacing.sm),
                            _Pill(text: 'You are here', color: AppColors.primary),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                Icon(Iconsax.arrow_right_3, size: 18, color: AppColors.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NoGuides extends StatelessWidget {
  const _NoGuides({required this.fetching, required this.onFetch, this.missing = const []});

  final bool fetching;
  final List<PackProblem> missing;
  final VoidCallback onFetch;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xxl),
    child: Column(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(Iconsax.book_1, size: 32, color: AppColors.primary),
        ),
        const SizedBox(height: AppSpacing.lg),
        const Text(
          'No city guides on this phone yet',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'Add places to your trip and their guides download before you arrive. You can also '
          'fetch the guide for where you are now.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, height: 1.45, color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.lg),
        FilledButton.icon(
          onPressed: fetching ? null : onFetch,
          icon: fetching
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Iconsax.import_1, size: 18),
          label: Text(fetching ? 'Looking for guides' : 'Get guides now'),
        ),
        if (missing.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xl),
          _MissingGuides(problems: missing, fetching: fetching, onFetch: onFetch),
        ],
      ],
    ),
  );
}

// ------------------------------------------------------------------------------------ one guide

/// One city's offline guide.
class CityGuideScreen extends StatefulWidget {
  const CityGuideScreen({super.key, required this.cityId, this.pack, this.placeId});

  final int cityId;

  /// A place to open at once (a tip notification tapped at that place).
  final int? placeId;

  /// The pack itself, when the caller already has it (tests); otherwise it is read from the phone.
  final CityPack? pack;

  @override
  State<CityGuideScreen> createState() => _CityGuideScreenState();
}

class _CityGuideScreenState extends State<CityGuideScreen> {
  late final Future<CityPack?> _pack = widget.pack != null
      ? Future.value(widget.pack)
      : CityPacks.instance.load(widget.cityId);
  final _search = TextEditingController();
  final _sectionKeys = <String, GlobalKey>{};
  final _helpKey = GlobalKey();
  final _placesKey = GlobalKey();
  (double, double)? _here;
  String _query = '';

  @override
  void initState() {
    super.initState();
    unawaited(_lastPosition().then((p) {
      if (mounted && p != null) setState(() => _here = p);
    }));
    if (widget.placeId case final id?) unawaited(_openPlace(id));
  }

  Future<void> _openPlace(int id) async {
    final pack = await _pack;
    if (pack == null || !mounted) return;
    final place = pack.places.where((p) => p.id == id).firstOrNull;
    if (place == null) return;
    // After the first frame, so the sheet opens over the guide rather than during its build.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final o = _origin(pack);
    final (lat, lng) = (place.lat, place.lng);
    await showPlaceSheet(
      context,
      pack: pack,
      place: place,
      km: o == null || lat == null || lng == null ? null : distanceKm(o.lat, o.lng, lat, lng),
      fromCentre: o?.centre ?? false,
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Distances count from the traveller when they are in the city, else from its centre.
  ({double lat, double lng, bool centre})? _origin(CityPack p) {
    final h = _here;
    if (h != null && p.covers(h.$1, h.$2, marginKm: 25)) return (lat: h.$1, lng: h.$2, centre: false);
    final (a, o) = (p.lat, p.lng);
    if (a != null && o != null) return (lat: a, lng: o, centre: true);
    return null;
  }

  void _jumpTo(GlobalKey key) {
    final c = key.currentContext;
    if (c == null) return;
    unawaited(Scrollable.ensureVisible(
      c,
      duration: AppMotion.long,
      curve: AppMotion.standard,
      alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
      alignment: 0.08,
    ));
  }

  void _openSection(String slug) {
    _search.clear();
    setState(() => _query = '');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final k = _sectionKeys[slug];
      if (k != null) _jumpTo(k);
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<CityPack?>(
      future: _pack,
      builder: (context, snap) {
        final pack = snap.data;
        final loading = snap.connectionState != ConnectionState.done;
        return AppPage(
          title: 'City guide',
          fallbackRoute: Routes.cityGuides,
          bodyBuilder: (context, inset) {
            if (loading) {
              return ListView(
                padding: inset,
                children: const [Skeletonizer(child: _GuideSkeleton())],
              );
            }
            if (pack == null) {
              return ListView(
                padding: inset,
                children: [
                  _Missing(onBack: () => context.go(Routes.cityGuides)),
                ],
              );
            }
            return _body(context, pack, inset);
          },
        );
      },
    );
  }

  Widget _body(BuildContext context, CityPack pack, EdgeInsets inset) {
    final origin = _origin(pack);
    final query = _query.trim();
    return SingleChildScrollView(
      padding: inset,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(pack: pack),
          const SizedBox(height: AppSpacing.md),
          _SearchField(
            controller: _search,
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: AppSpacing.md),
          if (query.length >= 2)
            _SearchResults(
              pack: pack,
              query: query,
              origin: origin,
              onSection: _openSection,
            )
          else ...[
            _JumpChips(
              items: [
                if (pack.services.isNotEmpty) ('Help nearby', Iconsax.hospital, _helpKey),
                if (pack.places.isNotEmpty) ('Places', Iconsax.map_1, _placesKey),
                for (final s in pack.sections)
                  (s.title, cardIcon(s.icon), _sectionKeys.putIfAbsent(s.slug, GlobalKey.new)),
              ],
              onTap: _jumpTo,
            ),
            const SizedBox(height: AppSpacing.lg),
            EssentialsRow(pack: pack),
            if (pack.services.isNotEmpty)
              KeyedSubtree(
                key: _helpKey,
                child: HelpNearby(pack: pack, origin: origin),
              ),
            if (pack.places.isNotEmpty)
              KeyedSubtree(
                key: _placesKey,
                child: _Places(pack: pack, origin: origin),
              ),
            for (final s in pack.sections)
              KeyedSubtree(
                key: _sectionKeys.putIfAbsent(s.slug, GlobalKey.new),
                child: _SectionCard(pack: pack, section: s),
              ),
            if (pack.sections.isEmpty && pack.places.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
                child: Text(
                  'This guide is still being written. The places and services above work offline now; '
                  'the rest arrives with the next update.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary, height: 1.4),
                ),
              ),
            _Credits(pack: pack),
          ],
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.pack});

  final CityPack pack;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                pack.name,
                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, height: 1.15),
              ),
              const SizedBox(height: 2),
              Text(
                [
                  ?pack.state,
                  if (pack.generatedAt case final g?) 'updated ${_ago(g)}',
                ].join('  ·  '),
                style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        _Pill(text: 'Works offline', color: AppColors.successText, icon: Icons.offline_pin_outlined),
      ],
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: 'Search this guide',
        prefixIcon: const Icon(Iconsax.search_normal_1, size: 20),
        suffixIcon: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => controller.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Iconsax.close_circle, size: 20),
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                  },
                ),
        ),
        filled: true,
        fillColor: scheme.surfaceContainer,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        border: OutlineInputBorder(borderRadius: AppRadii.pillAll, borderSide: BorderSide.none),
      ),
    );
  }
}

class _JumpChips extends StatelessWidget {
  const _JumpChips({required this.items, required this.onTap});

  final List<(String, IconData, GlobalKey)> items;
  final ValueChanged<GlobalKey> onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 36,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.xs + 2),
      itemBuilder: (context, i) {
        final (label, icon, key) = items[i];
        return ActionChip(
          avatar: Icon(icon, size: 16, color: AppColors.primary),
          label: Text(label),
          labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          visualDensity: VisualDensity.compact,
          shape: const StadiumBorder(),
          onPressed: () => onTap(key),
        );
      },
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.icon, this.trailing});

  final String text;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
    child: Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 18, color: AppColors.primary),
          const SizedBox(width: AppSpacing.sm),
        ],
        Expanded(
          child: Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        ),
        ?trailing,
      ],
    ),
  );
}

// ------------------------------------------------------------------------------------ help nearby

const _helpKinds = <(String, String)>[
  ('hospital', 'Hospitals'),
  ('police', 'Police'),
  ('pharmacy', 'Pharmacies'),
  ('clinic', 'Clinics'),
  ('atm', 'ATMs'),
  ('toilets', 'Toilets'),
  ('fuel', 'Fuel'),
  ('information', 'Tourist help'),
  ('transport', 'Stations'),
];

class HelpNearby extends StatefulWidget {
  const HelpNearby({super.key, required this.pack, required this.origin});

  final CityPack pack;
  final ({double lat, double lng, bool centre})? origin;

  @override
  State<HelpNearby> createState() => _HelpNearbyState();
}

class _HelpNearbyState extends State<HelpNearby> {
  String? _kind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final have = {for (final s in widget.pack.services) s.category};
    final kinds = [for (final k in _helpKinds) if (have.contains(k.$1)) k];
    final kind = _kind != null && have.contains(_kind) ? _kind! : kinds.first.$1;
    final o = widget.origin;
    final list = [for (final s in widget.pack.services) if (s.category == kind) s];
    double? km(PackService s) => o == null ? null : distanceKm(o.lat, o.lng, s.lat, s.lng);
    if (o != null) list.sort((a, b) => km(a)!.compareTo(km(b)!));
    final shown = list.take(4).toList();

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Heading(
            'Help nearby',
            icon: Iconsax.hospital,
            trailing: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                foregroundColor: AppColors.errorText,
                backgroundColor: AppColors.error.withValues(alpha: 0.12),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => callNumber(context, 'emergency services', '112'),
              icon: const Icon(Iconsax.call, size: 16),
              label: const Text('Call 112'),
            ),
          ),
          SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: kinds.length,
              separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.xs + 2),
              itemBuilder: (context, i) {
                final (k, label) = kinds[i];
                return ChoiceChip(
                  avatar: Icon(placeIcon(k), size: 16),
                  label: Text(label),
                  selected: k == kind,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  shape: const StadiumBorder(),
                  onSelected: (_) => setState(() => _kind = k),
                );
              },
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AnimatedSize(
            duration: AppMotion.medium,
            curve: AppMotion.standard,
            alignment: Alignment.topCenter,
            child: Container(
              key: ValueKey(kind),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: AppRadii.lgAll,
                border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
              ),
              child: Column(
                children: [
                  for (final (i, s) in shown.indexed) ...[
                    if (i > 0)
                      Divider(height: 1, indent: 56, color: scheme.outlineVariant.withValues(alpha: 0.4)),
                    _ServiceRow(service: s, km: km(s), fromCentre: o?.centre ?? false),
                  ],
                ],
              ),
            ),
          ),
          if (o?.centre ?? false)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs + 2),
              child: Text(
                'Distances are from the city centre until you are in ${widget.pack.name}.',
                style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
              ),
            ),
        ],
      ),
    );
  }
}

class _ServiceRow extends StatelessWidget {
  const _ServiceRow({required this.service, this.km, this.fromCentre = false});

  final PackService service;
  final double? km;
  final bool fromCentre;

  @override
  Widget build(BuildContext context) {
    final s = service;
    final bits = [
      if (km case final k?) fromCentre ? '${formatKm(k)} from centre' : formatKm(k),
      if (s.open24h) 'Open 24 hours' else if (s.hours case final h? when h.length <= 40) h,
      if (s.category == 'hospital' && s.emergency == 'yes') 'Emergency care',
    ];
    final dial = s.dial;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, 10, AppSpacing.xs, 10),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.1),
              borderRadius: AppRadii.smAll,
            ),
            child: Icon(placeIcon(s.category), size: 18, color: AppColors.primary),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.name.isEmpty ? placeCategoryLabel(s.category) : s.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.25),
                ),
                if (bits.isNotEmpty)
                  Text(
                    bits.join('  ·  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
              ],
            ),
          ),
          if (dial != null)
            IconButton(
              tooltip: 'Call ${s.name}',
              icon: Icon(Iconsax.call, size: 20, color: AppColors.primary),
              onPressed: () => callNumber(context, s.name, dial),
            ),
          IconButton(
            tooltip: 'Directions to ${s.name}',
            icon: Icon(Iconsax.routing_2, size: 20, color: AppColors.primary),
            onPressed: () => openDirections(context, name: s.name, lat: s.lat, lng: s.lng),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------------------------ places

class _Places extends StatelessWidget {
  const _Places({required this.pack, required this.origin});

  final CityPack pack;
  final ({double lat, double lng, bool centre})? origin;

  double? _km(PackPlace p) {
    final o = origin;
    final (a, b) = (p.lat, p.lng);
    if (o == null || a == null || b == null) return null;
    return distanceKm(o.lat, o.lng, a, b);
  }

  @override
  Widget build(BuildContext context) {
    final top = [for (final p in pack.places) if (p.about != null) p].take(12).toList();
    final shown = top.isEmpty ? pack.places.take(12).toList() : top;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Heading(
            'Places to see',
            icon: Iconsax.map_1,
            trailing: pack.places.length > shown.length
                ? TextButton(
                    onPressed: () => _showAllPlaces(context, pack, _km, origin?.centre ?? false),
                    child: Text('See all ${pack.places.length}'),
                  )
                : null,
          ),
          SizedBox(
            height: 168,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: shown.length,
              separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm + 2),
              itemBuilder: (context, i) {
                final p = shown[i];
                return _PlaceTile(
                  place: p,
                  km: _km(p),
                  onTap: () => showPlaceSheet(
                    context,
                    pack: pack,
                    place: p,
                    km: _km(p),
                    fromCentre: origin?.centre ?? false,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _PlaceTile extends StatelessWidget {
  const _PlaceTile({required this.place, required this.onTap, this.km});

  final PackPlace place;
  final double? km;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = place;
    return SizedBox(
      width: 220,
      child: Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.1),
                        borderRadius: AppRadii.smAll,
                      ),
                      child: Icon(placeIcon(p.category), size: 18, color: AppColors.primary),
                    ),
                    const Spacer(),
                    if (km case final k?)
                      Text(
                        formatKm(k),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                Text(
                  p.categoryLabel,
                  style: TextStyle(fontSize: 11.5, color: AppColors.primary, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: AppSpacing.xs),
                Expanded(
                  child: Text(
                    p.about ?? 'Tap for how to get there.',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, height: 1.35, color: AppColors.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _showAllPlaces(
  BuildContext context,
  CityPack pack,
  double? Function(PackPlace) km,
  bool fromCentre,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.8,
    minChildSize: 0.4,
    maxChildSize: 0.95,
    builder: (context, scroll) => _AllPlaces(pack: pack, km: km, fromCentre: fromCentre, scroll: scroll),
  ),
);

class _AllPlaces extends StatefulWidget {
  const _AllPlaces({required this.pack, required this.km, required this.fromCentre, required this.scroll});

  final CityPack pack;
  final double? Function(PackPlace) km;
  final bool fromCentre;
  final ScrollController scroll;

  @override
  State<_AllPlaces> createState() => _AllPlacesState();
}

class _AllPlacesState extends State<_AllPlaces> {
  String? _category;
  bool _nearest = false;

  @override
  Widget build(BuildContext context) {
    final counts = <String, int>{};
    for (final p in widget.pack.places) {
      counts[p.category] = (counts[p.category] ?? 0) + 1;
    }
    final cats = counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    final list = [
      for (final p in widget.pack.places)
        if (_category == null || p.category == _category) p,
    ];
    if (_nearest) {
      list.sort((a, b) => (widget.km(a) ?? 1e9).compareTo(widget.km(b) ?? 1e9));
    }
    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xl),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Places in ${widget.pack.name}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            SegmentedButton<bool>(
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('Popular')),
                ButtonSegment(value: true, label: Text('Nearest')),
              ],
              selected: {_nearest},
              onSelectionChanged: (s) => setState(() => _nearest = s.first),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.xs + 2,
          runSpacing: AppSpacing.xs + 2,
          children: [
            ChoiceChip(
              label: const Text('All'),
              selected: _category == null,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              shape: const StadiumBorder(),
              onSelected: (_) => setState(() => _category = null),
            ),
            for (final c in cats)
              ChoiceChip(
                avatar: Icon(placeIcon(c), size: 15),
                label: Text('${placeCategoryLabel(c)} ${counts[c]}'),
                selected: _category == c,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                shape: const StadiumBorder(),
                onSelected: (_) => setState(() => _category = c),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        for (final p in list)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: AppRadii.smAll,
              ),
              child: Icon(placeIcon(p.category), size: 19, color: AppColors.primary),
            ),
            title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
              [
                p.categoryLabel,
                if (widget.km(p) case final k?) formatKm(k),
              ].join('  ·  '),
            ),
            trailing: Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textSecondary),
            onTap: () => showPlaceSheet(
              context,
              pack: widget.pack,
              place: p,
              km: widget.km(p),
              fromCentre: widget.fromCentre,
            ),
          ),
      ],
    );
  }
}

// ------------------------------------------------------------------------------------ sections

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.pack, required this.section});

  final CityPack pack;
  final GuideSectionData section;

  List<PackFact> get _facts => [for (final id in section.factIds) ?pack.facts[id]];

  void _readMore(BuildContext context, Color accent) {
    final facts = _facts;
    unawaited(
      showQuickCard<void>(
        context,
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconDisc(cardIcon(section.icon), color: accent, size: 36),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    section.title,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            for (final p in section.paragraphs)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: Text(cleanGuideText(p), style: const TextStyle(fontSize: 14.5, height: 1.55)),
              ),
            if (facts.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: DetailsLink(
                  label: facts.length == 1 ? '1 source' : '${facts.length} sources',
                  icon: Iconsax.document_text,
                  onTap: () => showFactsSheet(context, title: section.title, facts: facts),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = section;
    final safety = s.slug == 'safety' || s.slug == 'health';
    final accent = safety ? AppColors.warningText : AppColors.primary;
    final points = s.points.take(5).toList();
    final facts = _facts;
    // More to read when the text says more than the points already show.
    final words = s.paragraphs.fold<int>(0, (n, p) => n + p.split(' ').length);
    final shownWords = points.fold<int>(0, (n, p) => n + p.text.split(' ').length);
    final more = words > shownWords + 12;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: AppRadii.lgAll,
        border: Border.all(
          color: safety
              ? AppColors.warning.withValues(alpha: 0.35)
              : scheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconDisc(cardIcon(s.icon), color: accent, size: 32),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(s.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            if (points.isNotEmpty)
              for (final p in points)
                PointLine(
                  icon: cardIcon(p.icon),
                  text: p.text,
                  maxLines: 3,
                  color: p.icon == 'gpp_maybe' || p.icon == 'warning' ? AppColors.warningText : accent,
                )
            else if (s.paragraphs.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Text(
                  cleanGuideText(s.paragraphs.first),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, height: 1.5),
                ),
              ),
            Wrap(
              alignment: more || points.isEmpty ? WrapAlignment.spaceBetween : WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (more || points.isEmpty)
                  DetailsLink(label: 'Read more', onTap: () => _readMore(context, accent)),
                if (facts.isNotEmpty)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                      visualDensity: VisualDensity.compact,
                      foregroundColor: AppColors.textSecondary,
                    ),
                    onPressed: () => showFactsSheet(context, title: s.title, facts: facts),
                    icon: const Icon(Iconsax.document_text, size: 15),
                    label: Text(facts.length == 1 ? '1 source' : '${facts.length} sources'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Credits extends StatelessWidget {
  const _Credits({required this.pack});

  final CityPack pack;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.md),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final a in pack.attribution)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(a, style: TextStyle(fontSize: 11, color: AppColors.textSecondary)),
          ),
        Text(
          'Guide version ${pack.version}. Saarthi writes it only from the sources above and keeps it '
          'up to date when they change.',
          style: TextStyle(fontSize: 11, height: 1.4, color: AppColors.textSecondary),
        ),
      ],
    ),
  );
}

// ------------------------------------------------------------------------------------ search

class _SearchResults extends StatelessWidget {
  const _SearchResults({
    required this.pack,
    required this.query,
    required this.origin,
    required this.onSection,
  });

  final CityPack pack;
  final String query;
  final ({double lat, double lng, bool centre})? origin;
  final ValueChanged<String> onSection;

  @override
  Widget build(BuildContext context) {
    final words = [
      for (final w in query.toLowerCase().split(RegExp(r'[^a-z0-9]+')))
        if (w.length >= 2) w,
    ];
    int score(String text, {int weight = 1}) {
      final t = text.toLowerCase();
      var n = 0;
      for (final w in words) {
        if (t.contains(w)) n += weight;
      }
      return n;
    }

    final places = [
      for (final p in pack.places)
        (
          p,
          score(p.name, weight: 4) +
              score(p.categoryLabel, weight: 2) +
              score(p.about ?? '') +
              score([...p.list('tips'), ...p.list('highlights')].join(' ')),
        ),
    ].where((e) => e.$2 >= words.length).toList()
      ..sort((a, b) => b.$2.compareTo(a.$2));
    final paragraphs = [
      for (final s in pack.sections)
        for (final p in s.paragraphs)
          if (score(p) + score(s.title, weight: 2) >= words.length) (s, p),
    ];
    double? km(double? lat, double? lng) {
      final o = origin;
      if (o == null || lat == null || lng == null) return null;
      return distanceKm(o.lat, o.lng, lat, lng);
    }
    final services = [
      for (final s in pack.services)
        if (score(s.name, weight: 2) + score(placeCategoryLabel(s.category), weight: 2) >= words.length) s,
    ];

    services.sort((a, b) => (km(a.lat, a.lng) ?? 0).compareTo(km(b.lat, b.lng) ?? 0));
    if (places.isEmpty && paragraphs.isEmpty && services.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
        child: Column(
          children: [
            Icon(Iconsax.search_status, size: 32, color: AppColors.textSecondary),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Nothing in the ${pack.name} guide matches "$query".',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Try a shorter word, or ask Saarthi.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (places.isNotEmpty) ...[
          _Heading('Places', icon: Iconsax.map_1),
          for (final (p, _) in places.take(8))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(placeIcon(p.category), color: AppColors.primary),
              title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                p.about ?? p.categoryLabel,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => showPlaceSheet(
                context,
                pack: pack,
                place: p,
                km: km(p.lat, p.lng),
                fromCentre: origin?.centre ?? false,
              ),
            ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (paragraphs.isNotEmpty) ...[
          _Heading('In the guide', icon: Iconsax.book_1),
          for (final (s, p) in paragraphs.take(6))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(cardIcon(s.icon), color: AppColors.primary),
              title: Text(s.title, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(p, maxLines: 3, overflow: TextOverflow.ellipsis),
              onTap: () => onSection(s.slug),
            ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (services.isNotEmpty) ...[
          _Heading('Services', icon: Iconsax.hospital),
          for (final s in services.take(8))
            _ServiceRow(service: s, km: km(s.lat, s.lng), fromCentre: origin?.centre ?? false),
        ],
      ],
    );
  }
}

// ------------------------------------------------------------------------------------ states

class _GuideSkeleton extends StatelessWidget {
  const _GuideSkeleton();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('City name', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
      const Text('State  ·  updated today'),
      const SizedBox(height: AppSpacing.lg),
      Container(height: 46, decoration: const BoxDecoration(borderRadius: AppRadii.pillAll, color: Colors.white)),
      const SizedBox(height: AppSpacing.lg),
      for (var i = 0; i < 3; i++)
        const Padding(
          padding: EdgeInsets.only(bottom: AppSpacing.md),
          child: Card(
            child: Padding(
              padding: EdgeInsets.all(AppSpacing.lg),
              child: Text(
                'A guide section with a few lines of text that describe the city for travellers.',
              ),
            ),
          ),
        ),
    ],
  );
}

class _Missing extends StatelessWidget {
  const _Missing({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xxl),
    child: Column(
      children: [
        Icon(Iconsax.book_1, size: 40, color: AppColors.textSecondary),
        const SizedBox(height: AppSpacing.md),
        const Text(
          'This guide is not on the phone',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'It may have been removed to free space. Open the list to get it again.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textSecondary, height: 1.4),
        ),
        const SizedBox(height: AppSpacing.lg),
        FilledButton(onPressed: onBack, child: const Text('Open city guides')),
      ],
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color, this.icon});

  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: AppRadii.pillAll),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 12, color: color), const SizedBox(width: 4)],
        Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
      ],
    ),
  );
}
