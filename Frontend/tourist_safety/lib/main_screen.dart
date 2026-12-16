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
import 'features/update/update_service.dart';
import 'features/update/update_sheet.dart';
import 'package:tourist_safety/app/routes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'dart:async';
import 'package:tourist_safety/screens/main_page_screens/home_screen.dart';
// import 'package:tourist_safety/screens/main_page_screens/map_view_screen.dart';
import 'package:tourist_safety/screens/main_page_screens/enhanced_map_view_screen.dart';
import 'package:tourist_safety/screens/main_page_screens/groups_screen.dart';
import 'package:tourist_safety/features/chat/ui/chat_tab.dart';
import 'package:tourist_safety/utils/app_colors.dart';
import 'package:tourist_safety/features/guardian/protection_health.dart';
import 'package:tourist_safety/features/mesh/mesh_radio_status.dart';
import 'package:tourist_safety/features/sos/sos_controller.dart';
import 'package:tourist_safety/utils/theme_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tourist_safety/features/ai/offline_setup.dart';
import 'package:tourist_safety/features/ai/ui/model_hub_logic.dart' show sizeLabel;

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

  final SosController _sos = SosController.instance;

  late AnimationController _sosIndicatorController;
  late Animation<double> _sosIndicatorAnimation;

  late final List<Widget> _pages;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    MainShell.currentTab.value = widget.tab;
    _life = AppLifecycleListener(onResume: () {
      _checkProtection();
      _checkForUpdate();
    });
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

    // Initialize pages
    // Built on first visit, then kept alive (a PageView would otherwise dispose them).
    _pages = [
      HomeScreen(onSosPressed: _openSos),
      ChatTab(
        onSwipePastStart: () => _selectTab(ShellTabs.home),
        onSwipePastEnd: () => _selectTab(ShellTabs.groups),
      ),
      const GroupsScreen(),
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

  @override
  void dispose() {
    _life.dispose();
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
    final offer = await UpdateService.instance.checkIfDue();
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
    if (!mounted || !await OfflineSetup.instance.shouldOffer() || !mounted) return;
    // The first-run permission screen is pushed over the shell: wait until it is closed.
    for (var i = 0; i < 120 && mounted && !(ModalRoute.of(context)?.isCurrent ?? true); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (!mounted) return;
    final model = await OfflineSetup.instance.preview();
    if (!mounted) return;
    if (model == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This phone does not have room for an offline model right now.')),
      );
      return;
    }
    var wifiOnly = model.sizeBytes > 250 * 1000 * 1000;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          scrollable: true,
          icon: Icon(Iconsax.cpu, color: AppColors.primary),
          title: const Text('Answer without internet?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Saarthi can download ${model.displayName} (${sizeLabel(model.sizeBytes)}) and the guides for '
                'where you are and where you are going, so it still answers when there is no signal. '
                'It downloads in the background and continues after you close the app.',
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: wifiOnly,
                onChanged: (v) => setLocal(() => wifiOnly = v ?? false),
                title: const Text('Only on Wi-Fi'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Download')),
          ],
        ),
      ),
    );
    if (yes != true) {
      await OfflineSetup.instance.decline();
      return;
    }
    final started = await OfflineSetup.instance.start(wifiOnly: wifiOnly);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(started == null
            ? 'This phone does not have room for an offline model right now.'
            : 'Downloading ${started.displayName} in the background.'),
        action: SnackBarAction(label: 'View', onPressed: () => context.push(Routes.models)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Read above the Scaffold: the Scaffold strips the keyboard inset from its body.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return PopScope(
      // Back on a tab other than Home goes to Home first.
      canPop: _bottomNavIndex == ShellTabs.home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _selectTab(ShellTabs.home);
      },
      child: AnimatedBuilder(
        animation: ThemeManager(),
        builder: (context, _) => ValueListenableBuilder<SosState>(
          valueListenable: _sos,
          builder: (context, sos, _) {
            final sosActive = sos.phase != SosPhase.idle;
            final topInset = MediaQuery.paddingOf(context).top;
            return Scaffold(
              backgroundColor: Theme.of(context).scaffoldBackgroundColor,
              body: Stack(
                children: [
                  Positioned.fill(
                    child: ShellBody(
                      bannerSpace: sosActive ? _SosBanner.height + AppSpacing.md : null,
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
                            const BottomScrim(),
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
