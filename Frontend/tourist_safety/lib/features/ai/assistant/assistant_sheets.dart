import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../../../utils/app_colors.dart';
import '../../dev/dev_access.dart';
import '../../me/tastes.dart';
import 'assistant_models.dart';
import 'assistant_prefs.dart';
import 'assistant_privacy.dart';
import 'assistant_store.dart';
import 'forgotten_chats.dart';
import 'saarthi_memory_sheet.dart';

enum ConsentChoice { once, always, no }

/// Asks before a question carries personal details to the server. Returns null when dismissed
/// (treated as "don't share").
Future<ConsentChoice?> showConsentSheet(
  BuildContext context,
  Set<ShareCategory> asking,
) {
  final what = asking.map((c) => c.label).join(' and ');
  return showModalBottomSheet<ConsentChoice>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Share $what with Saarthi\'s server?',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'This answer is better with it. It is sent to Saarthi\'s server and the AI service it uses, '
              'for this question only. Without it, Saarthi still answers, more generally. '
              'Your emergency contacts are never sent.',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(ctx, ConsentChoice.once),
                child: const Text('Share this time'),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(ctx, ConsentChoice.always),
                child: const Text('Always allow'),
              ),
            ),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () => Navigator.pop(ctx, ConsentChoice.no),
                child: const Text('Don\'t share'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// What Saarthi may be told, per kind of detail, and how exact a location may be.
Future<void> showPrivacySheet(BuildContext context) async {
  await AssistantPrivacy.instance.load();
  await AssistantPrefs.instance.load();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => const SafeArea(child: SaarthiSettingsBody()),
  );
}

/// Everything Saarthi can be told or allowed to do: tools, answer length, and what may be shared.
/// Used by the assistant's sheet and by the settings page.
class SaarthiSettingsBody extends StatelessWidget {
  const SaarthiSettingsBody({super.key, this.pageStyle = false});

  /// On a full page the title is the page's own.
  final bool pageStyle;

  @override
  Widget build(BuildContext context) {
    final privacy = AssistantPrivacy.instance;
    final prefs = AssistantPrefs.instance;
    return Material(
      type: MaterialType.transparency,
      child: ValueListenableBuilder<int>(
        valueListenable: privacy.changes,
        builder: (context, _, __) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            0,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!pageStyle)
                Text(
                  'Saarthi settings',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              const _SettingsHeading('Answers'),
              ValueListenableBuilder<AnswerStyle>(
                valueListenable: prefs.style,
                builder: (context, style, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<AnswerStyle>(
                        showSelectedIcon: false,
                        segments: [
                          for (final s in AnswerStyle.values)
                            ButtonSegment(value: s, label: Text(s.label)),
                        ],
                        selected: {style},
                        onSelectionChanged: (s) => prefs.setStyle(s.first),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.xs),
                      child: Text(
                        style.hint,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const _SettingsHeading('Tools'),
              ValueListenableBuilder<bool>(
                valueListenable: prefs.tools,
                builder: (context, on, _) => SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Let Saarthi use tools'),
                  subtitle: const Text(
                    'Looks things up in your city guide, and opens the dialer or maps when you ask. '
                    'Needs an offline model that supports tools. Nothing is called or sent by itself.',
                  ),
                  value: on,
                  onChanged: prefs.setTools,
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Iconsax.cpu),
                title: const Text('Offline model and city guides'),
                subtitle: const Text(
                  'Choose what answers when there is no internet',
                ),
                trailing: const Icon(Iconsax.arrow_right_3, size: 18),
                onTap: () => context.push(Routes.models),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Iconsax.note_favorite),
                title: const Text('What Saarthi knows about you'),
                subtitle: const Text(
                  'Preferences you told it, like food or pace. See or delete them.',
                ),
                trailing: const Icon(Iconsax.arrow_right_3, size: 18),
                onTap: () => showSaarthiMemory(context),
              ),
              DevSwitch(
                TasteStore.flag,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Iconsax.heart),
                  title: const Text('What you like'),
                  subtitle: const Text('What Saarthi learned, and how to change it'),
                  trailing: const Icon(Iconsax.arrow_right_3, size: 18),
                  onTap: () => context.push(Routes.settingsTaste),
                ),
              ),
              const _SettingsHeading('What Saarthi may share'),
              Text(
                'Only when you are online. An answer written on this phone stays here when it holds something you do not share. '
                'Emergency contacts never leave the phone through the assistant.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Send my city with questions'),
                subtitle: const Text(
                  'Just the city name, so answers fit where you are',
                ),
                value: privacy.baseCity,
                onChanged: privacy.setBaseCity,
              ),
              for (final c in ShareCategory.values) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(switch (c) {
                  ShareCategory.location =>
                    'Exact location (for "near me" questions)',
                  ShareCategory.health => 'Health conditions',
                  ShareCategory.itinerary => 'Trip plans',
                }, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: AppSpacing.xs),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ShareMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: ShareMode.never,
                        label: Text('Never'),
                      ),
                      ButtonSegment(
                        value: ShareMode.ask,
                        label: Text('Ask me'),
                      ),
                      ButtonSegment(
                        value: ShareMode.always,
                        label: Text('Always'),
                      ),
                    ],
                    selected: {privacy.modeOf(c)},
                    onSelectionChanged: (s) => privacy.setMode(c, s.first),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Text(
                'Location detail when shared',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppSpacing.xs),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<LocationDetail>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: LocationDetail.city,
                      label: Text('City'),
                    ),
                    ButtonSegment(
                      value: LocationDetail.approximate,
                      label: Text('~1 km'),
                    ),
                    ButtonSegment(
                      value: LocationDetail.precise,
                      label: Text('Exact'),
                    ),
                  ],
                  selected: {
                    privacy.ceiling == LocationDetail.none
                        ? LocationDetail.city
                        : privacy.ceiling,
                  },
                  onSelectionChanged: (s) => privacy.setCeiling(s.first),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsHeading extends StatelessWidget {
  const _SettingsHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.sm),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 14.5,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
      ),
    ),
  );
}

/// Saved conversations; returns the one to open (or `''` for a new chat), null if dismissed.
Future<String?> showHistorySheet(
  BuildContext context, {
  required String? currentId,
}) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _HistorySheet(currentId: currentId),
  );
}

class _HistorySheet extends StatefulWidget {
  const _HistorySheet({required this.currentId});

  final String? currentId;

  @override
  State<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<_HistorySheet> {
  late Future<List<AssistantConversation>> _list = AssistantStore.instance
      .conversations();

  String _when(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes} min ago';
    if (diff.inDays < 1) return '${diff.inHours} h ago';
    if (diff.inDays < 2) return 'Yesterday';
    return '${diff.inDays} days ago';
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.md,
                AppSpacing.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Chat history',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => Navigator.pop(context, ''),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New chat'),
                  ),
                ],
              ),
            ),
            Flexible(
              child: FutureBuilder<List<AssistantConversation>>(
                future: _list,
                builder: (context, snap) {
                  final items = snap.data ?? const [];
                  if (snap.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(AppSpacing.xl),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (items.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Text(
                        'No saved chats yet. Chats are kept on this phone for 30 days.',
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                    );
                  }
                  return ListView.builder(
                    shrinkWrap: true,
                    itemCount: items.length,
                    itemBuilder: (context, i) {
                      final c = items[i];
                      return ListTile(
                        selected: c.id == widget.currentId,
                        title: Text(
                          c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${_when(c.updatedAt)} · ${c.messageCount} messages',
                        ),
                        trailing: IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(Icons.delete_outline, size: 20),
                          onPressed: () async {
                            await AssistantStore.instance.delete(c.id);
                            unawaited(ForgottenChats.add(c.id));
                            if (!mounted) return;
                            if (c.id == widget.currentId) {
                              Navigator.pop(context, '');
                            } else {
                              setState(
                                () => _list = AssistantStore.instance
                                    .conversations(),
                              );
                            }
                          },
                        ),
                        onTap: () => Navigator.pop(context, c.id),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
