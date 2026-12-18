// lib/screens/groups/group_detail_screen.dart
//
// REPLACES the old file. Changes:
//   * collapsing header: the group photo shrinks and travels into the pinned bar; it is a
//     shared element with the Groups list card and the chat header (AvatarTags.group)
//   * description (shown, read more inline; admins add or edit it) and expiry
//   * leave group (everyone), delete group (admins), member card with message / profile /
//     make or remove admin / hand over / remove (admins)
//   * invite QR and member info are bottom cards instead of a dialog
//   * settings and live map open through the router (no MaterialPageRoute), so back stack,
//     deep links and transitions are the router's
//   * the group is re-read from the server so settings changes show without reopening
//
// Server contract used (see patches/api_service.patch.md): removeGroupMember, setGroupMemberRole
// are NEW; leaveGroup, deleteGroup, updateGroup already exist.
import 'dart:async';
import 'dart:io';
import '../../widgets/app_qr_code.dart';

import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/core/ui/motion.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:iconsax/iconsax.dart';
import 'package:saarthi_core/saarthi_core.dart' show SosKind;
import 'package:skeletonizer/skeletonizer.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/core/ui/collapsing_header.dart';
import 'package:tourist_safety/core/ui/presentation.dart';
import 'package:tourist_safety/features/tracking/live_share_consent_sheet.dart';
import 'package:tourist_safety/features/tracking/live_share_controller.dart';
import 'package:tourist_safety/core/ui/shared_avatar.dart';
import 'package:tourist_safety/features/chat/chat_service.dart';
import 'package:tourist_safety/features/chat/ui/widgets/group_avatar.dart';
import 'package:tourist_safety/features/groups/group_details.dart';
import 'package:tourist_safety/features/groups/ui/group_member_card.dart';
import 'package:tourist_safety/features/groups/ui/group_page_parts.dart';
import 'package:tourist_safety/features/groups/ui/group_trips.dart';
import 'package:tourist_safety/features/people/group_photos.dart';
import 'package:tourist_safety/features/sos/sos_controller.dart';
import 'package:tourist_safety/models/group_model.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/widgets/loading_skeleton.dart';
import 'package:tourist_safety/core/photos/photo_editor.dart';

/// A group's page: its photo and name, chat, invites, live location, the group SOS, members and
/// settings.
class GroupDetailScreen extends StatefulWidget {
  final GroupModel group;

  const GroupDetailScreen({super.key, required this.group});

  @override
  State<GroupDetailScreen> createState() => _GroupDetailScreenState();
}

enum _Menu { invite, settings, description, expiry, leave, delete }

class _GroupDetailScreenState extends State<GroupDetailScreen> {
  final ApiService _apiService = ApiService();
  final DatabaseService _dbService = DatabaseService();
  final _scroll = ScrollController();
  late final HeaderTitleFade _fade = HeaderTitleFade(scroll: _scroll);

  List<GroupMemberModel> _members = [];
  bool _isLoading = true;
  bool _liveBusy = false;

  /// First names of the other members sharing their live location with this group now.
  List<String> _othersSharing = const [];

  bool get _sharing => LiveShareController.instance.isSharingWith(_id);
  void _onLive() {
    if (mounted) setState(() {});
  }

  File? _photo;
  bool _photoBusy = false;

  /// The group as last read from the server (the widget's copy is from when the page opened).
  GroupModel? _fresh;
  late Map<String, dynamic> _settings = settingsOf(widget.group);

  GroupModel get _group => _fresh ?? widget.group;
  String get _id => _group.groupId;
  String? get _description {
    final d = _group.description;
    return d.isNotEmpty ? d : descriptionIn(_settings);
  }
  DateTime? get _expiry =>
      _group.expiresAt != null && _group.expiresAt! > 0
          ? DateTime.fromMillisecondsSinceEpoch(_group.expiresAt!)
          : expiryIn(_settings);

  @override
  void initState() {
    super.initState();
    _loadGroupMembers();
    unawaited(_loadSharing());
    LiveShareController.instance.addListener(_onLive);
    unawaited(_refreshGroup());
    GroupPhotos.instance.addListener(_readPhoto);
    _readPhoto();
    WidgetsBinding.instance.addPostFrameCallback((_) => _fade.refresh());
  }

  @override
  void dispose() {
    LiveShareController.instance.removeListener(_onLive);
    GroupPhotos.instance.removeListener(_readPhoto);
    _fade.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _readPhoto() {
    unawaited(
      GroupPhotos.instance.photo(_id).then((f) {
        if (mounted) setState(() => _photo = f);
      }),
    );
  }

  /// This group as the server has it now (settings, description and expiry may have changed).
  Future<void> _refreshGroup() async {
    try {
      for (final j in await _apiService.fetchMyGroups()) {
        final g = GroupModel.fromJson(j);
        if (g.groupId != widget.group.groupId) continue;
        if (!mounted) return;
        final raw = j['settings'];
        setState(() {
          _fresh = g;
          _settings = raw is Map ? Map<String, dynamic>.from(raw) : settingsOf(g);
        });
        WidgetsBinding.instance.addPostFrameCallback((_) => _fade.refresh());
        return;
      }
    } catch (e) {
      debugPrint('[group] group not refreshed: $e');
    }
  }

  /// The members saved on the phone at once, then the server's list.
  Future<void> _loadGroupMembers() async {
    try {
      final local = await _dbService.getGroupMembers(_id);
      if (local.isNotEmpty && mounted) {
        setState(() {
          _members = local;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('[group] saved members not read: $e');
    }
    try {
      final fresh = [for (final m in await _apiService.getGroupMembers(_id)) GroupMemberModel.fromJson(m)];
      await _dbService.saveGroupMembers(_id, fresh);
      if (!mounted) return;
      setState(() {
        _members = fresh;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('[group] members not loaded: $e');
      if (!mounted) return;
      setState(() => _isLoading = false);
      if (_members.isEmpty) _say('Could not load the members. Check your connection.', error: true);
    }
  }

  /// Admins first, then everyone else by name; the user leads their own group of role.
  List<GroupMemberModel> get _sortedMembers {
    int rank(GroupMemberModel m) => (m.role.toUpperCase() == 'ADMIN' ? 0 : 2) + (m.isMe ? 0 : 1);
    return [..._members]..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  }

  Future<void> _startLiveTracking() async {
    final choice = await showLiveShareSheet(context, _group.name); // who sees it, for how long
    if (choice == null || !mounted) return;
    setState(() => _liveBusy = true);
    try {
      await LiveShareController.instance
          .start(groupId: _id, withAuthorities: choice.withPolice, duration: choice.duration);
      if (mounted) _openLiveMap();
    } on LiveShareException catch (e) {
      _say(e.message, error: true);
    } finally {
      if (mounted) setState(() => _liveBusy = false);
    }
  }

  Future<void> _stopLiveTracking() async {
    setState(() => _liveBusy = true);
    final told = await LiveShareController.instance.stop();
    if (!mounted) return;
    setState(() => _liveBusy = false);
    _say(told
        ? 'Stopped sharing your location'
        : 'Stopped on this phone. The server could not be reached; it ends sharing shortly.');
  }

  Future<void> _openLiveMap() async {
    await context.push(Routes.groupMap(_id));
    if (mounted) unawaited(_loadSharing());
  }

  Future<void> _loadSharing() async {
    try {
      final me = (await _dbService.getUserProfile())?.id;
      final rows = await _apiService.getGroupLive(_id);
      final names = [
        for (final r in rows)
          if (r['tourist_id'] != me) ((r['name'] as String?) ?? 'A member').trim().split(' ').first,
      ];
      if (mounted) setState(() => _othersSharing = names);
    } catch (e) {
      debugPrint('[group] who is sharing not read: $e');
    }
  }

  /// The app's own SOS (real location, Bluetooth when offline, live updates, cancel), naming this
  /// group so it hears even when its SOS sharing is off.
  Future<void> _groupSos() async {
    final sos = SosController.instance;
    if (sos.active) {
      context.push(Routes.sos);
      return;
    }
    if (!await confirmGroupSos(context, _group.name) || !mounted) return;
    unawaited(sos.trigger(SosKind.general, groups: {_id}));
    context.push(Routes.sos);
  }

  // ── Photo ──

  Future<void> _onPhoto() async {
    final photo = _photo;
    if (!_group.isAdmin) {
      if (photo != null) await showGroupPhoto(context, photo, _group.name);
      return;
    }
    final action = await showGroupPhotoActions(context, hasPhoto: photo != null);
    if (!mounted) return;
    switch (action) {
      case GroupPhotoAction.view when photo != null:
        await showGroupPhoto(context, photo, _group.name);
      case GroupPhotoAction.change:
        await _changePhoto();
      case GroupPhotoAction.remove:
        await _removePhoto();
      default:
        break;
    }
  }

  Future<void> _changePhoto() async {
    final picked = await PhotoEditor.pick(context, ImageSource.gallery, maxWidth: 1600, imageQuality: 88);
    if (picked == null || !mounted) return;
    setState(() => _photoBusy = true);
    try {
      await _apiService.setGroupPhoto(_id, File(picked));
      _say('Group photo changed');
    } catch (e) {
      debugPrint('[group] photo not set: $e');
      final big = e.toString().contains('too large');
      _say(big ? 'That photo is too large. Choose a smaller one.' : 'Could not change the photo. Check your connection and try again.', error: true);
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _removePhoto() async {
    final sure = await confirmAction(
      context,
      title: 'Remove the group photo?',
      message: 'Everyone in the group sees the group mark instead. The chat notes who removed it.',
      confirmLabel: 'Remove photo',
    );
    if (!sure || !mounted) return;
    setState(() => _photoBusy = true);
    try {
      await _apiService.removeGroupPhoto(_id);
      _say('Group photo removed');
    } catch (e) {
      debugPrint('[group] photo not removed: $e');
      _say('Could not remove the photo. Check your connection and try again.', error: true);
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  // ── Settings, description, expiry ──

  Future<void> _openSettings() async {
    final changed = await context.push<bool>(Routes.groupSettings(_id));
    if (changed == true && mounted) {
      unawaited(_refreshGroup());
      unawaited(_loadGroupMembers());
    }
  }

  /// The settings as the server expects them: everything it keeps, with [changes] on top.
  /// Sent whole because the server may replace the settings rather than merge into them.
  Map<String, dynamic> _merged(Map<String, dynamic> changes) => {
    'proximity_alert_meters': _group.proximityAlertMeters,
    'auto_share_sos': _group.autoShareSOS,
    'location_sharing_enabled': _group.locationSharingEnabled,
    ..._settings,
    ...changes,
  };

  Future<bool> _saveSettings(Map<String, dynamic> changes, {required String failure}) async {
    final next = _merged(changes);
    try {
      await _apiService.updateGroup(groupId: _id, settings: next);
      if (mounted) setState(() => _settings = next);
      return true;
    } catch (e) {
      debugPrint('[group] settings not saved: $e');
      _say(failure, error: true);
      return false;
    }
  }

  Future<void> _editDescription() async {
    final text = await showTextCard(
      context,
      title: 'About this group',
      hint: 'What is it for? Where do you meet?',
      initial: _description ?? '',
    );
    if (text == null || !mounted) return;
    final saved = await _saveSettings({'description': text}, failure: 'Could not save the description. Check your connection and try again.');
    if (saved) _say(text.isEmpty ? 'Description removed' : 'Description saved');
  }

  Future<void> _editExpiry() async {
    const options = [('Never', 0), ('In 24 hours', 1), ('In 3 days', 3), ('In a week', 7), ('In 30 days', 30)];
    final days = await showQuickCard<int>(
      context,
      padded: false,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text('End this group', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text(
              'Good for a trip: the group closes by itself after the date.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
          for (final (label, d) in options) ListTile(title: Text(label), onTap: () => Navigator.pop(context, d)),
        ],
      ),
    );
    if (days == null || !mounted) return;
    final at = days == 0 ? null : DateTime.now().add(Duration(days: days)).millisecondsSinceEpoch;
    try {
      await _apiService.updateGroup(groupId: _id, expiresAt: at, clearExpiry: at == null);
      if (mounted) setState(() => _fresh = _group.copyWith(expiresAt: at));
      _say(at == null ? 'The group will not end by itself' : 'The group ends ${DateFormat('d MMM y').format(DateTime.fromMillisecondsSinceEpoch(at))}');
    } catch (e) {
      debugPrint('[group] expiry not saved: $e');
      _say('Could not change when the group ends. Try again.', error: true);
    }
  }

  // ── Invite ──

  void _showInvite() {
    final invite = _apiService.createGroupInvite(_id).then((r) => r['invite_token'] as String);
    showQuickCard<void>(
      context,
      builder: (context) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        return FutureBuilder<String>(
          future: invite,
          builder: (context, snap) {
            final Widget code = switch (snap) {
              AsyncSnapshot(hasData: true, :final data?) => AppQrCode(data, size: 220, semanticsLabel: 'Invite code'),
              AsyncSnapshot(hasError: true) => SizedBox(
                height: 220,
                child: Center(
                  child: Text(
                    'Could not make an invite. Check your connection and try again.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.error),
                  ),
                ),
              ),
              _ => LoadingSkeleton(child: Bone.square(size: 220, borderRadius: AppRadii.mdAll)),
            };
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Invite to ${_group.name}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: AppSpacing.lg),
                ClipRRect(
                  borderRadius: AppRadii.mdAll,
                  child: ColoredBox(
                    color: Colors.white,
                    child: Padding(padding: const EdgeInsets.all(AppSpacing.md), child: code),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  'In Saarthi, they open Groups and tap Scan QR.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // ── Members ──

  /// A direct conversation with [member] (started on the phone when there is no internet).
  Future<void> _messageMember(GroupMemberModel member) async {
    final session = ChatService.instance.current.value;
    if (session == null || member.touristId.isEmpty) {
      _say('Chat is not ready yet. Try again in a moment.', error: true);
      return;
    }
    final c = await session.directWith(member.touristId, name: member.name);
    if (mounted) context.push('${Routes.conversation(c.id)}?write=1');
  }

  Future<void> _onMember(GroupMemberModel m) async {
    final action = await showMemberCard(context, member: m, viewerIsAdmin: _group.isAdmin);
    if (action == null || !mounted) return;
    switch (action) {
      case MemberAction.message:
        await _messageMember(m);
      case MemberAction.profile:
        context.push(m.isMe ? Routes.profile : Routes.person(m.touristId, name: m.name));
      case MemberAction.makeAdmin:
        await _setRole(m, 'ADMIN', done: '${m.name} is now an admin');
      case MemberAction.removeAdmin:
        await _setRole(m, 'MEMBER', done: '${m.name} is no longer an admin');
      case MemberAction.handOver:
        await _handOver(m);
      case MemberAction.remove:
        await _removeMember(m);
    }
  }

  String _reason(Object e, String fallback) => e is ApiException && e.message.isNotEmpty ? e.message : fallback;

  Future<void> _setRole(GroupMemberModel m, String role, {required String done}) async {
    try {
      await _apiService.setGroupMemberRole(_id, m.touristId, role);
      _say(done);
      unawaited(_loadGroupMembers());
    } catch (e) {
      debugPrint('[group] role not changed: $e');
      _say(_reason(e, 'Could not change the role. Check your connection and try again.'), error: true);
    }
  }

  /// Makes [m] an admin and steps down to member. The server decides whether the last admin may.
  Future<void> _handOver(GroupMemberModel m) async {
    final ok = await confirmAction(
      context,
      title: 'Hand ${_group.name} over to ${m.name}?',
      message: 'They become an admin and you become a member. Only they can give admin back to you.',
      confirmLabel: 'Hand over',
      icon: Icons.swap_horiz_rounded,
    );
    final me = _members.where((x) => x.isMe).firstOrNull;
    if (!ok || !mounted || me == null) return;
    try {
      if (_group.isOwnedBy(me.touristId)) {
        await _apiService.transferGroupOwnership(_id, m.touristId);
      } else {
        await _apiService.setGroupMemberRole(_id, m.touristId, 'ADMIN');
        await _apiService.setGroupMemberRole(_id, me.touristId, 'MEMBER');
      }
      _say('${m.name} now runs ${_group.name}');
      unawaited(_refreshGroup());
      unawaited(_loadGroupMembers());
    } catch (e) {
      debugPrint('[group] hand over failed: $e');
      _say(_reason(e, 'Could not hand the group over. Check your connection and try again.'), error: true);
      unawaited(_loadGroupMembers());
    }
  }

  Future<void> _removeMember(GroupMemberModel m) async {
    final ok = await confirmAction(
      context,
      title: 'Remove ${m.name}?',
      message: 'They leave ${_group.name} and stop receiving its chat, SOS and live locations.',
      confirmLabel: 'Remove',
      destructive: true,
      icon: Icons.person_remove_outlined,
    );
    if (!ok || !mounted) return;
    try {
      await _apiService.removeGroupMember(_id, m.touristId);
      _say('${m.name} was removed');
      unawaited(_loadGroupMembers());
    } catch (e) {
      debugPrint('[group] member not removed: $e');
      _say(_reason(e, 'Could not remove ${m.name}. Check your connection and try again.'), error: true);
    }
  }

  // ── Leave / delete ──

  Future<void> _leave() async {
    final ok = await confirmAction(
      context,
      title: 'Leave ${_group.name}?',
      message: 'You stop receiving its chat, SOS and live locations. You can rejoin only with a new invite.',
      confirmLabel: 'Leave',
      destructive: true,
      icon: Icons.logout_rounded,
    );
    if (!ok || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final name = _group.name;
    try {
      await _apiService.leaveGroup(_id);
      await _dbService.addTombstone(_id, 'leave');
      await _dbService.deleteGroupData(_id);
      if (!mounted) return;
      context.go(Routes.groups);
      messenger.showSnackBar(SnackBar(content: Text('You left $name'), behavior: SnackBarBehavior.floating));
    } catch (e) {
      debugPrint('[group] not left: $e');
      _say(_reason(e, 'Could not leave the group. Check your connection and try again.'), error: true);
    }
  }

  Future<void> _delete() async {
    final ok = await confirmAction(
      context,
      title: 'Delete ${_group.name}?',
      message: 'The group, its chat and its member list are deleted for everyone. This cannot be undone.',
      confirmLabel: 'Delete group',
      destructive: true,
      icon: Iconsax.trash,
    );
    if (!ok || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final name = _group.name;
    try {
      await _apiService.deleteGroup(_id);
      await _dbService.addTombstone(_id, 'delete');
      await _dbService.deleteGroupData(_id);
      if (!mounted) return;
      context.go(Routes.groups);
      messenger.showSnackBar(SnackBar(content: Text('$name was deleted'), behavior: SnackBarBehavior.floating));
    } catch (e) {
      debugPrint('[group] not deleted: $e');
      _say(_reason(e, 'Could not delete the group. Check your connection and try again.'), error: true);
    }
  }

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
          duration: Duration(seconds: error ? 4 : 2),
        ),
      );
  }

  // ── Build ──

  Widget _avatar(double size) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        SharedAvatar(
          tag: AvatarTags.group(_id),
          size: size,
          builder: (s) => GroupAvatar(id: _id, name: _group.name, radius: s / 2),
        ),
        if (_photoBusy)
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.scrim.withValues(alpha: 0.45)),
              child: Center(child: SizedBox.square(dimension: size * 0.27, child: const CircularProgressIndicator(strokeWidth: 3))),
            ),
          ),
        if (_group.isAdmin && !_photoBusy && size > 80)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
                border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 3),
              ),
              child: Icon(Iconsax.camera, size: 14, color: scheme.onPrimary),
            ),
          ),
      ],
    );
  }

  void _onMenu(_Menu item) {
    switch (item) {
      case _Menu.invite:
        _showInvite();
      case _Menu.settings:
        unawaited(_openSettings());
      case _Menu.description:
        unawaited(_editDescription());
      case _Menu.expiry:
        unawaited(_editExpiry());
      case _Menu.leave:
        unawaited(_leave());
      case _Menu.delete:
        unawaited(_delete());
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final padding = MediaQuery.paddingOf(context);
    final tint = headerTint(context);
    final admin = _group.isAdmin;
    final count = _members.isNotEmpty ? _members.length : _group.memberCount;
    final caption = '${memberCountLabel(count)} · ${visibilityLabel(_group.visibility)}';
    final description = _description;
    final expiry = _expiry;
    _fade.barBottom = HeaderMetrics.barBottom(padding.top);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: Stack(
        children: [
          OverscrollBackdrop(controller: _scroll, color: tint, headerExtent: HeaderMetrics.maxExtent(padding.top)),
          EntranceScope(
            child: CustomScrollView(
            controller: _scroll,
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: CollapsingAvatarHeader(
                  topPadding: padding.top,
                  tint: tint,
                  titleFade: _fade,
                  title: _group.name,
                  subtitle: caption,
                  leading: IconButton(
                    tooltip: 'Back',
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  actions: [
                    PopupMenuButton<_Menu>(
                      tooltip: 'More',
                      icon: const Icon(Icons.more_vert_rounded),
                      onSelected: _onMenu,
                      itemBuilder: (context) => [
                        if (admin) const PopupMenuItem(value: _Menu.invite, child: Text('Invite people')),
                        if (admin) const PopupMenuItem(value: _Menu.settings, child: Text('Group settings')),
                        if (admin) PopupMenuItem(value: _Menu.description, child: Text(description == null ? 'Add a description' : 'Edit description')),
                        if (admin) const PopupMenuItem(value: _Menu.expiry, child: Text('End date')),
                        const PopupMenuItem(value: _Menu.leave, child: Text('Leave group')),
                        if (admin) PopupMenuItem(value: _Menu.delete, child: Text('Delete group', style: TextStyle(color: scheme.error))),
                      ],
                    ),
                  ],
                  onAvatar: (admin || _photo != null) ? _onPhoto : null,
                  avatarLabel: admin ? 'Group photo options' : 'View group photo',
                  avatar: _avatar,
                ),
              ),
              SliverToBoxAdapter(
                child: HeaderIdentity(
                  nameKey: _fade.anchor,
                  boxKey: _fade.identity,
                  name: _group.name,
                  caption: caption,
                  tint: tint,
                  children: [
                    if (description != null)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.md),
                        child: InlineExpand(text: description, textAlign: TextAlign.center),
                      )
                    else if (admin)
                      TextButton.icon(
                        onPressed: _editDescription,
                        icon: const Icon(Icons.edit_note_rounded, size: 18),
                        label: const Text('Add a description'),
                      ),
                  ],
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, padding.bottom + AppSpacing.xxl),
                sliver: SliverList(
                  delegate: SliverChildListDelegate(staggered([
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: GroupAction(
                            icon: Iconsax.messages_2,
                            label: 'Chat',
                            onPressed: () => context.push(Routes.conversation(_id)),
                          ),
                        ),
                        if (admin) Expanded(child: GroupAction(icon: Iconsax.user_add, label: 'Invite', onPressed: _showInvite)),
                        Expanded(
                          child: GroupAction(
                            icon: _sharing ? Iconsax.location_tick : Iconsax.location,
                            label: _sharing ? 'Sharing' : 'Share location',
                            on: _sharing,
                            onPressed: _liveBusy ? null : (_sharing ? _openLiveMap : _startLiveTracking),
                          ),
                        ),
                        if (admin) Expanded(child: GroupAction(icon: Iconsax.setting_2, label: 'Settings', onPressed: _openSettings)),
                      ],
                    ),
                    if (_othersSharing.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.lg),
                      _OthersLiveRow(names: _othersSharing, onMap: _openLiveMap),
                    ],
                    if (_sharing) ...[
                      const SizedBox(height: AppSpacing.lg),
                      _LiveRow(
                        busy: _liveBusy,
                        withPolice: LiveShareController.instance.value.withAuthorities,
                        onMap: _openLiveMap,
                        onStop: _stopLiveTracking,
                      ),
                    ],
                    const SizedBox(height: AppSpacing.lg),
                    GroupSosRow(onPressed: _groupSos),
                    GroupSectionHeading(
                      title: 'Members',
                      count: _members.isEmpty ? null : _members.length,
                      action: admin
                          ? TextButton.icon(
                              onPressed: _showInvite,
                              icon: const Icon(Iconsax.user_add, size: 18),
                              label: const Text('Invite'),
                            )
                          : null,
                    ),
                    if (_isLoading)
                      LoadingSkeleton(
                        child: GroupPanel(
                          children: [
                            for (final name in const ['Group member', 'Another member', 'Third member'])
                              GroupMemberRow(
                                member: GroupMemberModel(touristId: name, name: name, role: 'MEMBER', joinedAt: 0, isMe: false),
                                onMessage: () {},
                              ),
                          ],
                        ),
                      )
                    else if (_members.isEmpty)
                      GroupPanel(
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(AppSpacing.xl),
                            child: Text(
                              'The members could not be loaded.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      )
                    else
                      GroupPanel(
                        children: [
                          for (final m in _sortedMembers)
                            GroupMemberRow(member: m, onTap: () => _onMember(m), onMessage: m.isMe ? null : () => _messageMember(m)),
                        ],
                      ),
                    GroupTripsSection(groupId: _id),
                    GroupSectionHeading(
                      title: 'Group settings',
                      action: admin ? TextButton(onPressed: _openSettings, child: const Text('Edit')) : null,
                    ),
                    GroupPanel(
                      children: [
                        GroupInfoRow(
                          icon: Iconsax.danger,
                          label: 'Every SOS reaches the group',
                          value: _group.autoShareSOS ? 'On' : 'Off',
                          on: _group.autoShareSOS,
                        ),
                        GroupInfoRow(
                          icon: Iconsax.location,
                          label: 'Location sharing',
                          value: _group.locationSharingEnabled ? 'On' : 'Off',
                          on: _group.locationSharingEnabled,
                        ),
                        GroupInfoRow(icon: Iconsax.radar_2, label: 'Alert when apart by', value: '${_group.proximityAlertMeters} m'),
                        if (expiry != null)
                          GroupInfoRow(icon: Icons.timer_outlined, label: 'Ends', value: DateFormat('d MMM y').format(expiry)),
                        if (_group.createdAt > 0)
                          GroupInfoRow(
                            icon: Iconsax.calendar_1,
                            label: 'Created',
                            value: DateFormat('d MMM y').format(DateTime.fromMillisecondsSinceEpoch(_group.createdAt)),
                          ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    GroupPanel(
                      children: [
                        ListTile(
                          leading: Icon(Icons.logout_rounded, color: scheme.error),
                          title: Text('Leave group', style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600)),
                          onTap: _leave,
                        ),
                        if (admin)
                          ListTile(
                            leading: Icon(Iconsax.trash, color: scheme.error),
                            title: Text('Delete group', style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600)),
                            subtitle: const Text('For everyone. This cannot be undone.'),
                            onTap: _delete,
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
}

/// While the user shares their live location with the group: where to see it, and how to stop.
/// Who else is sharing with this group now, one tap from the map.
class _OthersLiveRow extends StatelessWidget {
  const _OthersLiveRow({required this.names, required this.onMap});

  final List<String> names;
  final VoidCallback onMap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final who = switch (names.length) {
      1 => names.first,
      2 => '${names[0]} and ${names[1]}',
      _ => '${names[0]} and ${names.length - 1} others',
    };
    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onMap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.md + 2, AppSpacing.md, AppSpacing.md, AppSpacing.md),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
                child: Icon(Iconsax.radar_2, color: scheme.primary, size: 20),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$who ${names.length == 1 ? 'is' : 'are'} sharing live',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Tap to follow on the group map',
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveRow extends StatelessWidget {
  const _LiveRow({required this.busy, required this.withPolice, required this.onMap, required this.onStop});

  final bool busy;
  final bool withPolice;
  final VoidCallback onMap;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: Color.alphaBlend(scheme.primary.withValues(alpha: 0.10), scheme.surfaceContainer),
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: scheme.primary.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.md + 2, AppSpacing.md, AppSpacing.xs, AppSpacing.md),
        child: Row(
          children: [
            Icon(Iconsax.location_tick, color: scheme.primary),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Sharing your live location', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    withPolice ? 'This group and the police can see where you are' : 'This group can see where you are',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            TextButton(onPressed: onMap, child: const Text('Map')),
            TextButton(
              onPressed: busy ? null : onStop,
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              child: const Text('Stop'),
            ),
          ],
        ),
      ),
    );
  }
}
