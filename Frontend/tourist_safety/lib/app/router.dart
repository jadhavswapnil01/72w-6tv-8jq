import '../features/home/share_request.dart';
import 'nav/drop_focus_on_push.dart';
import 'nav/pending_location.dart';
import 'nav/transitions.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../core/deeplinks/deep_link_service.dart';
import '../features/best_plans/best_plan_page.dart';
import '../features/best_plans/best_plans.dart' show ReadyPlan;
import '../features/best_plans/best_plans_page.dart';
import '../features/flex/flex_page.dart';
import '../features/flex/maker_scope.dart';
import '../features/flex/wish.dart';
import '../features/dev/console/answers_page.dart';
import '../features/dev/console/console_screen.dart';
import '../features/dev/console/switches_page.dart';
import '../features/dev/dev_access.dart';
import '../features/dev/console/errors_page.dart';
import '../features/dev/console/flow_view.dart';
import '../features/dev/console/guide_raw_page.dart';
import '../features/dev/console/guides_page.dart';
import '../features/dev/console/jobs_page.dart';
import '../features/dev/console/models_page.dart';
import '../features/dev/console/said_page.dart';
import '../features/dev/developer_page.dart';
import '../features/trips/trip_import_screen.dart';
import '../features/ai/ui/model_hub_screen.dart';
import '../features/ai/assistant/saarthi_settings_screen.dart';
import '../features/chat/ui/chat_screen.dart';
import '../features/home/alert_detail_screen.dart';
import '../features/chat/ui/chat_sections.dart';

import '../main_screen.dart';
import '../screens/auth/login_screen.dart';
import '../screens/auth/registration_flow_screen.dart';
import '../screens/auth/welcome_screen.dart';
import '../screens/groups/group_detail_screen.dart';
import '../screens/groups/group_settings_screen.dart';
import '../screens/groups/live_tracking_screen.dart';
import '../features/guide/arrival_screen.dart';
import '../features/onboarding/travel_style.dart';
import '../features/guide/city_pack.dart' show CityPack;
import '../features/guide/tour/tour_screen.dart';
import '../features/guide/tour/walk_screen.dart';
import '../features/guide/city_guide_screen.dart';
import '../features/map/zone_screen.dart';
import '../features/map/zones_v2.dart' show legacyZoneIdOffset;
import '../features/mesh/mesh_status_screen.dart';
import '../features/sos/mesh_sos_detail_screen.dart';
import '../features/sos/sos_screen.dart';
import '../features/onboarding/protection_setup_screen.dart';
import '../features/update/update_screen.dart';
import '../screens/medical/medical_records_screen.dart';
import '../screens/people/person_profile_screen.dart';
import '../screens/profile/edit_profile_screen.dart';
import '../screens/profile/profile_screen.dart';
import '../features/privacy/emergency_profile_edit_screen.dart';
import '../features/privacy/privacy_center_screen.dart';
import '../features/me/taste_page.dart';
import '../features/settings/safety_settings_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/settings/storage_settings_screen.dart';
import 'auth_state.dart';
import 'route_loaders.dart';
import 'routes.dart';
import 'splash_screen.dart';
import '../screens/groups/join_group_screen.dart';
import '../screens/groups/qr_scanner_screen.dart';
import '../features/safety/checkin_ui.dart';
import '../features/safety/ride_check.dart';
import '../features/emergency/help_hub.dart';
import '../features/reminders/reminders_screen.dart';
export 'routes.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>(
  debugLabel: 'root',
);

/// The app's router. Created once; redirects follow [AuthState.instance].
final GoRouter appRouter = _createAppRouter();

GoRouter _createAppRouter() {
  final router = buildRouter(AuthState.instance);
  if (kDebugMode) {
    router.routerDelegate.addListener(
      () => debugPrint(
        '[route] ${router.routerDelegate.currentConfiguration.uri}',
      ),
    );
  }
  return router;
}

/// `saarthi://` links, push taps and notification taps all open screens through this.
final DeepLinks appDeepLinks = DeepLinks(go: openLocation);

enum LinkAction { go, push }

/// Paths that render inside the tab shell: the tabs, routes nested under a tab, and
/// routes that currently redirect into a tab.
bool _inShell(String path) =>
    Routes.tabIndexOf(path) >= 0 ||
    Routes.tabs.any((tab) => path.startsWith('$tab/')) ||
    path == Routes.assistant ||
    path.startsWith('/sos/mesh/');

/// How a link to [location] should be opened from [currentPath]: screens outside the
/// tabs are pushed over the shell when it is on screen, so the shell (and its live
/// connections) is not torn down; everything else is a plain `go`.
LinkAction linkAction(
  String location, {
  required String currentPath,
  required bool signedIn,
}) {
  final path = Uri.parse(location).path;
  if (!signedIn || _inShell(path) || !_inShell(currentPath))
    return LinkAction.go;
  return LinkAction.push;
}

/// Closes the sheets and the pages opened by hand (Navigator.push) that lie on [router]'s own page. They belong to the page that is
/// left and would hide where it goes now, also those below a page the router pushed: these come to light when it has gone.
void closeOnTop(GoRouter router) {
  void close() => router.routerDelegate.navigatorKey.currentState?.popUntil((r) => r.settings is Page);
  close();
  final delegate = router.routerDelegate;
  if (!delegate.currentConfiguration.matches.any((m) => m is ImperativeRouteMatch)) return;
  late final VoidCallback once;
  once = () {
    delegate.removeListener(once);
    WidgetsBinding.instance.addPostFrameCallback((_) => close());
  };
  delegate.addListener(once);
}

/// Opens [location] following [linkAction]. A link tapped while signed out is remembered, so
/// signing in lands there.
void openLocation(String location) {
  if (AuthState.instance.status == AuthStatus.signedOut) {
    PendingLocation.value = returnTarget(location) ?? PendingLocation.value;
  }
  final action = linkAction(
    location,
    currentPath: appRouter.routerDelegate.currentConfiguration.uri.path,
    signedIn: AuthState.instance.isSignedIn,
  );
  if (action == LinkAction.push) {
    appRouter.push(location);
  } else {
    closeOnTop(appRouter);
    appRouter.go(location);
  }
}

/// Where [status] sends a user who asked for [uri] (null = stay). [pending] is where a signed-out
/// visitor was heading; once signed in they go there instead of Home.
String? authRedirect(AuthStatus status, Uri uri, {String? pending}) {
  final path = uri.path;
  if (status == AuthStatus.unknown) {
    if (path == Routes.splash) return null;
    return Uri(
      path: Routes.splash,
      queryParameters: {'from': uri.toString()},
    ).toString();
  }
  if (path == Routes.splash) {
    if (status == AuthStatus.signedOut) return Routes.welcome;
    return returnTarget(uri.queryParameters['from']) ?? Routes.home;
  }
  if (Routes.isOpen(path)) return null;
  if (status == AuthStatus.signedOut && !Routes.isPublic(path))
    return Routes.welcome;
  if (status == AuthStatus.signedIn && Routes.isPublic(path))
    return returnTarget(pending) ?? Routes.home;
  return null;
}

/// [location] when it is a place worth coming back to after signing in (a known screen that is
/// not the splash or a sign-in screen); null otherwise.
String? returnTarget(String? location) {
  final uri = location == null ? null : Uri.tryParse(location);
  if (uri == null || !Routes.isKnown(uri.path) || Routes.isPublic(uri.path))
    return null;
  return location;
}

const _shellPageKey = ValueKey<String>('saarthi-shell');

GoRouter buildRouter(AuthState auth) {
  // The shell's tab comes from the path's place in Routes.tabs (the bar's order), never a number
  // written here.
  GoRoute tab(String path, {List<RouteBase> routes = const []}) => GoRoute(
    path: path,
    // Same page key for every tab: switching tabs updates the shell, it never re-creates it.
    pageBuilder: (context, state) => NoTransitionPage<void>(
      key: _shellPageKey,
      child: MainShell(tab: Routes.tabIndexOf(path)),
    ),
    routes: routes,
  );

  // CHANGED: [transition] picks the pattern (docs/navigation_patterns.md); [redirect] is optional.
  GoRoute screen(
    String path,
    Widget Function(GoRouterState state) build, {
    List<RouteBase> routes = const [],
    AppTransition transition = AppTransition.platform,
    GoRouterRedirect? redirect,
  }) {
    Widget page(GoRouterState state) => _HomeOnBack(child: build(state));
    final platform = transition == AppTransition.platform;
    return GoRoute(
      path: path,
      redirect: redirect,
      routes: routes,
      builder: platform ? (context, state) => page(state) : null,
      pageBuilder: platform
          ? null
          : (context, state) => AppPages.of(transition, state, page(state)),
    );
  }

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    observers: [DropFocusOnPush()],
    initialLocation: Routes.splash,
    debugLogDiagnostics: kDebugMode,
    refreshListenable: auth,
    // NEW: runs once per navigation (a redirect can run many times), so it is where a link's
    // side effect belongs. `/assistant` is the Chat tab's Saarthi section.
    onEnter: (context, current, next, router) {
      if (next.uri.path == Routes.assistant) {
        return Block.then(() {
          ChatSections.show(ChatSection.saarthi);
          router.go(Routes.chat);
        });
      }
      return const Allow();
    },
    redirect: (context, state) {
      final uri = state.uri;
      if (auth.status == AuthStatus.signedOut) {
        // Remember where a signed-out visitor was heading (a screen, or what the splash was
        // asked for). Only a memo: nothing is navigated here.
        final heading = uri.path == Routes.splash
            ? uri.queryParameters['from']
            : uri.toString();
        PendingLocation.value = returnTarget(heading) ?? PendingLocation.value;
      }
      final to = authRedirect(auth.status, uri, pending: PendingLocation.value);
      // Arrived: it has been used.
      if (auth.status == AuthStatus.signedIn &&
          PendingLocation.value == uri.toString())
        PendingLocation.clear();
      return to;
    },
    // CHANGED: still Home, but the user is told the link did not open.
    onException: (context, state, router) {
      debugPrint('[route] cannot open ${state.uri}');
      router.go(Routes.home);
      final ctx = rootNavigatorKey.currentContext;
      if (ctx != null && auth.isSignedIn) {
        ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
          const SnackBar(
            content: Text('That link could not be opened.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    },
    routes: [
      GoRoute(
        path: Routes.splash,
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: Routes.shareLocation,
        // A redirect to Home rebuilt the root navigator twice (red error screen). This page only hands over to Home
        // and then asks it to open its share choices.
        pageBuilder: (context, state) => NoTransitionPage(
          key: state.pageKey,
          child: const _HandOverToHome(),
        ),
      ),
      // CHANGED: sign-in screens are peers, not parent and child: fade through.
      GoRoute(
        path: Routes.welcome,
        pageBuilder: (context, state) =>
            AppPages.fadeThrough(state, const WelcomeScreen()),
      ),
      GoRoute(
        path: Routes.login,
        pageBuilder: (context, state) =>
            AppPages.fadeThrough(state, const LoginScreen()),
      ),
      GoRoute(
        path: Routes.register,
        pageBuilder: (context, state) =>
            AppPages.fadeThrough(state, RegistrationFlowScreen(email: state.extra is String ? state.extra! as String : null)),
      ),
      tab(Routes.home),
      tab(Routes.map),
      // Groups are part of Messages now: the old address (links, notifications, back stacks) opens it, and
      // the group's own pages below keep working.
      GoRoute(
        path: Routes.groups,
        redirect: (context, state) {
          if (state.uri.path != Routes.groups) return null;
          ChatSections.show(ChatSection.messages);
          return Routes.chat;
        },
        routes: [
          GoRoute(
            path: ':groupId',
            builder: (context, state) => GroupRouteLoader(
              groupId: state.pathParameters['groupId']!,
              builder: (group) => GroupDetailScreen(group: group),
            ),
            routes: [
              GoRoute(
                path: 'map',
                builder: (context, state) => GroupRouteLoader(
                  groupId: state.pathParameters['groupId']!,
                  builder: (group) => LiveTrackingScreen(group: group),
                ),
              ),
              GoRoute(
                path: 'live/:sessionId',
                builder: (context, state) => GroupRouteLoader(
                  groupId: state.pathParameters['groupId']!,
                  builder: (group) => LiveTrackingScreen(
                    sessionId: state.pathParameters['sessionId']!,
                    group: group,
                  ),
                ),
              ),
              // NEW: replaces Navigator.push(MaterialPageRoute(GroupSettingsScreen)). Pops with
              // `true` when something changed, as before.
              GoRoute(
                path: 'settings',
                builder: (context, state) => GroupRouteLoader(
                  groupId: state.pathParameters['groupId']!,
                  builder: (group) => GroupSettingsScreen(group: group),
                ),
              ),
            ],
          ),
        ],
      ),
      tab(
        Routes.chat,
        routes: [
          GoRoute(
            path: ':conversationId',
            builder: (context, state) {
              // Back from a conversation lands on the conversation list.
              ChatSections.show(ChatSection.messages);
              return ChatScreen(
                conversationId: state.pathParameters['conversationId']!,
                startWriting: state.uri.queryParameters['write'] == '1',
              );
            },
          ),
        ],
      ),
      screen(
        '/alerts/:alertId',
        (state) {
          final id = state.pathParameters['alertId']!;
          // An area of ours has a page that also says what to do, why, and who reported it.
          final zone = (int.tryParse(id) ?? 0) - legacyZoneIdOffset;
          return zone > 0 ? ZoneScreen(zoneId: zone) : AlertDetailScreen(alertId: id);
        },
      ),
      // CHANGED: the SOS screen rises over the app (vertical shared axis).
      screen(
        Routes.sos,
        (state) => SosScreen(),
        transition: AppTransition.riseUp,
        routes: [
          GoRoute(
            path: 'countdown',
            builder: (context, state) => SosScreen(autoCountdown: true),
          ),
          GoRoute(
            path: 'mesh',
            builder: (context, state) => MeshStatusScreen(),
            routes: [
              GoRoute(
                path: ':sid',
                builder: (context, state) => MeshSosDetailScreen(
                  sid: state.pathParameters['sid']!.toLowerCase(),
                ),
              ),
            ],
          ),
        ],
      ),
      screen(Routes.models, (state) => const ModelHubScreen()),
      screen(
        Routes.cityGuides,
        (state) => const CityGuideListScreen(),
        routes: [
          GoRoute(
            path: ':cityId',
            builder: (context, state) {
              final id = int.tryParse(state.pathParameters['cityId'] ?? '');
              return id == null
                  ? const CityGuideListScreen()
                  : CityGuideScreen(cityId: id);
            },
            routes: [
              GoRoute(
                path: 'places/:placeId',
                builder: (context, state) {
                  final id = int.tryParse(state.pathParameters['cityId'] ?? '');
                  final place = int.tryParse(
                    state.pathParameters['placeId'] ?? '',
                  );
                  return id == null
                      ? const CityGuideListScreen()
                      : CityGuideScreen(cityId: id, placeId: place);
                },
              ),
            ],
          ),
        ],
      ),
      screen(
        '/arrival/:cityId',
        (state) => ArrivalScreen(
          cityId: int.tryParse(state.pathParameters['cityId'] ?? '') ?? 0,
        ),
      ),
      screen('/tour/:placeId', (state) {
        // The guide passes its copy of the place (the tour opens offline from it); a link does not.
        final args = state.extra is TourArgs ? state.extra! as TourArgs : null;
        return TourScreen(
          placeId: int.tryParse(state.pathParameters['placeId'] ?? '') ?? 0,
          pack: args?.place,
          city: args?.city,
          cityId: args?.cityId,
        );
      }),
      screen(
        '/walk/:cityId/:walkId',
        (state) => WalkScreen(
          cityId: int.tryParse(state.pathParameters['cityId'] ?? '') ?? 0,
          walkId: int.tryParse(state.pathParameters['walkId'] ?? '') ?? 0,
          pack: state.extra is CityPack ? state.extra! as CityPack : null,
        ),
      ),
      screen(
        Routes.plans,
        (state) => BestPlansPage(
          cityId: int.tryParse(state.uri.queryParameters['city'] ?? ''),
          city: state.uri.queryParameters['name'],
          day: state.extra is DateTime ? state.extra! as DateTime : null,
        ),
        routes: [
          GoRoute(
            path: ':planId',
            builder: (context, state) => BestPlanPage(
              id: int.tryParse(state.pathParameters['planId'] ?? '') ?? 0,
              plan: state.extra is ReadyPlan ? state.extra! as ReadyPlan : null,
              day: DateTime.tryParse(state.uri.queryParameters['day'] ?? ''),
            ),
          ),
        ],
      ),
      screen(
        Routes.flex,
        (state) => FlexPage(
          args: state.extra is MakerArgs ? state.extra! as MakerArgs : null,
          wish: state.extra is Wish ? state.extra! as Wish : null,
          trip: state.uri.queryParameters['trip'],
          making: state.uri.queryParameters['making'] == '1',
        ),
      ),
      screen(
        Routes.flexBook,
        (state) => FlexPage(
          args: state.extra is MakerArgs ? state.extra! as MakerArgs : null,
          wish: state.extra is Wish ? state.extra! as Wish : null,
          trip: state.uri.queryParameters['trip'],
          book: true,
        ),
      ),
      // From a place notification's "Listen": the same tour, read aloud as soon as it is ready.
      screen('/tour/:placeId/listen', (state) {
        return TourScreen(
          placeId: int.tryParse(state.pathParameters['placeId'] ?? '') ?? 0,
          listen: true,
        );
      }),
      tab(
        Routes.trip,
        routes: [
          GoRoute(
            path: 'import',
            builder: (context, state) => TripImportScreen(job: state.uri.queryParameters['job']),
          ),
        ],
      ),
      screen(
        '/zones/:zoneId',
        (state) => ZoneScreen(
          zoneId: int.tryParse(state.pathParameters['zoneId'] ?? '') ?? 0,
        ),
      ),
      screen(Routes.saarthiSettings, (state) => const SaarthiSettingsScreen()),
      screen(
        Routes.settings,
        (state) => const SettingsScreen(),
        routes: [
          GoRoute(path: 'taste', builder: (context, state) => const TastePage()),
          GoRoute(
            path: 'safety',
            builder: (context, state) => const SafetySettingsScreen(),
          ),
          GoRoute(
            path: 'storage',
            builder: (context, state) => const StorageSettingsScreen(),
          ),
          GoRoute(
            path: 'developer',
            builder: (context, state) => const DeveloperPage(),
          ),
          GoRoute(
            path: 'dev',
            redirect: (context, state) =>
                DevAccess.instance.shown.value ? null : Routes.settings,
            builder: (context, state) => const ConsoleScreen(),
            routes: [
              GoRoute(
                path: 'answers',
                builder: (context, state) => const AnswersPage(),
                routes: [
                  GoRoute(
                    path: ':id',
                    builder: (context, state) =>
                        FlowPage(state.pathParameters['id']!),
                  ),
                ],
              ),
              GoRoute(
                path: 'said',
                builder: (context, state) => const SaidPage(),
                routes: [
                  GoRoute(
                    path: ':key',
                    builder: (context, state) =>
                        CasePage(state.pathParameters['key']!),
                  ),
                ],
              ),
              GoRoute(
                path: 'jobs',
                builder: (context, state) => const JobsPage(),
                routes: [
                  GoRoute(
                    path: ':name',
                    builder: (context, state) =>
                        JobPage(state.pathParameters['name']!),
                  ),
                ],
              ),
              GoRoute(
                path: 'switches',
                builder: (context, state) => const SwitchesPage(),
              ),
              GoRoute(
                path: 'guides',
                builder: (context, state) => const GuidesPage(),
                routes: [
                  GoRoute(
                    path: ':town',
                    builder: (context, state) =>
                        GuidePage(state.pathParameters['town']!),
                    routes: [
                      GoRoute(
                        path: 'sections/:slug',
                        builder: (context, state) => GuideSectionPage(
                          state.pathParameters['town']!,
                          state.pathParameters['slug']!,
                        ),
                      ),
                      GoRoute(
                        path: 'raw/:what',
                        builder: (context, state) => GuideRawPage(
                          state.pathParameters['town']!,
                          state.pathParameters['what']!,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              GoRoute(
                path: 'models',
                builder: (context, state) => const ModelsPage(),
              ),
              GoRoute(
                path: 'errors',
                builder: (context, state) => const ErrorsPage(),
              ),
            ],
          ),
          GoRoute(
            path: 'permissions',
            builder: (context, state) => const ProtectionSetupScreen(),
          ),
          GoRoute(
            path: 'privacy',
            builder: (context, state) => const PrivacyCenterScreen(),
          ),
          GoRoute(
            path: 'emergency-profile',
            builder: (context, state) => const EmergencyProfileEditScreen(),
          ),
        ],
      ),
      // CHANGED: edit is a real nested route (was Navigator.push). It needs the data handed over
      // in `extra`; without it (restored process) the user is sent to the profile instead.
      screen(
        Routes.profile,
        (state) => const ProfileScreen(),
        routes: [
          GoRoute(
            path: 'edit',
            redirect: (context, state) =>
                state.extra is EditProfileArgs ? null : Routes.profile,
            builder: (context, state) {
              final args = state.extra! as EditProfileArgs;
              return EditProfileScreen(
                currentData: args.data,
                photoPath: args.photoPath,
              );
            },
          ),
        ],
      ),
      // NEW: another person's profile.
      screen(
        '/people/:personId',
        (state) => PersonProfileScreen(
          personId: state.pathParameters['personId']!,
          name: state.uri.queryParameters['name'],
          conversationId: state.uri.queryParameters['c'],
        ),
      ),
      screen(Routes.scan, (state) => const QRScannerScreen()),
      screen(
        Routes.join,
        (state) => JoinGroupScreen(
          inviteToken: state.uri.queryParameters['invite_token'],
        ),
      ),
      screen(
        Routes.protectionSetup,
        (state) => const ProtectionSetupScreen(firstRun: true),
      ),
      screen(Routes.travelStyle, (state) => const TravelStyleScreen()),
      screen(Routes.medical, (state) => const MedicalRecordsScreen()),
      screen(Routes.update, (state) => const UpdateScreen()),
      screen(Routes.checkIn, (state) => const CheckInScreen()),
      screen(Routes.reminders, (state) => RemindersScreen(add: state.uri.queryParameters['new'] == '1')),
      screen(Routes.ride, (state) => const RideCheckScreen()),
      screen(
        Routes.help,
        (state) => HelpHubScreen(focus: state.uri.queryParameters['about']),
      ),
    ],
  );
}

/// Screens opened directly by a link have nothing under them; back then goes home
/// instead of closing the app.
class _HomeOnBack extends StatelessWidget {
  const _HomeOnBack({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final canPop = GoRouter.of(context).canPop();
    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) GoRouter.of(context).go(Routes.home);
      },
      child: child,
    );
  }
}

/// `/share-location` lands here for one frame, then Home takes over.
class _HandOverToHome extends StatefulWidget {
  const _HandOverToHome();

  @override
  State<_HandOverToHome> createState() => _HandOverToHomeState();
}

class _HandOverToHomeState extends State<_HandOverToHome> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      GoRouter.of(context).go(Routes.home);
      // Home is up once this has run: its share choices open over it.
      Future<void>.delayed(
        const Duration(milliseconds: 400),
        ShareLocationRequest.ask,
      );
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.shrink());
}
