import 'package:tourist_safety/app/prompt_coordinator.dart';
import 'package:tourist_safety/features/mesh/mesh_nearby_card.dart';
import 'package:tourist_safety/app/shell/shell_tabs.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/core/net/restore_hub.dart';
import 'package:tourist_safety/core/net/resync_bus.dart';
import 'package:tourist_safety/core/permissions/contextual_prompts.dart';
import 'package:tourist_safety/main_screen.dart' show MainShell;
import 'package:tourist_safety/features/groups/group_invite.dart';
import 'package:tourist_safety/features/groups/group_repository.dart';
import 'package:tourist_safety/features/groups/groups_loader.dart';
import 'package:tourist_safety/features/groups/ui/group_card.dart';
import 'package:tourist_safety/features/groups/ui/group_exit.dart';
import 'package:tourist_safety/features/groups/ui/group_page_parts.dart' show memberCountLabel;
import 'package:tourist_safety/features/people/group_photos.dart';
import 'package:tourist_safety/widgets/loading_skeleton.dart';
import 'dart:async';
import '../../widgets/app_qr_code.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/core/ui/motion.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/services/tour_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/models/group_model.dart';
import 'package:tourist_safety/screens/groups/create_group_screen.dart';
import 'package:tourist_safety/screens/groups/qr_scanner_screen.dart';
import 'package:tourist_safety/app/shell/saarthi_top_bar.dart';
import 'package:tourist_safety/utils/theme_manager.dart';
import 'package:tourist_safety/app/screen_tour.dart';
import 'package:go_router/go_router.dart';
import 'package:tourist_safety/app/routes.dart';

class GroupsScreen extends StatefulWidget {
  const GroupsScreen({super.key});

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen>
    with SingleTickerProviderStateMixin, OnNetworkRestored<GroupsScreen>, ResyncOnRestore<GroupsScreen>, ScreenTour<GroupsScreen> {
  @override
  void onTourEnded() => _tour.finished();

  List<TourStep> get _tourSteps => [
        TourStep(
          _tourActions,
          title: 'Create or join a group',
          body: 'Travelling with friends or family?\n\n'
              '• Tap "Create" to start a new group and '
              'invite others with a QR code.\n\n'
              '• Tap "Scan QR" to join a group someone '
              'else created.\n\n'
              'Once in a group you can see each other on '
              'the map and send emergency alerts together.',
        ),
      ];

  final TourRunner _tour = TourRunner();

  @override
  void onNetworkRestored() => _loadGroups();

  @override
  Future<void> onResync() => _loadGroups();
  late AnimationController _animationController;
  late Animation<double> _fadeAnimation;
  late Animation<Offset> _slideAnimation;

  final ApiService _apiService = ApiService();
  final DatabaseService _dbService = DatabaseService();
final GlobalKey _tourActions    = GlobalKey();
  List<GroupModel> _activeGroups = [];
  List<GroupModel> _pastGroups = [];
  bool _isLoading = true;
  bool _unreachable = false;
  String? _currentUserId;

  ScrollController _scrollController = ScrollController(); // 1. Add ScrollController
  bool _showHeaderActions = false; // 2. Track header state

  @override
void initState() {
  
  super.initState();
  ThemeManager().addListener(_onThemeChanged);
  _setupAnimations();
  _loadGroups();
  _loadCurrentUserId();
    // The repository says when groups change under us (left, purged, edited, removed by the server).
  _changesSub = GroupRepository.instance.changes.listen((_) => _showCached());
  // An offline delete/leave the server refused later, or an edit it rejected.
  _noticeSub = GroupRepository.instance.notices.listen((m) {
    if (mounted) _showSnackBar(m, isError: true);
  });
  
  // 3. Setup Scroll Listener
  _scrollController.addListener(() {
    // Threshold: when the Action Card (Create/Scan) scrolls out of view
    // Approx height of Action Card + margins is around 140px
    if (_scrollController.offset > 120 && !_showHeaderActions) {
      setState(() => _showHeaderActions = true);
    } else if (_scrollController.offset <= 120 && _showHeaderActions) {
      setState(() => _showHeaderActions = false);
    }
  });
  _scheduleGroupsTour();
  TourService.replays.addListener(_scheduleGroupsTour);
    MainShell.currentTab.addListener(_onTabForTour); // ask again whenever this tab opens
}

  Future<void> _loadCurrentUserId() async {
    final user = await _dbService.getUserProfile();
    if (mounted && user != null) {
      setState(() {
        _currentUserId = user.id;
      });
    }
  }

  void _setupAnimations() {
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeIn),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.2),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeOutCubic),
    );
    _animationController.forward();
  }
  void _onTabForTour() {
    if (MainShell.currentTab.value == ShellTabs.groups) _scheduleGroupsTour();
  }

  void _scheduleGroupsTour() {
    PromptCoordinator.instance.enqueue(PromptTask(
      id: 'tour:groups',
      maxWait: const Duration(hours: 1), // waits for the user to open this tab
      priority: 42,
      ready: () => mounted && MainShell.currentTab.value == ShellTabs.groups,
      run: () => _tour.run(() async {
        if (!mounted || !await TourService().shouldShow(TourService.groupsTour)) {
          _tour.finished();
          return;
        }
        if (!startTour(_tourSteps, seenKey: TourService.groupsTour, promptId: 'tour:groups')) _tour.finished();
      }),
    ));
  }

 @override
void dispose() {
    TourService.replays.removeListener(_scheduleGroupsTour);
    MainShell.currentTab.removeListener(_onTabForTour);
  _groupsSub?.cancel();
    _changesSub?.cancel();
  _noticeSub?.cancel();
  ThemeManager().removeListener(_onThemeChanged);
  _animationController.dispose();
  _scrollController.dispose(); // 4. Dispose controller
  super.dispose();
}
void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  StreamSubscription<GroupsLoad>? _groupsSub;
    StreamSubscription<void>? _changesSub;
  StreamSubscription<String>? _noticeSub;

  /// The phone's saved groups at once, then the server's; completes when the server has answered.
  Future<void> _loadGroups() {
    final done = Completer<void>();
    _groupsSub?.cancel();
    setState(() {
      _isLoading = _activeGroups.isEmpty && _pastGroups.isEmpty;
    });
      _groupsSub = GroupRepository.instance.load().listen(
      (step) {
        if (!mounted) return;
        final split = splitByExpiry(step.groups, DateTime.now().millisecondsSinceEpoch);
        setState(() {
          _activeGroups = split.active;
          _pastGroups = split.past;
          _isLoading = false;
          _unreachable = step.unreachable;
        });
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
    );
    return done.future;
  }
    /// Re-reads the phone's copy (after a leave/delete/edit/purge); no network.
  Future<void> _showCached() async {
    final groups = await GroupRepository.instance.cached();
    if (!mounted) return;
    final split = splitByExpiry(groups, DateTime.now().millisecondsSinceEpoch);
    setState(() {
      _activeGroups = split.active;
      _pastGroups = split.past;
    });
  }

  Future<void> _createGroup() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const CreateGroupScreen()),
    );

    if (result == true) {
      _loadGroups(); // Refresh the groups list
      if (mounted) {
        unawaited(askNotificationsInContext(context,
            reason: 'Get an alert when someone in your group sends an SOS, even when the app is closed.'));
      }
    }
  }

  Future<void> _scanQRCode() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const QRScannerScreen()),
    );

    if (result == true) {
      _loadGroups(); // Refresh the groups list
      if (mounted) {
        unawaited(askNotificationsInContext(context,
            reason: 'Get an alert when someone in your group sends an SOS, even when the app is closed.'));
      }
    }
  }

  // PATCH 3.1: Helper to build info rows in dialog

    void _showGroupInviteQR(GroupModel group) {
    final invite = GroupInvite.create(group.groupId); // made once, never from a builder
    showDialog<void>(
      context: context,
      builder: (BuildContext context) {
        return Dialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Container(
            padding: const EdgeInsets.all(20),
            child: FutureBuilder<String>(
              future: invite,
              builder: (context, snapshot) {
                final token = snapshot.data;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Invite to ${group.name}',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 16),
                    if (snapshot.hasError)
                      Text(
                        'Could not make an invite. Check your connection and try again.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.error),
                      )
                    else if (token == null)
                      const CircularProgressIndicator()
                    else
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceVariant,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: AppQrCode(GroupInvite.link(token), semanticsLabel: 'Group invite code'),
                      ),
                    const SizedBox(height: 16),
                    Text(
                      'Scan this QR code, or share the link, to join the group',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textSecondary, fontSize: 14),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(child: TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: token == null ? null : () => GroupInvite.share(group.name, token),
                            icon: const Icon(Iconsax.share, size: 18),
                            label: const Text('Share link'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              foregroundColor: AppColors.onPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  Future<String> _generateInviteToken(String groupId) async {
    try {
      final response = await _apiService.createGroupInvite(groupId);
      return response['invite_token'];
    } catch (e) {
      throw Exception('Failed to generate invite: $e');
    }
  }

  void _showSnackBar(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.error : AppColors.success,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // inside _GroupsScreenState

@override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          // 1. Scrollable content ──────────────────────────────────────
          Positioned.fill(
            child: RefreshIndicator(
              onRefresh: () {
                unawaited(ConnectivityService.instance.recheck(force: true));
                return _loadGroups();
              },
              edgeOffset: 100,
              child: SingleChildScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                padding:
                    const EdgeInsets.fromLTRB(16.0, 110.0, 16.0, 16.0),
                child: FadeTransition(
                  opacity: _fadeAnimation,
                  child: SlideTransition(
                    position: _slideAnimation,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildSectionTitle('Actions'),
 
                        // ── SHOWCASE 1: Create / Scan QR ──────────────
                        KeyedSubtree(
                          key: _tourActions,
                          child: _buildActionCard(),
                        ),

                        const SizedBox(height: 16),
                        _buildMeshCard(),
                        const SizedBox(height: 24),
 
                        // Remaining group list (unchanged) ───────────────
                        if (_isLoading)
                          LoadingSkeleton(
                            child: Column(
                              children: [
                                for (final g in _placeholderGroups)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: _buildActiveGroupCard(g),
                                  ),
                              ],
                            ),
                          )
                        else ...[
                          if (_activeGroups.isNotEmpty) ...[
                            _buildSectionTitle(
                                'Active groups (${_activeGroups.length})'),
                            for (final (i, group) in _activeGroups.indexed)
                              Entrance(
                                key: ValueKey('active-${group.groupId}'),
                                order: 0 + i,
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: PressScale(child: _buildActiveGroupCard(group)),
                                ),
                              ),
                            const SizedBox(height: 24),
                          ],
                          if (_pastGroups.isNotEmpty) ...[
                            _buildSectionTitle(
                                'Past groups (${_pastGroups.length})'),
                            for (final (i, group) in _pastGroups.indexed)
                              Entrance(
                                key: ValueKey('past-${group.groupId}'),
                                order: _activeGroups.length + i,
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: PressScale(child: _buildPastGroupCard(group)),
                                ),
                              ),
                          ],
                          if (_activeGroups.isEmpty &&
                              _pastGroups.isEmpty)
                            _buildEmptyState(),
                        ],
 
                        const SizedBox(height: 90),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
 
          // 2. Floating header ──────────────────────────────────────────
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _buildFloatingHeader(),
          ),
        ],
      ),
    );
  }

  
Widget _buildFloatingHeader() {
    return SaarthiTopBar(
      title: 'My Groups',
      icon: Iconsax.people,
      actions: [_buildHeaderActions()],
    );
  }

  Widget _buildHeaderActions() {
    return AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              reverseDuration: const Duration(milliseconds: 250),
              // FIX 1: Use specific layout builder to anchor items to the Right
              layoutBuilder: (Widget? currentChild, List<Widget> previousChildren) {
                return Stack(
                  alignment: Alignment.centerRight,
                  children: <Widget>[
                    ...previousChildren,
                    if (currentChild != null) currentChild,
                  ],
                );
              },
              // FIX 2: Remove ScaleTransition, use only Fade
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: child, 
              ),
              child: _showHeaderActions
                  ? Row(
                      key: const ValueKey('actions'),
                      mainAxisSize: MainAxisSize.min, // Important for alignment
                      children: [
                        // Mini Create Button
                        IconButton(
                          onPressed: _createGroup,
                          icon:  Icon(Iconsax.add_square, color: AppColors.primary),
                          tooltip: 'Create group',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                        const SizedBox(width: 16),
                        // Mini Scan Button
                        IconButton(
                          onPressed: _scanQRCode,
                          icon:  Icon(Iconsax.scan, color: AppColors.primary),
                          tooltip: 'Scan QR',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    )
                  : // Default State: Notifications & Refresh
                    Row(
                      key: const ValueKey('default'),
                      mainAxisSize: MainAxisSize.min, // Important for alignment
                      children: [
                        IconButton(
                          tooltip: 'Refresh groups',
                          onPressed: _loadGroups,
                          icon: Icon(
                            Iconsax.refresh, 
                            color: _isLoading ? AppColors.textHint : AppColors.textSecondary
                          ),
                        ),
                      ],
                    ),
            );
  }

  // PATCH 2.2: Scan Toggle Switch

  // PATCH 2.3: Broadcasting Status Widget

  Widget _buildSectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: Text(
        title,
        style:  TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
        ),
      ),
    );
  }

  /// SOS heard nearby over Bluetooth, with live Bluetooth / permission state and a fix button on the card.
  Widget _buildMeshCard() => MeshNearbyCard();

  Widget _buildActionCard() {
    return Container(
      padding: const EdgeInsets.all(16.0),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border.withValues(alpha:0.5)),
      ),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Iconsax.add_square, size: 20),
              label: const Text('Create'),
              onPressed: _createGroup,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primary,
                side:  BorderSide(color: AppColors.primary),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: ElevatedButton.icon(
              icon: const Icon(Iconsax.scan, size: 20),
              label: const Text('Scan QR'),
              onPressed: _scanQRCode,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.onPrimary,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 2,
                shadowColor: AppColors.primary.withValues(alpha:0.4),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Shapes for the loading skeleton (never shown as text).
  static final _placeholderGroups = [
    for (final name in const ['Weekend in the old city', 'Fort walk'])
      // No id: the photo cache does not ask the server about groups that do not exist.
      GroupModel(groupId: '', name: name, ownerId: '', ownerName: 'Group owner', visibility: 'INVITE_ONLY',
          memberCount: 4, settings: const {}, createdAt: 0, myRole: 'MEMBER'),
  ];

  Widget _buildActiveGroupCard(GroupModel group) {
    final scheme = Theme.of(context).colorScheme;
    final owner = group.ownerId == _currentUserId;
    final admin = group.myRole.toUpperCase() == 'ADMIN';
    PopupMenuItem<String> item(String value, IconData icon, String label, {Color? color}) => PopupMenuItem(
          value: value,
          child: Row(
            children: [
              Icon(icon, size: 18, color: color ?? scheme.onSurface),
              const SizedBox(width: 12),
              Text(label, style: TextStyle(color: color ?? scheme.onSurface)),
            ],
          ),
        );
    return GroupCard(
      group: group,
      onTap: () async {
        final result = await context.push<bool>(Routes.group(group.groupId));
        if (result == true) _loadGroups();
      },
      menu: PopupMenuButton<String>(
        tooltip: 'Group options',
        icon: Icon(Iconsax.more, size: 20, color: scheme.onSurfaceVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        offset: const Offset(0, 40),
        onSelected: (value) {
          switch (value) {
            case 'invite':
              _showGroupInviteQR(group);
            case 'settings':
              context.push<bool>(Routes.groupSettings(group.groupId)).then((result) {
                if (result == true) {
                  setState(() {});
                  _loadGroups();
                }
              });
            case 'leave':
              _confirmLeaveGroup(group);
          }
        },
        itemBuilder: (context) => [
          if (admin) ...[
            item('invite', Iconsax.user_add, 'Invite members', color: scheme.primary),
            item('settings', Iconsax.setting_2, 'Group settings'),
            const PopupMenuDivider(),
          ],
          item('leave', owner ? Iconsax.trash : Iconsax.logout, owner ? 'Delete group' : 'Leave group', color: scheme.error),
        ],
      ),
    );
  }

  Widget _buildPastGroupCard(GroupModel group) {
    return Card(
      elevation: 0,
      color: AppColors.surfaceVariant,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: AppColors.textHint.withValues(alpha:0.2),
            child: Icon(
              Iconsax.archive_1,
              color: AppColors.textSecondary,
              size: 20,
            ),
          ),
          title: Text(
            group.name,
            style:  TextStyle(
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          subtitle: Text(
            '${memberCountLabel(group.memberCount)} · Ended ${_formatCreatedAt(group.expiresAt ?? group.createdAt)}',
            style:  TextStyle(color: AppColors.textHint),
          ),
          trailing: IconButton(
            tooltip: 'Remove from this phone',
            icon: Icon(Iconsax.trash, color: AppColors.textSecondary),
            onPressed: () => _confirmLeaveGroup(group),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    final blocked = _unreachable;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            Icon(blocked ? Iconsax.cloud_cross : Iconsax.people, size: 64, color: AppColors.textHint),
            const SizedBox(height: 16),
            Text(
              blocked ? 'Groups will appear when you are back online' : 'No groups yet',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              blocked
                  ? 'Nothing is saved on this phone yet. Pull down to try again.'
                  : 'Create a group or scan a QR code to join one',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textHint, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }

  String _formatCreatedAt(int timestamp) {
    final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
    final now = DateTime.now();
    final difference = now.difference(date);

    String ago(int n, String unit) => '$n $unit${n == 1 ? '' : 's'} ago';
    if (difference.inDays > 0) {
      return ago(difference.inDays, 'day');
    } else if (difference.inHours > 0) {
      return ago(difference.inHours, 'hour');
    } else if (difference.inMinutes > 0) {
      return ago(difference.inMinutes, 'minute');
    } else {
      return 'Just now';
    }
  }

  // PATCH 4.1: Helper widget for action items

    Future<void> _confirmLeaveGroup(GroupModel group) async {
    // Asks, hides the group at once, queues the server call (Undo while it is queued).
    // GroupRepository.changes refreshes this list; the snackbar is shown by the helper.
    await confirmAndExitGroup(context, group);
  }
}

// BLE Emergency History Screen
