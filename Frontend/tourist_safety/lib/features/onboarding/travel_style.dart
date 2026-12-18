import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../ai/assistant/chat_v2_api.dart';

/// One choice: what Saarthi stores (its words go into the traveller's memory) and how it looks.
@immutable
class StyleOption {
  const StyleOption(this.value, this.label, this.icon);

  final String value;
  final String label;
  final IconData icon;
}

/// One question of "Make Saarthi yours": a memory key, a few chips, one or many picks.
@immutable
class StyleQuestion {
  const StyleQuestion(this.key, this.title, this.icon, this.options, {this.many = false});

  final String key;
  final String title;
  final IconData icon;
  final List<StyleOption> options;
  final bool many;
}

const styleQuestions = <StyleQuestion>[
  StyleQuestion('interests', 'What do you enjoy?', Iconsax.heart, many: true, [
    StyleOption('nature', 'Nature', Iconsax.tree),
    StyleOption('heritage', 'Heritage', Iconsax.building_4),
    StyleOption('food', 'Food', Iconsax.coffee),
    StyleOption('adventure', 'Adventure', Iconsax.flash_1),
    StyleOption('temples and spiritual places', 'Temples', Icons.temple_hindu_outlined),
    StyleOption('shopping and markets', 'Markets', Iconsax.shop),
    StyleOption('photography', 'Photos', Iconsax.camera),
    StyleOption('hidden gems', 'Hidden gems', Iconsax.discover),
    StyleOption('nightlife', 'Nightlife', Iconsax.moon),
  ]),
  StyleQuestion('pace', 'Your pace', Iconsax.timer_1, [
    StyleOption('relaxed, few places a day', 'Relaxed', Iconsax.coffee),
    StyleOption('balanced', 'Balanced', Iconsax.weight),
    StyleOption('packed, see as much as possible', 'Packed', Iconsax.flash_1),
  ]),
  StyleQuestion('diet', 'Food', Iconsax.reserve, [
    StyleOption('vegetarian', 'Vegetarian', Iconsax.tree),
    StyleOption('eats everything', 'Non-veg', Iconsax.reserve),
    StyleOption('vegan', 'Vegan', Icons.eco_outlined),
    StyleOption('Jain food', 'Jain', Icons.spa_outlined),
  ]),
  StyleQuestion('budget', 'Budget', Iconsax.wallet_2, [
    StyleOption('budget', 'Saver', Iconsax.wallet_minus),
    StyleOption('mid-range', 'Mid-range', Iconsax.wallet_2),
    StyleOption('comfort', 'Comfort', Iconsax.crown_1),
  ]),
  StyleQuestion('travelling_with', 'Travelling with', Iconsax.people, [
    StyleOption('solo', 'Solo', Iconsax.user),
    StyleOption('partner', 'Partner', Iconsax.lovely),
    StyleOption('family with children', 'Family', Iconsax.people),
    StyleOption('friends', 'Friends', Iconsax.profile_2user),
    StyleOption('elderly parents', 'Parents', Iconsax.user_tick),
  ]),
];

/// What the traveller picked, kept on the phone (Explore ranks places by it) and sent to Saarthi's
/// memory (chat uses it, and they can see and change it in "What Saarthi knows about me").
class TravelStyle {
  TravelStyle._();

  static const _picksKey = 'travel_style.picks';
  static const _offeredKey = 'travel_style.offered';
  static const _syncedKey = 'travel_style.synced';

  /// The picks by question key; values are option values.
  static final picks = ValueNotifier<Map<String, Set<String>>>(const {});

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getStringList(_picksKey) ?? const [];
    final out = <String, Set<String>>{};
    for (final line in raw) {
      final i = line.indexOf('=');
      if (i > 0) out.putIfAbsent(line.substring(0, i), () => {}).add(line.substring(i + 1));
    }
    picks.value = out;
  }

  /// The interests picked, as option values ("nature", "food"...).
  static Set<String> get interests => picks.value['interests'] ?? const {};

  static Future<bool> offered() async => (await SharedPreferences.getInstance()).getBool(_offeredKey) ?? false;

  /// The picks on the phone are also in Saarthi's memory.
  static Future<bool> synced() async => (await SharedPreferences.getInstance()).getBool(_syncedKey) ?? false;

  static Future<void> markOffered() async => (await SharedPreferences.getInstance()).setBool(_offeredKey, true);

  /// Keeps [chosen] on the phone only, marked as not yet in Saarthi's memory: sign-up picks, before the
  /// account can be written to. The start-up after sign-in sends them.
  static Future<void> keepLocally(Map<String, Set<String>> chosen) async {
    picks.value = {
      for (final e in chosen.entries)
        if (e.value.isNotEmpty) e.key: {...e.value},
    };
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_picksKey, [
      for (final e in picks.value.entries)
        for (final v in e.value) '${e.key}=$v',
    ]);
    await p.setBool(_syncedKey, false);
    await p.setBool(_offeredKey, true);
  }

  /// Keeps the picks and sends them to Saarthi's memory. Returns false when the server could not be
  /// reached (the picks stay on the phone and are sent again next time).
  static Future<bool> save(Map<String, Set<String>> chosen) async {
    picks.value = {
      for (final e in chosen.entries)
        if (e.value.isNotEmpty) e.key: {...e.value},
    };
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_picksKey, [
      for (final e in picks.value.entries)
        for (final v in e.value) '${e.key}=$v',
    ]);
    try {
      for (final e in picks.value.entries) {
        await ChatV2Api.instance.remember(e.key, e.value.join(', '));
      }
      await p.setBool(_syncedKey, true);
      return true;
    } catch (e) {
      await p.setBool(_syncedKey, false);
      debugPrint('[style] not sent to memory yet: $e');
      return false;
    }
  }
}

/// "Make Saarthi yours": a few taps (what they enjoy, pace, food, budget, who with), shown once after
/// the first sign-in and kept in Saarthi's memory. Skip is always there; nothing is required.
class TravelStyleScreen extends StatefulWidget {
  const TravelStyleScreen({super.key});

  @override
  State<TravelStyleScreen> createState() => _TravelStyleScreenState();
}

class _TravelStyleScreenState extends State<TravelStyleScreen> {
  final _chosen = <String, Set<String>>{};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(
      TravelStyle.load().then((_) {
        if (mounted)
          setState(
            () => _chosen.addAll({
              for (final e in TravelStyle.picks.value.entries) e.key: {...e.value},
            }),
          );
      }),
    );
  }

  void _toggle(StyleQuestion q, StyleOption o) {
    HapticFeedback.selectionClick();
    setState(() {
      final set = _chosen.putIfAbsent(q.key, () => {});
      if (set.contains(o.value)) {
        set.remove(o.value);
      } else {
        if (!q.many) set.clear();
        set.add(o.value);
      }
    });
  }

  Future<void> _done() async {
    setState(() => _saving = true);
    final sent = await TravelStyle.save(_chosen);
    await TravelStyle.markOffered();
    if (!mounted) return;
    if (!sent) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Saved on this phone. Saarthi learns it when you are online.')));
    }
    _close();
  }

  Future<void> _skip() async {
    await TravelStyle.markOffered();
    if (mounted) _close();
  }

  void _close() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(Routes.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final count = _chosen.values.fold<int>(0, (n, s) => n + s.length);
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        actions: [TextButton(onPressed: _saving ? null : _skip, child: const Text('Skip'))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, 120),
        children: [
          const IconDisc(Iconsax.magic_star, size: 56),
          const SizedBox(height: AppSpacing.md),
          Text('Make Saarthi yours', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'A few taps, and ideas, plans and answers fit you',
            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          for (final q in styleQuestions) ...[
            const SizedBox(height: AppSpacing.xl),
            Row(
              children: [
                Icon(q.icon, size: 18, color: scheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Text(q.title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                if (q.many) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Text('pick any', style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final o in q.options)
                  FilterChip(
                    avatar: Icon(o.icon, size: 16),
                    label: Text(o.label),
                    showCheckmark: false,
                    selected: _chosen[q.key]?.contains(o.value) ?? false,
                    onSelected: (_) => _toggle(q, o),
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.xl),
          Row(
            children: [
              Icon(Iconsax.lock_1, size: 16, color: scheme.onSurfaceVariant),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'Change or delete any of it in Settings, What Saarthi knows about me',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _saving || count == 0 ? null : _done,
            child: _saving
                ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(count == 0 ? 'Pick a few' : 'Done'),
          ),
        ),
      ),
    );
  }
}
