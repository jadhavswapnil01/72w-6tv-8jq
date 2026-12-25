// lib/main_screen.dart - the main shell: four swipeable tabs under a floating bar.
import 'package:flutter/services.dart';
import 'package:tourist_safety/app/shell/edge_scrims.dart';
import 'package:tourist_safety/app/shell/keyboard_aware_bar.dart';
import 'package:tourist_safety/app/shell/shell_body.dart';
import 'package:tourist_safety/app/shell/saarthi_bottom_bar.dart';
import 'package:tourist_safety/app/shell/shell_tabs.dart';
import 'package:tourist_safety/app/theme/app_layout.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:go_router/go_router.dart';
import 'package:tourist_safety/app/prompt_coordinator.dart';
import 'package:tourist_safety/app/tour/chapters.dart';
import 'package:tourist_safety/app/tour/tour.dart';
import 'package:tourist_safety/app/tour/tour_later.dart';
import 'features/update/update_service.dart';
import 'features/update/update_sheet.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'dart:async';
import 'package:tourist_safety/screens/main_page_screens/home_screen.dart';
// import 'package:tourist_safety/screens/main_page_screens/map_view_screen.dart';
import 'package:tourist_safety/screens/main_page_screens/enhanced_map_view_screen.dart';
import 'package:tourist_safety/features/trips/trip_screen.dart';
import 'package:tourist_safety/features/chat/ui/chat_tab.dart';
import 'package:tourist_safety/features/dev/dev_access.dart';
import 'package:tourist_safety/features/guardian/protection_health.dart';
import 'package:tourist_safety/features/guide/tour/guide_walk.dart';
import 'package:tourist_safety/features/guide/tour/tour_parts.dart' show WalkStrip;
import 'package:tourist_safety/features/map/map_warmup.dart';
import 'package:tourist_safety/features/me/me_store.dart';
import 'package:tourist_safety/features/reminders/alarm_ringing.dart';
import 'package:tourist_safety/features/reminders/place_reminders.dart';
import 'package:tourist_safety/features/trips/leave_reminders.dart';
import 'package:tourist_safety/features/me/tastes.dart';
import 'package:tourist_safety/features/mesh/mesh_radio_status.dart';
import 'package:tourist_safety/features/sos/sos_controller.dart';
import 'package:tourist_safety/services/tour_service.dart';
import 'package:tourist_safety/utils/theme_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'features/chat/ui/chat_sections.dart';
import 'package:tourist_safety/features/ai/offline_setup.dart';
import 'package:tourist_safety/features/ai/ui/offline_setup_sheet.dart';

class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key, this.tab = ShellTabs.home});

  /// Selected tab (index into [Routes.tabs]); driven by the router.
  final int tab;

  /// Screens hide the bottom bar while they need the whole height (e.g. map navigation).
  static final ValueNotifier<bool> isNavBarVisible = ValueNotifier<bool>(true);

  /// The tab on screen, for pages kept alive off screen (the assistant focuses its
  /// input when its tab comes up).
  static final ValueNotifier<int> currentTab = ValueNotifier<int>(
    ShellTabs.home,
  );

  /// What the phone's back button closes before it leaves a tab (a card over the map). True when it closed something.
  static bool Function()? back;

  @override
  ConsumerState<MainShell> createState() => MainShellState();
}

class MainShellState extends ConsumerState<MainShell>
    with TickerProviderStateMixin {
  late int _bottomNavIndex = widget.tab;
  late final PageController _pageController = PageController(
    initialPage: widget.tab,
  );

  @override
  void didUpdateWidget(covariant MainShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tab != _bottomNavIndex) {
      MainShell.isNavBarVisible.value = true;
      setState(() => _bottomNavIndex = MainShell.currentTab.value = widget.tab);
      if (_pageController.hasClients) _pageController.jumpToPage(widget.tab);
    }
  }

  /// Bar tap: neighbouring tabs slide, distant ones jump (no building the tabs in between).
  void _selectTab(int index) {
    if (index == _bottomNavIndex) return;
    HapticFeedback.selectionClick();
    MainShell.isNavBarVisible.value = true;
    final adjacent = (index - _bottomNavIndex).abs() == 1;
    setState(() => _bottomNavIndex = MainShell.currentTab.value = index);
    if (_pageController.hasClients) {
      if (adjacent) {
        _pageController.animateToPage(
          index,
          duration: AppMotion.medium,
          curve: AppMotion.standard,
        );
      } else {
        _pageController.jumpToPage(index);
      }
    }
    context.go(Routes.tabs[index]);
  }

  /// Swipe: the page is already moving; keep the bar and the route in step.
  void _onPageChanged(int index) {
    if (index == _bottomNavIndex) return;
    HapticFeedback.selectionClick();
    MainShell.isNavBarVisible.value = true;
    setState(() => _bottomNavIndex = MainShell.currentTab.value = index);
    context.go(Routes.tabs[index]);
  }

  /// An alarm rings while the app is open: its "Done" is here, not at the bottom of a full drawer.
  void _onAlarm() {
    final on = PlaceReminders.instance.state.value.ringing.firstOrNull;
    if (on == null || !mounted || _alarmShown) return;
    _alarmShown = true;
    unawaited(showAlarm(context, on).whenComplete(() => _alarmShown = false));
  }

  bool _alarmShown = false;

  final SosController _sos = SosController.instance;

  late AnimationController _sosIndicatorController;
  late Animation<double> _sosIndicatorAnimation;

  late final List<Widget> _pages;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    MainShell.currentTab.value = widget.tab;
    PlaceReminders.instance.state.addListener(_onAlarm);
    unawaited(PlaceReminders.instance.load());
    _life = AppLifecycleListener(onResume: () {
      unawaited(PlaceReminders.instance.load());
      _checkProtection();
      _checkForUpdate();
      unawaited(DevAccess.instance.refresh());
    });
    unawaited(DevAccess.instance.restore().then((_) {
      MeStore.instance.start();
      unawaited(LeaveReminders.instance.start());
      TasteStore.instance.start();
    }));
    Future.delayed(const Duration(seconds: 8), DevAccess.instance.refresh);
    Future.delayed(const Duration(seconds: 6), _checkProtection);
    Future.delayed(const Duration(seconds: 10), _checkForUpdate);

    // Initialize animations
    _sosIndicatorController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    );
    _sosIndicatorAnimation = Tween<double>(begin: 0.5, end: 1.0).animate(
      CurvedAnimation(parent: _sosIndicatorController, curve: Curves.easeInOut),
    );
    PromptCoordinator.instance.enqueue(PromptTask(
      id: 'offline-ai-offer',
      priority: 20,
      ready: () => mounted,
      run: _offerOfflineSetup,
    ));
    _offerTour();
    TourService.replays.addListener(_offerTour);

    // Initialize pages
    // Built on first visit, then kept alive (a PageView would otherwise dispose them).
    _pages = [
      HomeScreen(onSosPressed: _openSos),
      ChatTab(
        onSwipePastStart: () => _selectTab(ShellTabs.home),
        onSwipePastEnd: () => _selectTab(ShellTabs.trip),
      ),
      const TripScreen(),
      const EnhancedMapViewScreen(),
    ].map((page) => _KeepAlivePage(child: page)).toList();

    _sos.addListener(_onSosChanged);
    // An SOS still running from before the app was closed (mesh or server).
    unawaited(_sos.restore());
  }

  void _onSosChanged() {
    if (_sos.active) {
      if (!_sosIndicatorController.isAnimating) {
        _sosIndicatorController.repeat(reverse: true);
      }
    } else {
      _sosIndicatorController.stop();
    }
  }

  void _openSos() => context.push(Routes.sos);

  /// Battery optimisation, background location and location services can be switched off after setup:
  /// say so (at most every 3 days) instead of letting protection silently stop.
  void _checkProtection() {
    if (mounted) unawaited(ProtectionHealth.nudge(context));
  }

  /// The guided tour through all tabs, once for a new traveller and again from Settings. It waits until nothing else is
  /// on screen; when something urgent pushed it aside, it is offered again a little later.
  void _offerTour() {
    PromptCoordinator.instance.enqueue(PromptTask(
      id: 'tour:app',
      priority: 40,
      maxWait: const Duration(hours: 1),
      ready: () => mounted && !_sos.active && (ModalRoute.of(context)?.isCurrent ?? true),
      run: () async {
        if (!mounted) return;
        final due = await TourService().shouldShow();
        final hadTour = await TourService().wasSeen();
        if (!mounted) return;
        if (!due) return _startTips(hadTour: hadTour);
        final end = await Tour.play(
          context,
          appTour(),
          openTab: (tab) {
            // The map is next: while the title of this tab stands still, nobody sees the app wait for it.
            if (tab == ShellTabs.trip) unawaited(MapWarmup.now());
            _selectTab(tab);
          },
          onStop: (stop) => TourLater.instance.knows(stop.spot),
        );
        if (end == TourEnd.gaveWay) {
          PromptCoordinator.instance.forget((id) => id == 'tour:app');
          Future.delayed(const Duration(seconds: 30), () {
            if (mounted) _offerTour();
          });
          return;
        }
        await TourService().markSeen();
        if (!mounted) return;
        // It showed the messages last: the first look of their own at Chat is Saarthi, not an empty list.
        ChatSections.current.value = ChatSection.saarthi;
        if (end == TourEnd.done) _selectTab(ShellTabs.home);
        _startTips(rest: TourLater.apart);
      },
    ));
  }

  /// What the tour had to pass over, and small things that are easily missed, come later: one at a time, in quiet moments.
  void _startTips({Duration rest = const Duration(seconds: 25), bool hadTour = false}) => unawaited(
    TourLater.instance.start(
      rest: rest,
      hadTour: hadTour,
      calm: () => mounted && !_sos.active && View.of(context).viewInsets.bottom == 0,
    ),
  );

  @override
  void dispose() {
    TourService.replays.removeListener(_offerTour);
    TourLater.instance.stop();
    _life.dispose();
    PlaceReminders.instance.state.removeListener(_onAlarm);
    _sos.removeListener(_onSosChanged);
    _sosIndicatorController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  /// Offers the one-tap offline setup once, when nothing offline is set up yet.
  /// Asks the server for a newer build (at most every 6 hours) and, if there is one, queues the update sheet.
  Future<void> _checkForUpdate() async {
    // The first start on a new build: what it brought, once.
    final brought = await UpdateService.instance.justUpdated();
    if (brought.isNotEmpty && mounted) {
      PromptCoordinator.instance.enqueue(PromptTask(
        id: 'whats-new-${brought.first.build}',
        priority: 6,
        ready: () => mounted && (ModalRoute.of(context)?.isCurrent ?? true),
        run: () async {
          if (mounted) await showWhatsNew(context, brought);
        },
      ));
    }
    final offer = await dueUpdate();
    if (offer == null) {
      unawaited(tidyUpdates());
      return;
    }
    if (!mounted) return;
    PromptCoordinator.instance.enqueue(PromptTask(
      id: 'app-update-${offer.build}',
      priority: 5,
      ready: () => mounted && (ModalRoute.of(context)?.isCurrent ?? true),
      run: () async {
        if (mounted) await showUpdateFlow(context, offer);
      },
    ));
  }

  Future<void> _offerOfflineSetup() async {
    // Not among the first things a new traveller sees: gigabytes of models can wait for the next start after the tour.
    if (await TourService().shouldShow()) return;
    if (!mounted || !await OfflineSetup.instance.shouldOffer() || !mounted) return;
    // The first-run permission screen is pushed over the shell: wait until it is closed.
    for (var i = 0; i < 120 && mounted && !(ModalRoute.of(context)?.isCurrent ?? true); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (!mounted) return;
    await showOfflineSetupSheet(context, firstOffer: true);
  }

  @override
  Widget build(BuildContext context) {
    // Read above the Scaffold: the Scaffold strips the keyboard inset from its body.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return ValueListenableBuilder<bool>(
      valueListenable: Tour.showing,
      builder: (context, touring, child) => PopScope(
        // Back on a tab other than Home goes to Home first; during the tour it goes one stop back.
        canPop: _bottomNavIndex == ShellTabs.home && !touring,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || Tour.back() || (MainShell.back?.call() ?? false)) return;
          _selectTab(ShellTabs.home);
        },
        child: child!,
      ),
      child: AnimatedBuilder(
        animation: Listenable.merge([ThemeManager(), GuideWalk.instance.along]),
        builder: (context, _) => ValueListenableBuilder<SosState>(
          valueListenable: _sos,
          builder: (context, sos, _) {
            final sosActive = sos.phase != SosPhase.idle;
            final walking = !sosActive && GuideWalk.instance.along.value;
            final topInset = MediaQuery.paddingOf(context).top;
            return Scaffold(
              backgroundColor: Theme.of(context).scaffoldBackgroundColor,
              body: Stack(
                children: [
                  Positioned.fill(
                    child: ShellBody(
                      bannerSpace: sosActive
                          ? _SosBanner.height + AppSpacing.md
                          : walking
                          ? WalkStrip.height + AppSpacing.md
                          : null,
                      child: PageView(
                        controller: _pageController,
                        physics: ShellTabs.swipeEnabledOn(_bottomNavIndex)
                            ? const PageScrollPhysics()
                            : const NeverScrollableScrollPhysics(),
                        onPageChanged: _onPageChanged,
                        children: _pages,
                      ),
                    ),
                  ),
                  if (sosActive)
                    Positioned(
                      top: topInset + AppSpacing.sm,
                      left: AppBars.horizontalMargin,
                      right: AppBars.horizontalMargin,
                      child: _SosBanner(
                        state: sos,
                        pulse: _sosIndicatorAnimation,
                        onTap: _openSos,
                      ),
                    ),
                  if (walking)
                    Positioned(
                      top: topInset + AppSpacing.sm,
                      left: AppBars.horizontalMargin,
                      right: AppBars.horizontalMargin,
                      child: const WalkStrip(),
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: MainShell.isNavBarVisible,
                      builder: (context, visible, _) => KeyboardAwareBar(
                        keyboardOpen: keyboardOpen,
                        visible: visible,
                        child: Stack(
                          alignment: Alignment.bottomCenter,
                          children: [
                            BottomScrim(overMap: _bottomNavIndex == ShellTabs.map),
                            SaarthiBottomBar(
                              index: _bottomNavIndex,
                              onSelect: _selectTab,
                              onSos: _openSos,
                              sosActive: sosActive,
                              sosPulse: _sosIndicatorAnimation,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Shown on every tab while the user's own SOS is out; tap for the SOS screen (and "I'm safe").
class _SosBanner extends StatelessWidget {
  const _SosBanner({
    required this.state,
    required this.pulse,
    required this.onTap,
  });

  static const double height = 64;

  final SosState state;
  final Animation<double> pulse;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final relayProblem = state.mesh && sosRelayProblem(state.relay) != null;
    final reach = [
      if (state.online) 'Authorities alerted',
      if (state.relaying) 'Phones nearby relaying',
      if (relayProblem) 'Bluetooth relay not working',
    ];
    return AppLayout.clampBar(
      max: 1.2,
      Semantics(
        button: true,
        label: 'SOS is on. Open to see status or cancel.',
        excludeSemantics: true,
        child: Material(
          // White text on AppColors.error (#EF4444) is 3.8:1, below AA for 12-15 sp text.
          // #B91C1C is 6.5:1 and still reads as red in both themes.
          color: const Color(0xFFB91C1C),
          borderRadius: AppRadii.lgAll,
          elevation: 6,
          child: InkWell(
            onTap: onTap,
            borderRadius: AppRadii.lgAll,
            child: SizedBox(
              height: height,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Row(
                  children: [
                    FadeTransition(
                      opacity: pulse,
                      child: const Icon(Iconsax.record_circle, color: Colors.white, size: 20),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            state.phase == SosPhase.sending ? 'Sending SOS' : 'SOS is on',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15),
                          ),
                          Text(
                            reach.isEmpty ? (state.note ?? 'Trying to reach help') : reach.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.92), fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Iconsax.arrow_right_3, color: Colors.white, size: 18),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keeps a tab's state (scroll position, map, chat) while other tabs are shown.
class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});

  final Widget child;

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
