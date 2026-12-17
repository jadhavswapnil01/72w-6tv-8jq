// lib/screens/people/person_profile_screen.dart
//
// Another person's profile (`/people/:personId?name=..&c=<conversationId>`), opened from the
// header of a direct chat, a group member's card or a shared group.
//
// Everything here comes from what this phone already knows (saved group members, the open
// conversation), so it works offline and shows instantly. The server has no per-person profile
// endpoint yet; when it does, load it in [_load] and show it in the identity block.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/core/ui/motion.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/core/ui/collapsing_header.dart';
import 'package:tourist_safety/core/ui/presentation.dart';
import 'package:tourist_safety/core/ui/shared_avatar.dart';
import 'package:tourist_safety/features/chat/chat_service.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/ui/widgets/group_avatar.dart';
import 'package:tourist_safety/features/groups/ui/group_page_parts.dart';
import 'package:tourist_safety/features/people/person_avatar.dart';
import 'package:tourist_safety/features/people/person_logic.dart';
import 'package:tourist_safety/features/people/person_safety.dart';
import 'package:tourist_safety/models/group_model.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/widgets/loading_skeleton.dart';
import 'package:url_launcher/url_launcher.dart';

class PersonProfileScreen extends StatefulWidget {
  const PersonProfileScreen({super.key, required this.personId, this.name, this.conversationId});

  final String personId;

  /// The name the opener already knew (chat title, member name).
  final String? name;

  /// The direct conversation with this person, when the user came from it.
  final String? conversationId;

  @override
  State<PersonProfileScreen> createState() => _PersonProfileScreenState();
}

class _Common {
  const _Common(this.group, this.member);

  final GroupModel group;
  final GroupMemberModel member;
}

const _reportReasons = [
  ('spam', 'Spam or a scam'),
  ('harassment', 'Harassment or abuse'),
  ('fake', 'Pretending to be someone else'),
  ('unsafe', 'Unsafe or threatening behaviour'),
  ('other', 'Something else'),
];

class _PersonProfileScreenState extends State<PersonProfileScreen> {
  final _scroll = ScrollController();
  late final HeaderTitleFade _fade = HeaderTitleFade(scroll: _scroll);
  final _db = DatabaseService();
  final _safety = PersonSafety.instance;

  bool _loading = true;
  String? _name;
  bool _online = false;
  List<_Common> _common = const [];
  List<SharedLink> _links = const [];
  int _voiceNotes = 0;
  bool _allLinks = false;

  @override
  void initState() {
    super.initState();
    _name = widget.name;
    _safety.addListener(_onSafety);
    unawaited(_load());
    WidgetsBinding.instance.addPostFrameCallback((_) => _fade.refresh());
  }

  @override
  void dispose() {
    _safety.removeListener(_onSafety);
    _fade.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSafety() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final common = <_Common>[];
    String? name = _name;
    var online = false;
    try {
      for (final g in await _db.getAllGroups()) {
        final members = await _db.getGroupMembers(g.groupId);
        final m = members.where((m) => m.touristId == widget.personId).firstOrNull;
        if (m == null) continue;
        common.add(_Common(g, m));
        name ??= m.name;
        online = online || m.isOnline;
      }
    } catch (e) {
      debugPrint('[person] saved groups not read: $e');
    }

    var links = const <SharedLink>[];
    var voice = 0;
    final cid = widget.conversationId;
    final view = ChatService.instance.current.value;
    if (cid != null && view != null) {
      try {
        final messages = await view.watchMessages(cid).first.timeout(const Duration(seconds: 3));
        links = extractLinks([
          for (final m in messages)
            if (m.kind == ChatKind.text) (body: m.body ?? '', at: m.createdAt),
        ]);
        voice = messages.where((m) => m.kind == ChatKind.voice).length;
      } catch (e) {
        debugPrint('[person] conversation not read: $e');
      }
    }
    await _safety.ensureLoaded();
    if (!mounted) return;
    setState(() {
      _common = common;
      _name = name;
      _online = online;
      _links = links;
      _voiceNotes = voice;
      _loading = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _fade.refresh());
  }

  String get _shownName => _name ?? 'Traveller';

  void _say(String message, {bool error = false}) {
    if (!mounted) return;
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message, style: error ? TextStyle(color: scheme.onErrorContainer) : null),
          backgroundColor: error ? scheme.errorContainer : null,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _message() async {
    // Came from this chat: go back to it rather than stacking another copy.
    if (widget.conversationId != null && context.canPop()) {
      context.pop();
      return;
    }
    final session = ChatService.instance.current.value;
    if (session == null) {
      _say('Chat is not ready yet. Try again in a moment.', error: true);
      return;
    }
    final c = await session.directWith(widget.personId, name: _shownName);
    if (mounted) context.push('${Routes.conversation(c.id)}?write=1');
  }

  Future<void> _toggleBlock() async {
    final blocked = _safety.isBlocked(widget.personId);
    if (!blocked) {
      final ok = await confirmAction(
        context,
        title: 'Block $_shownName?',
        message: 'They will not be able to message you directly. They are not told. You can unblock them here at any time.',
        confirmLabel: 'Block',
        destructive: true,
        icon: Icons.block_rounded,
      );
      if (!ok || !mounted) return;
    }
    final sent = await _safety.setBlocked(widget.personId, !blocked);
    _say(
      blocked
          ? '$_shownName is unblocked'
          : (sent ? '$_shownName is blocked' : '$_shownName is blocked on this phone. It will sync when you are online.'),
    );
  }

  Future<void> _report() async {
    final reason = await showQuickCard<String>(
      context,
      padded: false,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text('Report $_shownName', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: AppSpacing.xs),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              'Pick what fits best.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final (id, label) in _reportReasons)
            ListTile(title: Text(label), trailing: const Icon(Iconsax.arrow_right_3, size: 18), onTap: () => Navigator.pop(context, id)),
        ],
      ),
    );
    if (reason == null || !mounted) return;
    try {
      await ApiService().reportPerson(widget.personId, reason: reason, conversationId: widget.conversationId);
      _say('Report sent. Thank you.');
    } catch (e) {
      debugPrint('[person] report not sent: $e');
      _say('Could not send the report. Check your connection and try again.', error: true);
    }
  }

  Future<void> _openLink(SharedLink link) async {
    final uri = Uri.tryParse(link.url);
    try {
      if (uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (e) {
      debugPrint('[person] link: $e');
    }
    _say('Could not open the link.', error: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final tint = headerTint(context);
    _fade.barBottom = HeaderMetrics.barBottom(topPad);

    final nameKnown = _name != null;
    final muted = _safety.isMuted(widget.personId);
    final blocked = _safety.isBlocked(widget.personId);
    final caption = _online ? 'Online' : null;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: Stack(
        children: [
          OverscrollBackdrop(controller: _scroll, color: tint, headerExtent: HeaderMetrics.maxExtent(topPad)),
          EntranceScope(
            child: CustomScrollView(
            controller: _scroll,
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: CollapsingAvatarHeader(
                  topPadding: topPad,
                  tint: tint,
                  titleFade: _fade,
                  title: _shownName,
                  subtitle: caption,
                  leading: IconButton(
                    tooltip: 'Back',
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  avatar: (size) => SharedAvatar(
                    tag: AvatarTags.person(widget.personId),
                    size: size,
                    builder: (s) => PersonAvatar(id: widget.personId, name: _shownName, radius: s / 2),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: HeaderIdentity(
                  nameKey: _fade.anchor,
                  boxKey: _fade.identity,
                  name: _shownName,
                  caption: caption,
                  tint: tint,
                  loading: _loading && !nameKnown,
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, bottomPad + AppSpacing.xxl),
                sliver: SliverList(
                  delegate: SliverChildListDelegate(staggered([
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: GroupAction(icon: Iconsax.message, label: 'Message', onPressed: _message)),
                        Expanded(
                          child: GroupAction(
                            icon: muted ? Icons.volume_off_rounded : Icons.notifications_none_rounded,
                            label: muted ? 'Muted' : 'Mute',
                            on: muted,
                            onPressed: () => _safety.setMuted(widget.personId, !muted),
                          ),
                        ),
                      ],
                    ),
                    GroupSectionHeading(title: 'Groups in common', count: _loading ? null : _common.length),
                    _commonGroups(context),
                    if (widget.conversationId != null) ...[
                      const GroupSectionHeading(title: 'Voice notes and links'),
                      _media(context),
                    ],
                    const GroupSectionHeading(title: 'Privacy and safety'),
                    GroupPanel(
                      children: [
                        ListTile(
                          leading: Icon(blocked ? Icons.lock_open_rounded : Icons.block_rounded, color: scheme.onSurface),
                          title: Text(blocked ? 'Unblock' : 'Block', style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(blocked ? 'Blocked. Tap to allow their messages again.' : 'Stop direct messages from this person'),
                          onTap: _toggleBlock,
                        ),
                        ListTile(
                          leading: Icon(Icons.flag_outlined, color: scheme.error),
                          title: Text('Report', style: TextStyle(fontWeight: FontWeight.w600, color: scheme.error)),
                          subtitle: const Text('Tell Saarthi about spam, abuse or unsafe behaviour'),
                          onTap: _report,
                        ),
                      ],
                    ),
                  ])),
                ),
              ),
            ],
          ),
          ),
        ],
      ),
    );
  }

  Widget _commonGroups(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return LoadingSkeleton(
        child: GroupPanel(
          children: [
            for (var i = 0; i < 2; i++)
              ListTile(
                leading: const Bone.circle(size: 44),
                title: const Text('A group name here'),
                subtitle: const Text('4 members'),
              ),
          ],
        ),
      );
    }
    if (_common.isEmpty) {
      return GroupPanel(
        children: [
          Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Text(
              'No groups in common on this phone.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ],
      );
    }
    return GroupPanel(
      children: [
        for (final c in _common)
          ListTile(
            leading: GroupAvatar(id: c.group.groupId, name: c.group.name, radius: 22),
            title: Text(c.group.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(c.member.role.toUpperCase() == 'ADMIN' ? 'Admin here' : memberCountLabel(c.group.memberCount)),
            trailing: const Icon(Iconsax.arrow_right_3, size: 18),
            onTap: () => context.push(Routes.group(c.group.groupId)),
          ),
      ],
    );
  }

  Widget _media(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return LoadingSkeleton(
        child: GroupPanel(children: [ListTile(leading: const Bone.circle(size: 40), title: const Text('Voice notes'), subtitle: const Text('0 in this chat'))]),
      );
    }
    final shown = _allLinks ? _links : _links.take(3).toList();
    return GroupPanel(
      children: [
        ListTile(
          leading: Icon(Icons.mic_none_rounded, color: theme.colorScheme.primary),
          title: const Text('Voice notes', style: TextStyle(fontWeight: FontWeight.w600)),
          trailing: Text('$_voiceNotes', style: theme.textTheme.titleSmall),
        ),
        if (_links.isEmpty)
          ListTile(
            leading: Icon(Icons.link_rounded, color: theme.colorScheme.onSurfaceVariant),
            title: const Text('No links shared yet'),
          )
        else ...[
          for (final link in shown)
            ListTile(
              leading: Icon(Icons.link_rounded, color: theme.colorScheme.primary),
              title: Text(link.url, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(DateFormat('d MMM y').format(DateTime.fromMillisecondsSinceEpoch(link.at))),
              onTap: () => _openLink(link),
            ),
          if (_links.length > 3)
            TextButton(
              onPressed: () => setState(() => _allLinks = !_allLinks),
              child: Text(_allLinks ? 'Show fewer' : 'Show all ${_links.length}'),
            ),
        ],
      ],
    );
  }
}
