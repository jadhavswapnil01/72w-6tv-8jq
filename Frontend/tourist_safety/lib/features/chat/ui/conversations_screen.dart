import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/core/ui/motion.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../../../widgets/loading_skeleton.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';

import '../../../app/routes.dart';
import '../../../app/shell/saarthi_bottom_bar.dart';
import '../../../app/shell/saarthi_top_bar.dart';
import '../../../app/shell/shell_tabs.dart';
import '../../../app/shell/tab_activity.dart';
import '../../../main_screen.dart' show MainShell;
import '../../../app/theme/tokens.dart';
import '../../../core/ui/glance.dart' show PointLine;
import '../../../screens/groups/create_group_screen.dart';
import '../chat_service.dart';
import '../data/chat_models.dart';
import '../../people/person_safety.dart';
import '../mentions.dart' show mentionMark;
import 'chat_format.dart';
import 'chat_sections.dart';
import 'chat_view.dart';
import 'widgets/avatar_peek.dart';
import 'widgets/conversation_tile.dart';
import 'widgets/message_hit_tile.dart';

/// The Chat tab's Messages section: every group chat and direct chat, newest activity first.
class ConversationsScreen extends StatelessWidget {
  const ConversationsScreen({
    super.key,
    this.view,
    this.now,
    this.onOpen,
    this.onOpenGroups,
  });

  /// The chat to show (the signed-in session when left out).
  final ChatView? view;
  final DateTime Function()? now;
  final ValueChanged<String>? onOpen;
  final VoidCallback? onOpenGroups;

  @override
  Widget build(BuildContext context) {
    final given = view;
    final body = given != null
        ? _List(
            view: given,
            now: now ?? DateTime.now,
            onOpen: onOpen,
            onOpenGroups: onOpenGroups,
          )
        : ValueListenableBuilder(
            valueListenable: ChatService.instance.current,
            builder: (context, session, _) => session == null
                ? _Empty(top: _top(context), onOpenGroups: onOpenGroups)
                : _List(
                    view: session,
                    now: now ?? DateTime.now,
                    onOpen: onOpen,
                    onOpenGroups: onOpenGroups,
                  ),
          );
    // The theme's background (Scaffold's default): it follows a switch between light and dark.
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: body),
          Positioned(
            top: ChatSectionBar.topOf(context),
            left: 0,
            right: 0,
            child: ChatSectionBar(saarthiKey: ChatTourKeys.messagesSwitch, messagesKey: ChatTourKeys.messagesSegment),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SaarthiTopBar(
              title: 'Messages',
              icon: Iconsax.message_text_1,
              compactStatus: true,
              actions: [
                IconButton(
                  tooltip: 'Join a group',
                  icon: const Icon(Iconsax.scan_barcode),
                  onPressed: () => context.push(Routes.join),
                ),
                IconButton(
                  tooltip: 'New group',
                  icon: const Icon(Iconsax.people),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const CreateGroupScreen()),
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

/// Below the floating top bar and clear of its shadow (it reaches about 24 dp under the bar).
double _top(BuildContext context) =>
    MediaQuery.paddingOf(context).top +
    AppBars.gap +
    AppBars.topHeight +
    AppSpacing.xs +
    ChatSectionBar.height +
    AppSpacing.md;

double _bottom(BuildContext context) =>
    MediaQuery.paddingOf(context).bottom +
    AppBars.gap +
    AppBars.bottomHeight +
    SaarthiBottomBar.sosOverhang;

enum _Filter { all, unread, groups, people }

class _List extends StatefulWidget {
  const _List({
    required this.view,
    required this.now,
    this.onOpen,
    this.onOpenGroups,
  });

  final ChatView view;
  final DateTime Function() now;
  final ValueChanged<String>? onOpen;
  final VoidCallback? onOpenGroups;

  @override
  State<_List> createState() => _ListState();
}

class _ListState extends State<_List> {
  final _search = TextEditingController();
  _Filter _filter = _Filter.all;

  /// Older messages matching the search, and the search they answer (they arrive a moment after
  /// the chats, from the phone's database; a newer search replaces an answer still on its way).
  List<ChatMessage> _found = const [];
  String _foundFor = '';
  int _asked = 0;

  /// One stream for the life of this State (a new one per build reset the StreamBuilder on every keystroke).
  late Stream<List<ChatConversation>> _conversations = widget.view
      .watchConversations();

  /// The list is on screen: the Chat tab, its Messages section, the app in front (spec §5.22).
  final _tab = TabActivity(tab: ShellTabs.chat, current: MainShell.currentTab);

  void _shown() => widget.view.onScreen(
    this,
    visible: _tab.value && ChatSections.current.value == ChatSection.messages,
  );

  @override
  void didUpdateWidget(_List old) {
    super.didUpdateWidget(old);
    if (!identical(old.view, widget.view)) {
      old.view.onScreen(this, visible: false);
      _conversations = widget.view.watchConversations();
      _shown();
    }
  }

  @override
  void initState() {
    super.initState();
    _search.addListener(_searched);
    PersonSafety.instance.addListener(_safetyChanged);
    PersonSafety.instance.ensureLoaded();
    _tab.addListener(_shown);
    ChatSections.current.addListener(_shown);
    _shown();
  }

  @override
  void dispose() {
    PersonSafety.instance.removeListener(_safetyChanged);
    ChatSections.current.removeListener(_shown);
    _tab
      ..removeListener(_shown)
      ..dispose();
    widget.view.onScreen(this, visible: false);
    _search.dispose();
    super.dispose();
  }

  void _safetyChanged() {
    if (mounted) setState(() {});
  }

  void _searched() {
    setState(() {});
    final q = _search.text.trim();
    if (q == _foundFor) return;
    final ticket = ++_asked;
    if (q.isEmpty) {
      _found = const [];
      _foundFor = '';
      return;
    }
    widget.view
        .searchMessages(q)
        .then(
          (found) {
            if (!mounted || ticket != _asked) return;
            setState(() {
              _found = found;
              _foundFor = q;
            });
          },
          onError: (Object _) {
            if (!mounted || ticket != _asked) return;
            setState(() {
              _found = const [];
              _foundFor = q;
            });
          },
        );
  }

  bool _passes(ChatConversation c) => switch (_filter) {
    _Filter.all => true,
    _Filter.unread => c.unread > 0,
    _Filter.groups => c.kind == ConversationKind.group,
    _Filter.people => c.kind == ConversationKind.direct,
  };

  bool _keep(ChatConversation c) {
    if (!_passes(c)) return false;
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return true;
    final last = c.lastMessage;
    final said = last == null
        ? ''
        : previewOf(
            last,
            meId: widget.view.meId,
            group: c.kind == ConversationKind.group,
          ).replaceAll(mentionMark, '');
    return c.title.toLowerCase().contains(q) || said.toLowerCase().contains(q);
  }

  void _open(String id) =>
      (widget.onOpen ?? (id) => context.push(Routes.conversation(id)))(id);

  @override
  Widget build(BuildContext context) {
    final top = _top(context);
    final view = widget.view;
    return StreamBuilder<List<ChatConversation>>(
      stream: _conversations,
      builder: (context, snap) {
        // A direct chat opened but never written in is not a conversation yet, and blocked peers are hidden.
        final list = snap.data
            ?.where(
              (c) =>
                  (c.kind != ConversationKind.direct ||
                      c.lastMessage != null) &&
                  !(c.isDirect &&
                      c.peerId != null &&
                      PersonSafety.instance.isBlocked(c.peerId!)),
            )
            .toList();
        if (list == null)
          return _Loading(top: top, meId: view.meId, now: widget.now());
        if (list.isEmpty)
          return _Empty(top: top, onOpenGroups: widget.onOpenGroups);
        final shown = list.where(_keep).toList();
        final unread = list.where((c) => c.unread > 0).length;
        final query = _search.text.trim();
        final searching = query.isNotEmpty;
        final waiting = searching && _foundFor != query;
        final byId = {for (final c in list) c.id: c};
        final hits = [
          if (searching && !waiting)
            for (final m in _found)
              if (byId[m.conversationId] case final c? when _passes(c))
                (message: m, conversation: c),
        ];
        final bottom = _bottom(context);
        return StreamBuilder<Set<String>>(
          stream: view.aiAnswering,
          initialData: view.answeringNow,
          builder: (context, answering) => RefreshIndicator(
            edgeOffset: top,
            onRefresh: view.refresh,
            child: EntranceScope(
              child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    top,
                    AppSpacing.lg,
                    AppSpacing.md,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _SearchField(controller: _search),
                        const SizedBox(height: AppSpacing.md),
                        _Filters(
                          value: _filter,
                          unread: unread,
                          onChanged: (f) => setState(() => _filter = f),
                        ),
                      ],
                    ),
                  ),
                ),
                if (shown.isEmpty && hits.isEmpty)
                  SliverToBoxAdapter(
                    // Nothing yet while older messages are still being looked through.
                    child: waiting
                        ? const SizedBox.shrink()
                        : _NoMatch(
                            query: query,
                            onClear: () => setState(() {
                              _search.clear();
                              _filter = _Filter.all;
                            }),
                          ),
                  ),
                if (searching && shown.isNotEmpty) const _Heading('Chats'),
                if (shown.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      0,
                      AppSpacing.lg,
                      hits.isEmpty ? bottom : AppSpacing.md,
                    ),
                    sliver: SliverList.separated(
                      itemCount: shown.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.sm),
                      itemBuilder: (context, i) => Entrance(
                        key: ValueKey('conversation-${shown[i].id}'),
                        order: i,
                        child: ConversationTyping(
                        typists: view.typingChanges,
                        now: view.typingNow,
                        conversation: shown[i],
                        builder: (context, typing) => ConversationTile(
                          conversation: shown[i],
                          meId: view.meId,
                          now: widget.now(),
                          writing:
                              answering.data?.contains(shown[i].id) ?? false,
                          typing: typing,
                          boxed: true,
                          onTap: () => _open(shown[i].id),
                          onAvatar: () => unawaited(showAvatarPeek(context, shown[i], onMessage: () => _open(shown[i].id))),
                        ),
                      ),
                      ),
                    ),
                  ),
                if (hits.isNotEmpty) ...[
                  const _Heading('Messages'),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      0,
                      AppSpacing.lg,
                      bottom,
                    ),
                    sliver: SliverList.separated(
                      itemCount: hits.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.sm),
                      itemBuilder: (context, i) => MessageHitTile(
                        key: ValueKey('hit-${hits[i].message.id}'),
                        message: hits[i].message,
                        conversation: hits[i].conversation,
                        query: query,
                        meId: view.meId,
                        now: widget.now(),
                        onTap: () => _open(hits[i].conversation.id),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            ),
          ),
        );
      },
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final card = listCardColors(Theme.of(context));
    final pill = OutlineInputBorder(
      borderRadius: AppRadii.pillAll,
      borderSide: BorderSide(color: card.edge),
    );
    return TextField(
      controller: controller,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: 'Search chats',
        prefixIcon: Icon(
          Iconsax.search_normal_1,
          size: 20,
          color: scheme.onSurfaceVariant,
        ),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                onPressed: controller.clear,
                icon: Icon(
                  Iconsax.close_circle,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ),
        filled: true,
        fillColor: card.fill,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        border: pill,
        enabledBorder: pill,
        focusedBorder: pill.copyWith(
          borderSide: BorderSide(color: scheme.primary, width: 1.4),
        ),
      ),
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.value,
    required this.unread,
    required this.onChanged,
  });

  final _Filter value;
  final int unread;
  final ValueChanged<_Filter> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final card = listCardColors(theme);
    Widget chip(_Filter f, String label, {int count = 0}) {
      final on = value == f;
      return Semantics(
        button: true,
        selected: on,
        label: count > 0 ? '$label, $count' : label,
        excludeSemantics: true,
        child: Material(
          color: on ? scheme.primary : card.fill,
          shape: StadiumBorder(
            side: BorderSide(color: on ? scheme.primary : card.edge),
          ),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => onChanged(f),
            child: ConstrainedBox(
              // 40 dp tall; the Wrap's 8 dp run spacing keeps neighbouring targets apart.
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md + 2,
                  vertical: AppSpacing.xs + 3,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: on ? scheme.onPrimary : scheme.onSurface,
                        fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    if (count > 0) ...[
                      const SizedBox(width: AppSpacing.xs + 2),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs + 2,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: on
                              ? scheme.onPrimary.withValues(alpha: 0.2)
                              : scheme.primary.withValues(alpha: 0.16),
                          borderRadius: AppRadii.pillAll,
                        ),
                        child: Text(
                          count > 99 ? '99+' : '$count',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: on ? scheme.onPrimary : scheme.primary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        chip(_Filter.all, 'All'),
        chip(_Filter.unread, 'Unread', count: unread),
        chip(_Filter.groups, 'Groups'),
        chip(_Filter.people, 'People'),
      ],
    );
  }
}

/// A section's name in search results: Chats, Messages.
class _Heading extends StatelessWidget {
  const _Heading(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg + AppSpacing.xs,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      sliver: SliverToBoxAdapter(
        child: Semantics(
          header: true,
          child: Text(
            label,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ),
    );
  }
}

class _NoMatch extends StatelessWidget {
  const _NoMatch({required this.query, required this.onClear});

  final String query;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.xxl,
        AppSpacing.xl,
        AppSpacing.xl,
      ),
      child: Column(
        children: [
          Icon(Iconsax.search_status, size: 40, color: scheme.onSurfaceVariant),
          const SizedBox(height: AppSpacing.md),
          Text(
            query.isEmpty
                ? 'No chats here'
                : 'No chats or messages match "$query"',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextButton(
            onPressed: onClear,
            child: Text(query.isEmpty ? 'Show all chats' : 'Clear search'),
          ),
        ],
      ),
    );
  }
}

/// Card shapes while the phone reads the list.
class _Loading extends StatelessWidget {
  const _Loading({required this.top, required this.meId, required this.now});

  final double top;
  final String meId;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final at = now.millisecondsSinceEpoch;
    return LoadingSkeleton(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          AppSpacing.lg,
          top,
          AppSpacing.lg,
          _bottom(context),
        ),
        children: [
          const Bone(height: 48, borderRadius: AppRadii.pillAll),
          const SizedBox(height: AppSpacing.md),
          const Row(
            children: [
              Bone.button(words: 1),
              SizedBox(width: AppSpacing.sm),
              Bone.button(words: 1),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          for (final (i, title) in const [
            'Group name',
            'Someone you met',
            'Another group',
          ].indexed) ...[
            ConversationTile(
              conversation: ChatConversation(
                id: 'shape-$i',
                kind: ConversationKind.direct,
                title: title,
                updatedAt: at,
                lastMessage: ChatMessage(
                  id: 'shape-$i',
                  conversationId: 'shape-$i',
                  senderId: 'x',
                  kind: ChatKind.text,
                  body: 'The last message in this conversation',
                  origin: ChatOrigin.online,
                  createdAt: at,
                  state: DeliveryState.received,
                ),
              ),
              meId: meId,
              now: now,
              writing: false,
              boxed: true,
              onTap: () {},
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.top, this.onOpenGroups});

  final double top;
  final VoidCallback? onOpenGroups;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.xl,
        top + AppSpacing.xxxl,
        AppSpacing.xl,
        _bottom(context),
      ),
      children: [
        Icon(Iconsax.messages_2, size: 48, color: scheme.primary),
        const SizedBox(height: AppSpacing.lg),
        Text(
          'No conversations yet',
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: AppSpacing.lg),
        const PointLine(icon: Iconsax.people, text: 'Every group you join has its own chat'),
        const SizedBox(height: AppSpacing.sm),
        const PointLine(icon: Iconsax.user, text: 'Message any member of your groups'),
        const SizedBox(height: AppSpacing.sm),
        const PointLine(icon: Iconsax.bluetooth, text: 'No internet: messages reach members nearby'),
        const SizedBox(height: AppSpacing.xl),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: onOpenGroups ??
                    () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CreateGroupScreen())),
                icon: const Icon(Iconsax.people, size: 18),
                label: const Text('New group'),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => context.push(Routes.join),
                icon: const Icon(Iconsax.scan_barcode, size: 18),
                label: const Text('Join a group'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
