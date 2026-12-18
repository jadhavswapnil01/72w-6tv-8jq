// lib/screens/main_page_screens/home_screen.dart - UPDATED WITH HEADER

import 'package:share_plus/share_plus.dart';
import '../../features/location/share_location.dart';
import '../../features/location/location_switch.dart';
import 'package:tourist_safety/core/ui/motion.dart';
import 'package:tourist_safety/app/prompt_coordinator.dart';
import 'package:tourist_safety/app/shell/shell_tabs.dart';
import 'package:tourist_safety/core/net/resync_bus.dart';
import 'package:tourist_safety/core/net/restore_hub.dart';
import 'package:tourist_safety/main_screen.dart' show MainShell;
import 'package:tourist_safety/app/shell/saarthi_top_bar.dart';
import 'package:tourist_safety/app/theme/app_layout.dart';
import 'package:tourist_safety/core/ui/shared_avatar.dart';
import 'package:tourist_safety/features/chat/chat_service.dart';
import 'package:tourist_safety/features/guide/city_guide_card.dart';
import 'package:tourist_safety/features/decisions/decisions.dart';
import 'package:tourist_safety/features/decisions/decisions_card.dart';
import 'package:tourist_safety/features/safety/checkin_ui.dart';
import 'package:tourist_safety/features/home/now_card.dart';
import 'package:tourist_safety/features/home/explore_card.dart';
import 'package:tourist_safety/features/home/trip_today_card.dart';
import 'package:go_router/go_router.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/features/chat/ui/messages_section.dart';
import 'package:tourist_safety/features/home/alerts_carousel.dart';
import 'package:tourist_safety/features/home/home_actions_section.dart';
import 'package:tourist_safety/features/home/smart_actions.dart';
import 'package:tourist_safety/features/chat/ui/chat_sections.dart';
import 'package:tourist_safety/core/device/bluetooth.dart';
import 'package:tourist_safety/features/home/home_alerts.dart';
import 'package:tourist_safety/models/group_model.dart';
import 'package:tourist_safety/features/guardian/risk_label.dart';
import 'package:tourist_safety/features/home/safety_card.dart';
import 'package:tourist_safety/features/home/medical_card.dart';
import 'package:tourist_safety/core/location/app_location.dart';
import 'package:tourist_safety/features/guardian/area_name.dart';
import 'package:tourist_safety/screens/profile/profile_header.dart';
import 'package:tourist_safety/features/guardian/zone_sync.dart';
import 'package:tourist_safety/features/emergency/emergency_numbers.dart';
import 'package:tourist_safety/features/medical/medical_documents.dart';
import 'package:tourist_safety/features/medical/medical_id_screen.dart';
import 'package:tourist_safety/features/medical/medical_records_store.dart';
import 'package:tourist_safety/features/medical/share_medical_records_sheet.dart';
import 'package:tourist_safety/services/sse_manager.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/features/groups/group_repository.dart';
import 'package:tourist_safety/features/tracking/live_share_consent_sheet.dart';
import 'package:tourist_safety/features/tracking/live_share_controller.dart';
import 'package:tourist_safety/features/home/share_request.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tourist_safety/features/guardian/guardian_providers.dart';
import 'package:tourist_safety/features/guardian/score_presentation.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/services/api_service.dart';
import 'package:tourist_safety/services/tour_service.dart';
import 'dart:async';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/services/database_service.dart';
import 'package:tourist_safety/services/profile_photo_service.dart';
import 'package:tourist_safety/app/screen_tour.dart';


class HomeScreen extends StatefulWidget {
  final VoidCallback onSosPressed;
  
  const HomeScreen({super.key, required this.onSosPressed});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with OnNetworkRestored<HomeScreen>, ResyncOnRestore<HomeScreen>, ScreenTour<HomeScreen> {
  @override
  void onTourEnded() => _tour.finished();

  List<TourStep> get _tourSteps => [
        TourStep(
          _tourScore,
          title: 'Your safety score',
          body: 'A live score for where you are: 75 and up is low risk, 50 to 74 medium, '
              'below 50 high. Tap the card to open every reason behind it, right here.',
        ),
        TourStep(
          _tourSOS,
          title: 'Quick actions',
          body: 'What needs you comes first here: a new message, an SOS nearby, a setting '
              'that stops protection. Otherwise: call 112, share your location, ask Saarthi.',
        ),
        TourStep(
          _tourAlerts,
          title: 'Live alerts',
          body: 'Warnings from local authorities and reported danger zones near you. '
              'Swipe through them, and tap one for the details.',
        ),
        TourStep(
          _tourChatbot,
          title: 'Ask Saarthi',
          body: 'Your travel safety assistant: nearest hospital, local safety tips, '
              'transport, emergencies. With no internet it answers on this phone.',
        ),
        TourStep(
          _tourMedical,
          title: 'Medical records',
          body: 'Prescriptions, allergies, blood type: what first responders might need. '
              'Encrypted, and shared only when you create a share link.',
        ),
      ];

  final TourRunner _tour = TourRunner();

  @override
  void onNetworkRestored() {
    unawaited(_loadUserInfo()); // a profile that missed sign-in arrives now
    _loadHomeAlerts();
    _loadGroups();
    if (_medicalRequested) unawaited(_medicalStore.refresh());
    // Quietly: the internet just came back, and the first answer may still be the offline estimate. A message
    // then said "No connection to Saarthi" at the very moment the connection returned (device run 2026-12-10).
    _refreshSafetyScore(silent: true);
  }

  @override
  Future<void> onResync() async => onNetworkRestored();
  /// Read when the score details first show; cleared on refresh so the battery is current.
  final GlobalKey _tourScore   = GlobalKey();
  final GlobalKey _tourAlerts  = GlobalKey();
  final GlobalKey _tourChatbot = GlobalKey();
  final GlobalKey _tourMedical = GlobalKey();
  final GlobalKey _tourSOS     = GlobalKey();
 
  final ApiService _apiService = ApiService();

  late ScrollController _mainScrollController;
  bool _showMiniScoreInHeader = false;
  final ProfilePhotoService _photoService = ProfilePhotoService();
  String? _profilePhotoPath;
  List<Map<String, dynamic>>? _trip;
  /// Shared with the Medical screen: saved copy first, server only when the card is near.
  final MedicalRecordsStore _medicalStore = MedicalRecordsStore.instance;
  /// Marks where the medical card is, so we can tell when it is close to the screen.
  final GlobalKey _medicalAnchor = GlobalKey();
  bool _medicalRequested = false;
  /// How far below the screen's bottom edge the card may be before we start the request.
  static const double _medicalPrefetchDistance = 600;
  String _userName = 'Tourist';
  final DatabaseService _dbService = DatabaseService();




  @override
  void initState() {
    super.initState();
    _mainScrollController = ScrollController()..addListener(_handleScroll);
    _watchAlerts();
    unawaited(_medicalStore.loadCache());
    unawaited(_initialLoad());
    _scheduleHomeTour();
    ShareLocationRequest.asks.addListener(_onShareAsked);
    TourService.replays.addListener(_scheduleHomeTour);
    MainShell.currentTab.addListener(_onTabForTour); // ask again whenever this tab opens
    DatabaseService.profileChanges.addListener(_onProfileChanged);
  }

  /// 1. what is already on the phone (no network)  2. content is "ready": heavy start-up work and
  /// prompts may begin  3. network work one after another, not in a startup burst.
  Future<void> _initialLoad() async {
    await Future.wait([_loadUserInfo(), _loadHomeAlerts()]);
    StartupGates.markContentReady();
    if (!mounted) return;
    await _loadGroups();
    if (mounted) _maybeLoadMedical();
  }


  void _handleScroll() {
    // The safety card is first: once it is under the header, the header shows the score.
    const threshold = 110.0;
    if (_mainScrollController.offset > threshold && !_showMiniScoreInHeader) {
      setState(() => _showMiniScoreInHeader = true);
    } else if (_mainScrollController.offset <= threshold && _showMiniScoreInHeader) {
      setState(() => _showMiniScoreInHeader = false);
    }
    _maybeLoadMedical();
  }

  /// Starts the medical request once, when the card is within [_medicalPrefetchDistance] of the
  /// screen. The scroll view builds all its children, so the card always has a render box.
  void _maybeLoadMedical() {
    if (!mounted || _medicalRequested) return;
    final box = _medicalAnchor.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    if (top > MediaQuery.sizeOf(context).height + _medicalPrefetchDistance) return;
    _medicalRequested = true;
    unawaited(_medicalStore.ensureFresh());
  }

  // ── Live alerts: what the phone has saved from the server, refreshed when new ones arrive ──
  List<HomeAlert>? _homeAlerts;
  /// Alerts close enough to need the user now (feeds the red "Danger alert" quick action).
  List<HomeAlert>? _urgentAlerts;
  Timer? _alertsDebounce;
  final _alertSubs = <StreamSubscription<Object?>>[];

  Future<void> _loadHomeAlerts() async {
    try {
      await _dbService.clearExpiredGeofences();
      final db = await _dbService.database;
      final rows = await db.query('geofences');
      final all = pickHomeAlerts(rows, now: DateTime.now().toUtc(), max: 500);
      final here = await AppLocation.current(LocationNeed.ambient, maxAge: const Duration(hours: 6));
      if (!mounted) return;
      setState(() {
        if (here == null) {
          // Without a position nothing is "near": show the list, raise no urgent action.
          _homeAlerts = all.take(5).toList();
          _urgentAlerts = const [];
        } else {
          _homeAlerts = alertsNear(all, lat: here.lat, lon: here.lon).take(5).toList();
          _urgentAlerts = urgentAlerts(all, lat: here.lat, lon: here.lon, accuracyM: here.accuracyM ?? 0);
        }
      });
    } catch (e) {
      debugPrint('[home] alerts not loaded: $e');
      if (mounted) {
        setState(() {
          _homeAlerts = const [];
          _urgentAlerts = const [];
        });
      }
    }
  }

  /// Keeps the phone's copy of the groups fresh (chat and the Groups tab read it offline).
    Future<void> _loadGroups() => GroupRepository.instance.sync();

  void _watchAlerts() {
    final sse = SSEManager();
    _alertSubs
      ..add(sse.authorityAlertStream.listen((_) => _loadHomeAlerts()))
      ..add(sse.geofenceStream.listen((_) => _loadHomeAlerts()))
      // A new score means the guardian saw the user move: what is "near" changes, and zones around the
      // new place are fetched (throttled: only after ~8 km or 6 h).
      ..add(SaarthiCore.events.where((e) => e.type == CoreEventType.score).listen((_) {
        _alertsDebounce?.cancel();
        _alertsDebounce = Timer(const Duration(seconds: 2), () async {
          await ZoneSync.maybeSyncNearUser();
          if (mounted) unawaited(_loadHomeAlerts());
        });
      }));
  }

void _onProfileChanged() {
  if (mounted) unawaited(_loadUserInfo());
}

bool _profileFetching = false;

/// Right after sign-in the profile may still be on its way: ask the server, and the save reloads Home
/// (through [DatabaseService.profileChanges]). Again on each try until it is here.
void _fetchProfile({String? photoFor}) {
  if (_profileFetching) return;
  _profileFetching = true;
  Future<void>(() async {
    try {
      if (photoFor != null) {
        await _photoService.fetchAndCacheProfilePhoto(photoFor);
      } else {
        await _apiService.syncUserDataFromServer();
      }
    } catch (e) {
      debugPrint('[home] profile fetch: $e');
    } finally {
      _profileFetching = false;
    }
  });
}

Future<void> _loadUserInfo() async {
  try {
    final user = await _dbService.getUserProfile();
    if (!mounted) return;
    if (user == null || (user.fullName ?? '').trim().isEmpty) {
      _fetchProfile();
      if (user == null) return;
    }
    setState(() {
      _userName = user.fullName ?? 'Tourist';
    });
    MeLook.update(name: user.fullName);
    final id = user.id;
    if (id == null) return;
    final photoPath = await _photoService.getCachedPhotoPath(id);
    if (photoPath == null) _fetchProfile(photoFor: id);
    final trip = await _dbService.getDestinations(id);
    if (!mounted) return;
    setState(() {
      _profilePhotoPath = photoPath;
      _trip = trip;
    });
    MeLook.update(photoPath: photoPath);
  } catch (e) {
    debugPrint('[home] user info not loaded: $e');
    if (mounted) setState(() => _trip ??= const []);
  }
}

Future<void> _refreshAll() async {
  HapticFeedback.selectionClick();
  NowCard.reload.value++;
  ExploreCard.reload.value++;
  unawaited(Decisions.instance.refresh());
  final chat = ChatService.instance.current.value;
  await Future.wait<void>([
    _loadUserInfo(),
    _loadHomeAlerts(),
    if (_medicalRequested) _medicalStore.refresh(),
    _loadGroups(),
    SaarthiCore.refreshScore().then<void>((_) {}, onError: (Object e) => debugPrint('[home] score refresh: $e')),
    if (chat != null) chat.refresh().catchError((Object e) => debugPrint('[home] chat refresh: $e')),
  ]);
}




  @override
  void dispose() {
    ShareLocationRequest.asks.removeListener(_onShareAsked);
    TourService.replays.removeListener(_scheduleHomeTour);
    MainShell.currentTab.removeListener(_onTabForTour);
    DatabaseService.profileChanges.removeListener(_onProfileChanged);
    _alertsDebounce?.cancel();
    for (final sub in _alertSubs) {
      sub.cancel();
    }
    _mainScrollController.dispose();
    super.dispose();
  }

  Future<void> _navigateToProfile() async {
    await context.push(Routes.profile);
    // Always: the page can change the name or the photo, and it does not return a result.
    if (mounted) unawaited(_loadUserInfo());
  }
  /// The tour is a prompt like the others: it starts only when nothing else is on screen, Home is
  /// the visible tab and the first content is loaded.
  void _onTabForTour() {
    if (MainShell.currentTab.value == ShellTabs.home) _scheduleHomeTour();
  }

  void _scheduleHomeTour() {
    PromptCoordinator.instance.enqueue(PromptTask(
      id: 'tour:home',
      maxWait: const Duration(hours: 1), // waits for the user to open this tab
      priority: 40,
      ready: () => mounted && MainShell.currentTab.value == ShellTabs.home,
      run: () => _tour.run(() async {
        if (!mounted || !await TourService().shouldShow(TourService.homeTour)) {
          _tour.finished();
          return;
        }
        // Live alerts show only while there are some: the tour takes what is on screen.
        if (!startTour(_tourSteps, seenKey: TourService.homeTour, promptId: 'tour:home')) _tour.finished();
      }),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final topOffset = MediaQuery.paddingOf(context).top + AppBars.gap + AppBars.topHeight + AppSpacing.sm;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          // ── Scrollable main content ───────────────────────────────────
          RefreshIndicator(
            edgeOffset: topOffset,
            onRefresh: _refreshAll,
            child: SingleChildScrollView(
              controller: _mainScrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.only(top: topOffset),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: AppSpacing.sm),
                    KeyedSubtree(
                      key: _tourScore,
                      // Scrolls away like the rest (fading it left a blank gap); the header
                      // shows the score once the ring is under it.
                      child: Entrance(child: _buildSafetyCard()),
                    ),
                    // A running "Walk me home" check-in (time left, I'm safe), or at night an invitation to start one.
                    const CheckInCard(),
                    // What Saarthi wants to change (Yes / No) and what it changed lately (Undo).
                    const DecisionsCard(),
                    // The few things that matter in the next hours: a zone, the weather turning, Plan B.
                    const NowCard(),
                    Entrance(order: 1, child: _sectionTitle('Quick actions', Iconsax.flash_1)),
                    KeyedSubtree(
                      key: _tourSOS,
                      child: Entrance(
                        order: 2,
                        child: HomeActionsSection(alerts: _urgentAlerts, onAction: _onHomeAction),
                      ),
                    ),
                    // Only while there are alerts: an empty "no alerts" card is noise.
                    AnimatedSize(
                      duration: AppLayout.motion(context, AppMotion.medium),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: (_homeAlerts?.isNotEmpty ?? false)
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _sectionTitle('Live alerts', Iconsax.notification_bing),
                                KeyedSubtree(
                                  key: _tourAlerts,
                                  child: AlertsCarousel(
                                    alerts: _homeAlerts,
                                    onOpen: (id) => context.push(Routes.alert(id)),
                                  ),
                                ),
                              ],
                            )
                          : const SizedBox(width: double.infinity),
                    ),
                    // Ideas for this hour and places nearby: Home is for exploring as much as for staying safe.
                    const Entrance(order: 3, child: ExploreCard()),
                    Entrance(order: 3, child: _sectionTitle('Your trip', Iconsax.routing_2)),
                    Entrance(
                      order: 4,
                      child: PressScale(
                        child: TripTodayCard(destinations: _trip, onOpen: () => context.push(Routes.trip)),
                      ),
                    ),
                    // The offline guide for where the traveller is, or where the trip goes next.
                    CityGuideCard(trip: _trip),
                    const SizedBox(height: AppSpacing.xl),
                    KeyedSubtree(
                      key: _tourChatbot,
                      child: Entrance(order: 5, child: PressScale(child: _buildAssistantCard())),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    // The latest group and direct chats (nothing before the first one).
                    Entrance(
                      order: 6,
                      child: RecentChats(
                        onSeeAll: () {
                          ChatSections.current.value = ChatSection.messages;
                          context.go(Routes.chat);
                        },
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    KeyedSubtree(
                      key: _medicalAnchor,
                      child: KeyedSubtree(
                        key: _tourMedical,
                        child: Entrance(
                          order: 7,
                          child: ValueListenableBuilder<MedicalRecordsState>(
                            valueListenable: _medicalStore,
                            builder: (context, state, _) => MedicalCard(
                              state: state,
                              onOpen: _navigateToMedicalRecords,
                              onAdd: _uploadMedicalDocument,
                              onShare: _showShareDialog,
                              onRetry: () => _medicalStore.refresh(),
                              onOpenId: _openMedicalId,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 140),
                  ],
                ),
              ),
            ),
          ),

          // The floating bar brings its own top scrim and the offline chip.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _buildHeader(),
          ),
        ],
      ),
    );
  }

/// A section heading: more room above than below, so it reads with what follows.
/// One heading style for every Home section: a small tinted icon tile, then the title.
Widget _sectionTitle(String text, IconData icon) {
  final scheme = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xl, bottom: AppSpacing.md),
    child: Row(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
          child: Icon(icon, size: 16, color: scheme.primary),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(text, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
      ],
    ),
  );
}

Widget _buildSafetyCard() => Consumer(
      builder: (context, ref, _) {
        final scoreAsync = ref.watch(safetyScoreProvider);
        final score = scoreAsync.value;
        final status = ref.watch(guardianStatusProvider).value;
        final area = score == null ? null : ref.watch(areaNameProvider(areaKey(score.lat, score.lon))).value;
        return SafetyCard(
          score: score,
          status: status,
          now: DateTime.now(),
          loading: scoreAsync.isLoading && !scoreAsync.hasValue,
          refreshing: _refreshingScore,
          areaName: area,
          onUseGps: _useGpsOnce,
          onRefresh: _refreshSafetyScore,
          onProtection: (on) => _setProtection(on, scanner: status?.scannerEnabled ?? true),
          loadDetails: () => score == null
              ? Future.value(const <String, dynamic>{})
              : _apiService.calculateSafetyScore(latitude: score.lat, longitude: score.lon),
          onFix: (fix) => switch (fix) {
            ScoreFix.location => _onHomeAction(const HomeAction(HomeActionKind.turnOnLocation, '')),
            ScoreFix.permissions => context.push(Routes.settingsPermissions),
            ScoreFix.restart => _setProtection(true, scanner: status?.scannerEnabled ?? true),
          },
        );
      },
    );

/// The user asked for an exact position (the safety card's "Use GPS once"): one GPS fix, handed to the
/// guardian so the score is re-judged and its cell/Wi-Fi maps learn from it.
Future<void> _useGpsOnce() async {
  final p = await AppLocation.exactOnce();
  if (!mounted) return;
  if (p == null) {
    _snack('Could not get an exact position. Check that location is on and precise location is allowed.', color: AppColors.warning);
  } else {
    _snack('Using your exact position (${formatAccuracy(p.accuracyM)})', color: AppColors.success);
  }
}

/// The assistant, honestly: what it does and a way in (no sample answers dressed as real ones).
Widget _buildAssistantCard() {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  return Material(
    color: scheme.surfaceContainer,
    shape: RoundedRectangleBorder(
      borderRadius: AppRadii.lgAll,
      side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => context.go(Routes.assistant),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.14), shape: BoxShape.circle),
              child: Icon(Iconsax.message_question, color: scheme.primary, size: 22),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Ask Saarthi', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    'Places, plans, food, getting around and safety. Works offline too.',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Icon(Iconsax.arrow_right_3, size: 18, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    ),
  );
}

Widget _buildHeader() {
  return SaarthiTopBar(
    title: _userName, // the bar's name for screen readers
    fitTitle: false,
    compactStatus: true, // the user's name needs the room; the score card says "Offline" in words
    titleWidget: AnimatedSwitcher(
      duration: AppLayout.motion(context, const Duration(milliseconds: 200)),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerLeft,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(begin: const Offset(0, 0.5), end: Offset.zero).animate(animation),
          child: child,
        ),
      ),
      child: _showMiniScoreInHeader ? _buildMiniScoreHeader() : _buildUserGreetingHeader(),
    ),
    actions: [_buildProfileButton()],
  );
}

/// The way to "me": the photo inside a ring, with a chevron, on a pill. Reads as an account button
/// (where Android apps keep the account), not as a decoration.
Widget _buildProfileButton() {
  final scheme = Theme.of(context).colorScheme;
  return Tooltip(
    message: 'Your profile',
    child: Semantics(
      button: true,
      label: 'Your profile',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(left: AppSpacing.xs),
        child: Material(
          color: scheme.primary.withValues(alpha: 0.10),
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              _navigateToProfile();
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(3, 3, 6, 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SharedAvatar(
                    tag: AvatarTags.me,
                    size: 32,
                    builder: (s) => ProfileAvatar(name: _userName == 'Tourist' ? null : _userName, photoPath: _profilePhotoPath, size: s),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.chevron_right_rounded, size: 18, color: scheme.primary),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

  /// Expanded header: the greeting for the time of day and the user's name.
  Widget _buildUserGreetingHeader() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hour = DateTime.now().hour;
    final night = hour >= 18 || hour < 5;
    return Row(
      key: const ValueKey('greeting'),
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.12), shape: BoxShape.circle),
          child: Icon(Iconsax.security_safe, color: scheme.primary, size: 20),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  // Shrinks with an ellipsis when the bar is narrow (large text, the Offline chip).
                  Flexible(
                    child: Text(
                      _getGreeting(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Icon(night ? Iconsax.moon : Iconsax.sun_1, size: 12, color: night ? scheme.tertiary : AppColors.warning),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                _userName,
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Collapsed header: the live score as a small ring with its risk label.
  Widget _buildMiniScoreHeader() {
    return Consumer(
      key: const ValueKey('score'),
      builder: (context, ref, _) {
        final score = ref.watch(safetyScoreProvider).value;
        final color = score == null ? AppColors.textSecondary : riskColor(score.score);
        final textColor = score == null ? AppColors.textSecondary : riskTextColor(score.score);
        return Row(
          children: [
            SizedBox(
              width: 40,
              height: 40,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(
                    value: (score?.score ?? 0) / 100,
                    strokeWidth: 4,
                    backgroundColor: color.withValues(alpha: 0.1),
                    valueColor: AlwaysStoppedAnimation<Color>(color),
                  ),
                  Text(
                    score == null ? '--' : '${score.score}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Safety score',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        score == null ? 'Checking' : riskLabel(score.score),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: color,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (score != null) ...[
                      const SizedBox(width: 4),
                      Icon(score.score >= 75 ? Iconsax.tick_circle : Iconsax.warning_2, size: 14, color: color),
                    ],
                  ],
                ),
              ],
            ),
            ),
          ],
        );
      },
    );
  }

  String _getGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 5) return 'Good evening';
    if (hour < 12) return 'Good morning';
    if (hour < 18) return 'Good afternoon';
    return 'Good evening';
  }

  void _navigateToMedicalRecords() {
    context.push(Routes.medical).then((_) {
      if (mounted && _medicalRequested) unawaited(_medicalStore.refresh());
    });
  }

  void _openMedicalId() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const MedicalIdScreen()),
    );
  }

/// Picks a document and uploads it; the progress dialog says how it went, then a snackbar
/// offers the analysis.
Future<void> _uploadMedicalDocument() async {
  final uploaded = await uploadMedicalDocumentFlow(context);
  if (!mounted || !uploaded) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: const Text('Document uploaded and analyzed'),
      behavior: SnackBarBehavior.floating,
      action: SnackBarAction(label: 'View', onPressed: _navigateToMedicalRecords),
    ),
  );
}

void _snack(String message, {Color? color}) {
  if (!mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), backgroundColor: color, behavior: SnackBarBehavior.floating),
  );
}

  void _showShareDialog() {
    showShareMedicalRecordsSheet(context, _medicalStore.value.records ?? const []);
  }





bool _refreshingScore = false;

/// Pull-to-refresh says how it went; [silent] (automatic refreshes) only updates the score.
Future<void> _refreshSafetyScore({bool silent = false}) async {
  if (_refreshingScore) return;
  if (silent) {
    try {
      await SaarthiCore.refreshScore();
    } catch (e) {
      debugPrint('[home] quiet score refresh failed: $e');
    }
    return;
  }
  setState(() => _refreshingScore = true);
  try {
    await _refreshSafetyScoreNow();
  } finally {
    if (mounted) setState(() => _refreshingScore = false);
  }
}

Future<void> _refreshSafetyScoreNow() async {
  final messenger = ScaffoldMessenger.of(context);
  String message;
  Color color;
  try {
    final score = await SaarthiCore.refreshScore();
    if (score == null) {
      final status = await SaarthiCore.getStatus();
      message = status.blockedReason ?? 'Could not find your location. Try again in a moment.';
      color = AppColors.warning;
    } else if (score.source == ScoreSource.offline) {
      message = 'No connection to Saarthi. Showing an offline estimate.';
      color = AppColors.warning;
    } else {
      message = 'Safety score refreshed';
      color = AppColors.success;
    }
  } catch (e) {
    debugPrint('[home] refresh failed: $e');
    message = 'Could not refresh the safety score. Try again.';
    color = AppColors.error;
  }
  if (!mounted) return;
  messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor: color,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
    ),
  );
}

/// Turns the always-on guardian on or off (the notification's Stop does the same).
Future<void> _setProtection(bool on, {required bool scanner}) async {
  try {
    if (on) {
      await SaarthiCore.startGuardian(scanner: scanner);
    } else {
      await SaarthiCore.stopGuardian();
    }
  } catch (e) {
    debugPrint('[home] protection toggle failed: $e');
  }
}

  // ── Quick actions ──

  /// Does what a quick action says. Screens it opens are not awaited: the tile only shows it is
  /// working while something runs here (finding the location, opening the dialer).
  Future<void> _onHomeAction(HomeAction a) async {
    switch (a.kind) {
      case HomeActionKind.sosActive:
        widget.onSosPressed();
      case HomeActionKind.sosNearby:
        unawaited(context.push(a.target == null ? Routes.mesh : Routes.meshSos(a.target!)));
      case HomeActionKind.dangerAlert:
        if (a.target == null) {
          context.go(Routes.map);
        } else {
          unawaited(context.push(Routes.alert(a.target!)));
        }
      case HomeActionKind.replyChat || HomeActionKind.groupChat:
        unawaited(context.push(Routes.conversation(a.target!)));
      case HomeActionKind.openMessages:
        ChatSections.current.value = ChatSection.messages;
        context.go(Routes.chat);
      case HomeActionKind.askSaarthi:
        context.go(Routes.assistant);
      case HomeActionKind.turnOnLocation:
        final on = await LocationSwitch.instance.turnOn();
        if (mounted && on) _snack('Location is on', color: AppColors.success);
      case HomeActionKind.turnOnBluetooth:
        await turnOnBluetooth();
      case HomeActionKind.resumeProtection:
        var scanner = true;
        try {
          scanner = (await SaarthiCore.getStatus()).scannerEnabled;
        } catch (_) {}
        await _setProtection(true, scanner: scanner);
        if (mounted) _snack('Protection is on', color: AppColors.success);
      case HomeActionKind.call112:
        await _callEmergency();
      case HomeActionKind.shareLocation:
        await _shareLocation();
    }
  }

  Future<void> _callEmergency() async {
    final numbers = await EmergencyNumbers.resolve();
    if (await dialEmergency(numbers.general)) return;
    _snack('Could not open the phone app. Dial ${numbers.general}.', color: AppColors.error);
  }

  void _onShareAsked() {
    // After the navigation to Home settles, so the sheet opens over Home.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_shareLocation());
    });
    // A post-frame callback alone waits for a frame that an idle screen never draws.
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Live with a group (it follows you, and survives the app closing), or a one-time link to anyone.
  Future<void> _shareLocation() async {
    final groups = await GroupRepository.instance.cached();
    if (!mounted) return;
    final live = LiveShareController.instance;
    final pick = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.sm, 0, AppSpacing.sm, AppSpacing.md),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.sm),
                  child: Text('Share your location', style: theme.textTheme.titleLarge),
                ),
                if (groups.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, 0),
                    child: Text(
                      'Live with a group: they follow you on a map until you stop',
                      style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
                for (final g in groups)
                  ListTile(
                    leading: Icon(live.isSharingWith(g.groupId) ? Iconsax.location_tick : Iconsax.people),
                    title: Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: live.isSharingWith(g.groupId) ? const Text('Sharing now · open the map') : null,
                    onTap: () => Navigator.pop(ctx, g),
                  ),
                if (groups.isNotEmpty) const Divider(height: AppSpacing.lg),
                ListTile(
                  leading: const Icon(Icons.ios_share_rounded),
                  title: const Text('Send my location once'),
                  subtitle: const Text('A map link through WhatsApp, SMS or any app'),
                  onTap: () => Navigator.pop(ctx, 'once'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || pick == null) return;
    if (pick is GroupModel) {
      if (live.isSharingWith(pick.groupId)) {
        context.push(Routes.groupMap(pick.groupId));
        return;
      }
      final choice = await showLiveShareSheet(context, pick.name);
      if (choice == null || !mounted) return;
      try {
        await live.start(groupId: pick.groupId, withAuthorities: choice.withPolice, duration: choice.duration);
        if (mounted) context.push(Routes.groupMap(pick.groupId));
      } on LiveShareException catch (e) {
        _snack(e.message, color: AppColors.error);
      }
      return;
    }
    await _sendLocationOnce();
  }

  /// Sends a map link through Android's share sheet. An approximate position is fine for most sharing,
  /// so it is not forced to GPS: when the position is coarse the user is offered an exact one.
  Future<void> _sendLocationOnce() async {
    var at = await AppLocation.current(LocationNeed.approximate);
    if (!mounted) return;
    if (at == null && !LocationSwitch.instance.current) {
      // Location is off: the system's one-tap dialog, then one more try.
      if (await LocationSwitch.instance.turnOn()) at = await AppLocation.current(LocationNeed.approximate);
      if (!mounted) return;
    }
    if (at == null) {
      _snack('Could not find your location. Turn on location and try again.', color: AppColors.warning);
      return;
    }
    if ((at.accuracyM ?? 0) > 150) {
      final useGps = await _askExact(at);
      if (!mounted) return;
      if (useGps == true) {
        final exact = await AppLocation.exactOnce();
        if (exact != null) at = exact;
      }
    }
    final rough = (at.accuracyM ?? 0) > 150;
    String? place;
    try {
      place = await ProviderScope.containerOf(context).read(areaNameProvider(areaKey(at.lat, at.lon)).future).timeout(const Duration(seconds: 3));
    } catch (_) {} // no name: the text is just as good with the link
    final text = shareText(lat: at.lat, lon: at.lon, accuracyM: at.accuracyM ?? 0, approximate: rough, place: place);
    try {
      await SharePlus.instance.share(ShareParams(text: text, subject: 'My location'));
    } catch (e) {
      debugPrint('[home] share: $e');
      _snack('Could not open sharing.', color: AppColors.error);
    }
  }

  /// true: use GPS; false: share the approximate position; null: dismissed.
  Future<bool?> _askExact(AppPosition at) => showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Share an approximate location?'),
          content: Text(
            'Your phone places you within ${formatAccuracy(at.accuracyM)} using cell towers and Wi-Fi, '
            'which saves battery. Use GPS once for an exact link?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Share approximate')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Use GPS')),
          ],
        ),
      );
}
