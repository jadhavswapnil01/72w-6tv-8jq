import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../utils/app_colors.dart';
import '../../me/tastes.dart';
import 'chat_v2_api.dart';

/// Opens "What Saarthi knows about you": the preferences Saarthi keeps on the server so answers
/// fit (food, pace, budget...). Each can be deleted; all of it can be.
Future<void> showSaarthiMemory(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const SafeArea(child: _MemorySheet()),
    );

IconData _memoryIcon(String key) => switch (key) {
  'diet' => Icons.restaurant_outlined,
  'pace' => Iconsax.timer_1,
  'budget' => Icons.currency_rupee,
  'interests' => Iconsax.heart,
  'mobility' => Icons.accessible_outlined,
  'language' => Iconsax.translate,
  'travelling_with' => Iconsax.people,
  'avoid' => Iconsax.forbidden_2,
  'health_note' => Iconsax.health,
  _ => Iconsax.note_1,
};

class _MemorySheet extends StatefulWidget {
  const _MemorySheet();

  @override
  State<_MemorySheet> createState() => _MemorySheetState();
}

class _MemorySheetState extends State<_MemorySheet> {
  final _api = ChatV2Api.instance;
  List<MemoryItem>? _items;
  Map<String, String> _keys = const {};
  String? _error;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final (items, keys) = await _api.memory();
      if (mounted)
        setState(() {
          _items = items;
          _keys = keys;
        });
    } catch (e) {
      if (mounted)
        setState(
          () => _error = e is ChatV2Exception
              ? e.message
              : 'Saarthi could not be reached. Check your connection and try again.',
        );
    }
  }

  Future<void> _run(Future<void> Function() op) async {
    setState(() => _working = true);
    try {
      await op();
      await _load();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              e is ChatV2Exception ? e.message : 'That did not work. Try again.',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _forgetAll() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Forget everything?'),
        content: const Text(
          'Saarthi deletes all it remembers about you. Your chats on this phone stay.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Forget all'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await _run(() => _api.forget());
    unawaited(TasteStore.instance.load().catchError((Object _) {})); // what it learned went with it
  }

  Future<void> _add() async {
    final added = await showModalBottomSheet<(String, String)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _AddMemory(keys: _keys),
    );
    if (added != null) await _run(() => _api.remember(added.$1, added.$2));
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'What Saarthi knows about you',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                if (_working)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: Text(
              'Things you told Saarthi about yourself, so its answers fit you. Delete anything you like.',
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          Flexible(
            child: switch ((items, _error)) {
              (_, final String error) => _Message(
                icon: Iconsax.cloud_cross,
                title: 'Could not load',
                body: error,
                action: 'Try again',
                onAction: _load,
              ),
              (null, _) => const Padding(
                padding: EdgeInsets.all(AppSpacing.xxl),
                child: Center(child: CircularProgressIndicator()),
              ),
              (final List<MemoryItem> list, _) when list.isEmpty => _Message(
                icon: Iconsax.note_favorite,
                title: 'Nothing yet',
                body:
                    'Tell Saarthi things like "I am vegetarian" or "we travel slowly with a toddler", '
                    'or add one here.',
                action: 'Add something',
                onAction: _add,
              ),
              (final List<MemoryItem> list, _) => ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                children: [
                  for (final m in list)
                    ListTile(
                      leading: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.12),
                          borderRadius: AppRadii.mdAll,
                        ),
                        child: Icon(
                          _memoryIcon(m.key),
                          size: 19,
                          color: AppColors.primary,
                        ),
                      ),
                      title: Text(
                        m.value,
                        style: TextStyle(
                          fontSize: 14.5,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        m.source == 'chat'
                            ? '${m.label} · noted from a chat'
                            : m.label,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      trailing: IconButton(
                        tooltip: 'Delete',
                        icon: Icon(
                          Iconsax.trash,
                          size: 19,
                          color: AppColors.errorText,
                        ),
                        onPressed: _working
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                unawaited(_run(() => _api.forget(m.key)));
                              },
                      ),
                    ),
                ],
              ),
            },
          ),
          if (items != null && items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _working ? null : _forgetAll,
                      icon: const Icon(Iconsax.trash, size: 18),
                      label: const Text('Forget all'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.errorText,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _working ? null : _add,
                      icon: const Icon(Iconsax.add, size: 18),
                      label: const Text('Add'),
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

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.body,
    required this.action,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String body;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.xl,
      AppSpacing.lg,
      AppSpacing.xl,
      AppSpacing.xl,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: AppColors.primary),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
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
        const SizedBox(height: AppSpacing.lg),
        FilledButton.tonal(onPressed: onAction, child: Text(action)),
      ],
    ),
  );
}

class _AddMemory extends StatefulWidget {
  const _AddMemory({required this.keys});

  final Map<String, String> keys;

  @override
  State<_AddMemory> createState() => _AddMemoryState();
}

class _AddMemoryState extends State<_AddMemory> {
  final _text = TextEditingController();
  late String _key = widget.keys.containsKey('diet')
      ? 'diet'
      : (widget.keys.keys.firstOrNull ?? 'other');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final v = _text.text.trim();
    if (v.isEmpty) return;
    Navigator.pop(context, (_key, v));
  }

  @override
  Widget build(BuildContext context) {
    final keys = widget.keys.isEmpty ? const {'other': 'Other'} : widget.keys;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Tell Saarthi about you',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final e in keys.entries)
                ChoiceChip(
                  avatar: Icon(_memoryIcon(e.key), size: 16),
                  label: Text(e.value),
                  selected: _key == e.key,
                  onSelected: (_) => setState(() => _key = e.key),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _text,
            autofocus: true,
            maxLength: 300,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              labelText: keys[_key] ?? 'Note',
              hintText: switch (_key) {
                'diet' => 'Vegetarian, no onion or garlic',
                'pace' => 'Slow, two or three places a day',
                'budget' => 'Mid-range',
                'travelling_with' => 'Two children under 10',
                'mobility' => 'Use a wheelchair',
                _ => null,
              },
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: ListenableBuilder(
              listenable: _text,
              builder: (context, _) => FilledButton(
                onPressed: _text.text.trim().isEmpty ? null : _save,
                child: const Text('Save'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
