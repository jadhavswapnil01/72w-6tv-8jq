import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/ui/fold.dart';
import '../../../utils/app_colors.dart';
import '../engine/active_model.dart';
import '../models/hf_search_service.dart';
import '../models/hf_token_store.dart';
import '../models/model_bench.dart';
import '../models/model_catalog_service.dart';
import '../models/model_download_manager.dart';
import '../models/model_entry.dart';
import '../models/model_profile.dart';
import '../models/model_recommender.dart';
import '../models/remote_catalog.dart';
import 'active_model_card.dart';
import 'city_guides_tab.dart';
import 'model_hub_logic.dart';
import 'model_tile.dart';
import 'tier_card.dart';
import 'package:tourist_safety/widgets/app_page.dart';

/// On-device AI: the active model, models picked for this phone, the full catalog,
/// and GGUF models from Hugging Face.
class ModelHubScreen extends StatefulWidget {
  const ModelHubScreen({super.key});

  @override
  State<ModelHubScreen> createState() => _ModelHubScreenState();
}

class _ModelHubScreenState extends State<ModelHubScreen> {
  late final Future<DeviceStats> _stats = SaarthiCore.getDeviceStats();

  @override
  void initState() {
    super.initState();
    ActiveModel.instance.restore();
    ModelDownloadManager.instance.initialize();
    RemoteCatalog.instance.start();
    ModelBench.instance.load();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: AppPage(
        title: 'On-device AI',
        bodyBuilder: (context, inset) => Padding(
          padding: EdgeInsets.only(top: inset.top - AppSpacing.md),
          child: NestedScrollView(
            headerSliverBuilder: (context, _) => [
              const SliverToBoxAdapter(child: ActiveModelCard()),
              SliverPersistentHeader(
                pinned: true,
                delegate: _TabsHeader(
                  TabBar(
                    // All three in sight: a tab beyond the edge is not found.
                    labelPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                    labelColor: AppColors.primary,
                    unselectedLabelColor: AppColors.textSecondary,
                    indicatorColor: AppColors.primary,
                    dividerColor: AppColors.border,
                    labelStyle: const TextStyle(fontWeight: FontWeight.w600),
                    tabs: const [
                      Tab(text: 'For this phone'),
                      Tab(text: 'Hugging Face'),
                      Tab(text: 'City guides'),
                    ],
                  ),
                ),
              ),
            ],
            body: FutureBuilder<DeviceStats>(
              future: _stats,
              builder: (context, snapshot) {
                final stats = snapshot.data;
                return TabBarView(
                  children: [
                    _ForThisPhone(stats: stats),
                    _HfSearch(stats: stats),
                    const CityGuidesTab(),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _TabsHeader extends SliverPersistentHeaderDelegate {
  _TabsHeader(this.tabs);

  final TabBar tabs;

  @override
  double get minExtent => tabs.preferredSize.height;

  @override
  double get maxExtent => tabs.preferredSize.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => ColoredBox(color: AppColors.background, child: tabs);

  @override
  bool shouldRebuild(_TabsHeader old) => old.tabs != tabs;
}

const _listPadding = EdgeInsets.fromLTRB(
  AppSpacing.md,
  AppSpacing.sm,
  AppSpacing.md,
  AppSpacing.xxxl,
);

Widget _skeletonList() => Skeletonizer(
  child: ListView(
    padding: _listPadding,
    physics: const NeverScrollableScrollPhysics(),
    children: const [
      ModelTileSkeleton(),
      ModelTileSkeleton(),
      ModelTileSkeleton(),
    ],
  ),
);

class _ForThisPhone extends StatefulWidget {
  const _ForThisPhone({required this.stats});

  final DeviceStats? stats;

  @override
  State<_ForThisPhone> createState() => _ForThisPhoneState();
}

class _ForThisPhoneState extends State<_ForThisPhone>
    with AutomaticKeepAliveClientMixin {
  bool _showAll = false;
  /// The tier they tapped; until then the suggested one.
  ModelTier? _picked;
  String _query = '';
  final Set<ModelCap> _caps = {};

  @override
  void initState() {
    super.initState();
    HfTokenStore.available.addListener(_tokenChanged);
    unawaited(HfTokenStore.refresh());
  }

  void _tokenChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    HfTokenStore.available.removeListener(_tokenChanged);
    super.dispose();
  }

  bool get _hasToken => HfTokenStore.available.value;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final stats = widget.stats;
    if (stats == null) return _skeletonList();
    return ValueListenableBuilder<TierOverrides>(
      valueListenable: RemoteCatalog.instance.current,
      builder: (context, rules, _) => ValueListenableBuilder(
        valueListenable: ModelBench.instance.results,
        builder: (context, bench, _) {
          final catalog = RemoteCatalog.instance.merge(
            const ModelCatalogService().all(stats.sdkInt),
            rules,
            stats.sdkInt,
          );
          final plan = planTiers(
            catalog,
            stats,
            rules: rules,
            measuredTps: ModelBench.instance.tpsMap,
            hasToken: _hasToken,
          );
          final tier = _picked != null && plan.pick(_picked!) != null
              ? _picked!
              : plan.suggested ?? ModelTier.fastest;
          final all = [...catalog]
            ..sort((a, b) => a.sizeBytes.compareTo(b.sizeBytes));
          final shown = filterModels(all, query: _query, caps: _caps);
          return ListView(
            padding: _listPadding,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Text(
                'Picked for this phone: ${sizeLabel(stats.totalRamBytes)} memory, ${sizeLabel(stats.freeStorageBytes)} free.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              StreamBuilder<ModelDownloadState>(
                stream: ModelDownloadManager.instance.changes,
                builder: (context, _) {
                  final recent = ModelDownloadManager.instance.recentEntries;
                  final deleted = ModelDownloadManager.instance.deletedEntries;
                  if (recent.isEmpty && deleted.isEmpty)
                    return const SizedBox.shrink();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _TierHeading(
                        icon: Iconsax.clock,
                        title: 'Recent downloads',
                        body: 'What you downloaded or started lately.',
                      ),
                      for (final e in recent)
                        ModelTile(
                          key: ValueKey('recent-${e.variantId}'),
                          entry: e,
                          fitsPhone: runsOn(e, stats, rules: rules),
                        ),
                      if (deleted.isNotEmpty)
                        _DeletedModels(
                          models: deleted,
                          fits: (e) => runsOn(e, stats, rules: rules),
                        ),
                    ],
                  );
                },
              ),
              const _TierHeading(
                icon: Iconsax.cpu,
                title: 'Choose how it answers',
                body: 'Faster or smarter: tap a card to see its models.',
              ),
              _TierChooser(
                plan: plan,
                selected: tier,
                onSelect: (t) => setState(() => _picked = t),
              ),
              const SizedBox(height: AppSpacing.sm),
              AnimatedSwitcher(
                duration: AppMotion.medium,
                switchInCurve: AppMotion.enter,
                switchOutCurve: AppMotion.exit,
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.topCenter,
                  children: [...previous, ?current],
                ),
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(
                      begin: const Offset(0, 0.03),
                      end: Offset.zero,
                    ).animate(a),
                    child: child,
                  ),
                ),
                child: KeyedSubtree(
                  key: ValueKey(tier),
                  child: plan.listOf(tier).isEmpty
                      ? _TierEmpty(tier)
                      : _TierModels(tier: tier, picks: plan.listOf(tier)),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              _AllModelsHeader(
                open: _showAll,
                count: all.length,
                onTap: () => setState(() => _showAll = !_showAll),
              ),
              if (_showAll) ...[
                const SizedBox(height: AppSpacing.sm),
                _SearchField(
                  hint: 'Search by name or family',
                  onChanged: (q) => setState(() => _query = q),
                ),
                const SizedBox(height: AppSpacing.xs),
                Wrap(
                  spacing: AppSpacing.xs,
                  children: [
                    for (final cap in ModelCap.values)
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(switch (cap) {
                          ModelCap.vision => 'Vision',
                          ModelCap.audio => 'Audio',
                          ModelCap.thinking => 'Thinking',
                          ModelCap.tools => 'Tools',
                        }, style: const TextStyle(fontSize: 12)),
                        selected: _caps.contains(cap),
                        onSelected: (on) => setState(
                          () => on ? _caps.add(cap) : _caps.remove(cap),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                if (shown.isEmpty)
                  _Empty(
                    icon: Iconsax.search_status,
                    title: 'No model matches',
                    body: 'Try another name, or turn off a filter.',
                  )
                else
                  for (final entry in shown)
                    ModelTile(
                      key: ValueKey('all-${entry.variantId}'),
                      entry: entry,
                      fitsPhone: runsOn(entry, stats, rules: rules),
                    ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// The tiers side by side. The one Saarthi would set up carries the "Pick" badge.
class _TierChooser extends StatelessWidget {
  const _TierChooser({
    required this.plan,
    required this.selected,
    required this.onSelect,
  });

  final TierPlan plan;
  final ModelTier selected;
  final ValueChanged<ModelTier> onSelect;

  @override
  Widget build(BuildContext context) => StreamBuilder<ModelDownloadState>(
    stream: ModelDownloadManager.instance.changes,
    builder: (context, _) {
      final ready = ModelDownloadManager.instance.readyIds;
      return TierGrid(
        children: [
          for (final tier in ModelTier.values)
            if (plan.pick(tier) case final p?)
              TierCard(
                tier: tier,
                selected: tier == selected,
                recommended: tier == plan.suggested,
                caption: ready.contains(p.entry.variantId)
                    ? 'Installed'
                    : sizeLabel(p.entry.sizeBytes),
                onTap: () => onSelect(tier),
              ),
        ],
      );
    },
  );
}

/// One tier's models: the best fit first, the others folded under "View more".
class _TierModels extends StatefulWidget {
  const _TierModels({required this.tier, required this.picks});

  final ModelTier tier;
  final List<TierPick> picks;

  @override
  State<_TierModels> createState() => _TierModelsState();
}

class _TierModelsState extends State<_TierModels> {
  bool _more = false;

  Widget _tile(TierPick pick) => ModelTile(
    key: ValueKey('tier-${widget.tier.name}-${pick.entry.variantId}'),
    entry: pick.entry,
    tier: null,
    estTps: pick.estTps,
  );

  @override
  Widget build(BuildContext context) {
    final picks = widget.picks;
    final rest = picks.skip(1).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tile(picks.first),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _more
              ? Column(children: [for (final p in rest) _tile(p)])
              : const SizedBox(width: double.infinity),
        ),
        if (rest.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () {
                if (_more) foldIntoView(context, duration: const Duration(milliseconds: 220));
                setState(() => _more = !_more);
              },
              icon: AnimatedRotation(
                turns: _more ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                child: const Icon(Iconsax.arrow_down_1, size: 16),
              ),
              label: Text(_more ? 'Show less' : 'View more (${rest.length})'),
            ),
          ),
      ],
    );
  }
}

/// Models the traveller deleted, folded away; each can be downloaded again.
class _DeletedModels extends StatelessWidget {
  const _DeletedModels({required this.models, required this.fits});

  final List<ModelEntry> models;
  final bool Function(ModelEntry) fits;

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
    child: ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      childrenPadding: EdgeInsets.zero,
      leading: Icon(Iconsax.trash, size: 18, color: AppColors.textSecondary),
      title: Text(
        'Deleted (${models.length})',
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          color: AppColors.textSecondary,
        ),
      ),
      subtitle: Text(
        'Tap to download any of these again',
        style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
      ),
      children: [
        for (final e in models)
          ModelTile(
            key: ValueKey('deleted-${e.variantId}'),
            entry: e,
            fitsPhone: fits(e),
          ),
      ],
    ),
  );
}

/// A section heading: a small tinted icon tile, the title and one line about it.
class _TierHeading extends StatelessWidget {
  const _TierHeading({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.sm),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 16, color: AppColors.primary),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                body,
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
  );
}

class _TierEmpty extends StatelessWidget {
  const _TierEmpty(this.tier);

  final ModelTier tier;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: AppSpacing.sm),
    padding: const EdgeInsets.all(AppSpacing.md),
    decoration: BoxDecoration(
      borderRadius: AppRadii.lgAll,
      border: Border.all(color: AppColors.border),
    ),
    child: Row(
      children: [
        Icon(Iconsax.lock, size: 16, color: AppColors.textSecondary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            '${tier.label}: no stronger model fits this phone right now.',
            style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
          ),
        ),
      ],
    ),
  );
}

class _AllModelsHeader extends StatelessWidget {
  const _AllModelsHeader({
    required this.open,
    required this.count,
    required this.onTap,
  });

  final bool open;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: AppRadii.lgAll,
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.md,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: open ? AppColors.primary : AppColors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Iconsax.category, size: 18, color: AppColors.primary),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'All models ($count)',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                Text(
                  'Search and filter everything this phone can download',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          AnimatedRotation(
            turns: open ? 0.5 : 0,
            duration: const Duration(milliseconds: 200),
            child: Icon(
              Iconsax.arrow_down_1,
              size: 20,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    ),
  );
}

class _HfSearch extends StatefulWidget {
  const _HfSearch({required this.stats});

  final DeviceStats? stats;

  @override
  State<_HfSearch> createState() => _HfSearchState();
}

class _HfSearchState extends State<_HfSearch>
    with AutomaticKeepAliveClientMixin {
  final _service = HfSearchService();
  Future<List<HfRepo>>? _results;
  String _lastQuery = '';
  final _controller = TextEditingController();
  List<String> _recent = const [];
  static const _recentKey = 'hf_recent_queries';

  @override
  void initState() {
    super.initState();
    unawaited(_loadRecent());
    // Nothing typed yet: show models that suit this phone straight away.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _results == null)
        _search(_suggestions.first, remember: false);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Queries that suit this phone's memory: smaller ones for small phones.
  List<String> get _suggestions {
    final gb = (widget.stats?.totalRamBytes ?? 0) / (1024 * 1024 * 1024);
    return gb >= 11
        ? const [
            'qwen3 4b',
            'gemma 3 4b',
            'phi 4 mini',
            'llama 3.2 3b',
            'smollm3 3b',
          ]
        : gb >= 7
        ? const [
            'qwen3 1.7b',
            'gemma 3 1b',
            'llama 3.2 1b',
            'smollm3 3b',
            'phi 4 mini',
          ]
        : const [
            'qwen3 0.6b',
            'gemma 3 270m',
            'smollm2 360m',
            'llama 3.2 1b',
            'tinyllama',
          ];
  }

  Future<void> _loadRecent() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted)
      setState(() => _recent = prefs.getStringList(_recentKey) ?? const []);
  }

  Future<void> _remember(String q) async {
    final next = [
      q,
      ..._recent.where((r) => r.toLowerCase() != q.toLowerCase()),
    ].take(6).toList();
    setState(() => _recent = next);
    await (await SharedPreferences.getInstance()).setStringList(
      _recentKey,
      next,
    );
  }

  @override
  bool get wantKeepAlive => true;

  void _search(String query, {bool remember = true}) {
    final q = query.trim();
    if (q.isEmpty) return;
    _controller.text = remember ? q : '';
    if (remember) unawaited(_remember(q));
    setState(() {
      _lastQuery = q;
      _results = _service.search(q);
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListView(
      padding: _listPadding,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        _SearchField(
          controller: _controller,
          hint: 'Search GGUF models, e.g. qwen3 0.6b',
          onSubmitted: _search,
          searchAction: true,
        ),
        const SizedBox(height: AppSpacing.sm),
        if (_recent.isNotEmpty) ...[
          Text(
            'Recent searches',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final r in _recent)
                ActionChip(
                  avatar: const Icon(Iconsax.clock, size: 14),
                  label: Text(r, style: const TextStyle(fontSize: 12)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _search(r),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        Text(
          'Suggested for this phone',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          children: [
            for (final q in _suggestions)
              ActionChip(
                avatar: const Icon(Iconsax.search_normal_1, size: 14),
                label: Text(q, style: const TextStyle(fontSize: 12)),
                visualDensity: VisualDensity.compact,
                onPressed: () => _search(q),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'GGUF models run with llama.cpp. Files are checked against Hugging Face before use.',
          style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.md),
        if (_results == null)
          _Empty(
            icon: Iconsax.global_search,
            title: 'Search Hugging Face',
            body:
                'Type a model name and press search. Small models (under 2 GB) work best on phones.',
          )
        else
          FutureBuilder<List<HfRepo>>(
            future: _results,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done)
                return _skeletonList();
              if (snapshot.hasError) {
                final message = switch (snapshot.error) {
                  HfSearchException(:final message) => message,
                  _ => 'Search did not work. Try again.',
                };
                return _Empty(
                  icon: Iconsax.wifi_square,
                  title: 'Search did not work',
                  body: message,
                  action: ('Try again', () => _search(_lastQuery)),
                );
              }
              final repos = snapshot.data!;
              if (repos.isEmpty) {
                return _Empty(
                  icon: Iconsax.search_status,
                  title: 'Nothing found',
                  body:
                      'No GGUF model matches "$_lastQuery". Try a shorter name.',
                );
              }
              return Column(
                children: [
                  for (final repo in repos)
                    _RepoCard(
                      key: ValueKey(repo.id),
                      repo: repo,
                      service: _service,
                      stats: widget.stats,
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _RepoCard extends StatefulWidget {
  const _RepoCard({
    super.key,
    required this.repo,
    required this.service,
    required this.stats,
  });

  final HfRepo repo;
  final HfSearchService service;
  final DeviceStats? stats;

  @override
  State<_RepoCard> createState() => _RepoCardState();
}

class _RepoCardState extends State<_RepoCard> {
  Future<List<HfFile>>? _files;

  void _toggle() => setState(() {
    _files = _files == null
        ? widget.service.ggufFiles(
            widget.repo.id,
            gated: widget.repo.gated,
            device: widget.stats,
          )
        : null;
  });

  @override
  Widget build(BuildContext context) {
    final repo = widget.repo;
    final open = _files != null;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: AppRadii.lgAll,
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          repo.id,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xxs),
                        Text(
                          [
                            '${_count(repo.downloads)} downloads',
                            if (repo.likes > 0) '${_count(repo.likes)} likes',
                            if (repo.gated) 'License required',
                          ].join(' · '),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    open ? Iconsax.arrow_up_2 : Iconsax.arrow_down_1,
                    size: 18,
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                0,
                AppSpacing.md,
                AppSpacing.sm,
              ),
              child: FutureBuilder<List<HfFile>>(
                future: _files,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Skeletonizer(child: ModelTileSkeleton());
                  }
                  if (snapshot.hasError) {
                    final message = switch (snapshot.error) {
                      HfSearchException(:final message) => message,
                      _ => 'Could not list the files. Try again.',
                    };
                    return Padding(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      child: Text(
                        message,
                        style: TextStyle(fontSize: 13, color: AppColors.error),
                      ),
                    );
                  }
                  final files = snapshot.data!;
                  if (files.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      child: Text(
                        'No single-file GGUF model here.',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    );
                  }
                  final stats = widget.stats;
                  return Column(
                    children: [
                      for (final file in files)
                        Builder(
                          builder: (context) {
                            final entry = file.toEntry();
                            return ModelTile(
                              key: ValueKey(entry.variantId),
                              entry: entry,
                              recommended: file.recommended,
                              fitsPhone: stats == null || runsOn(entry, stats),
                            );
                          },
                        ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  static String _count(int n) => n >= 1000000
      ? '${(n / 1000000).toStringAsFixed(1)}M'
      : n >= 1000
      ? '${(n / 1000).toStringAsFixed(1)}k'
      : '$n';
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    this.controller,
    required this.hint,
    this.onChanged,
    this.onSubmitted,
    this.searchAction = false,
  });

  final TextEditingController? controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool searchAction;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    onChanged: onChanged,
    onSubmitted: onSubmitted,
    textInputAction: searchAction
        ? TextInputAction.search
        : TextInputAction.done,
    decoration: InputDecoration(
      hintText: hint,
      prefixIcon: const Icon(Iconsax.search_normal_1, size: 18),
      filled: true,
      fillColor: AppColors.surface,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.md,
      ),
      border: OutlineInputBorder(
        borderRadius: AppRadii.lgAll,
        borderSide: BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: AppRadii.lgAll,
        borderSide: BorderSide(color: AppColors.border),
      ),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  final IconData icon;
  final String title;
  final String body;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
    child: Column(
      children: [
        Icon(icon, size: 32, color: AppColors.textSecondary),
        const SizedBox(height: AppSpacing.md),
        Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          body,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: AppColors.textSecondary,
          ),
        ),
        if (action != null) ...[
          const SizedBox(height: AppSpacing.md),
          OutlinedButton(onPressed: action!.$2, child: Text(action!.$1)),
        ],
      ],
    ),
  );
}
