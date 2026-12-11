// lib/app/nav/transitions.dart
//
// Which transition for which kind of move (full table: docs/navigation_patterns.md).
//
//   platform     drill into a page from a list or a button. Android: the system's own
//                transition plus the predictive-back preview (set in app_theme.dart); iOS: slide.
//   hero         an avatar that is on both screens flies between them (SharedAvatar). It rides
//                on top of the platform transition, it is not a page transition of its own.
//   fadeThrough  moves between unrelated screens with no parent/child feeling (welcome, login,
//                register).
//   riseUp       a full-screen task that rises over the app and is dismissed, not "navigated
//                back" from (SOS).
//
// Pages built here are CustomTransitionPages: on Android they do not get the predictive-back
// preview (the back gesture still works). Use them only where the pattern earns that.
import 'package:animations/animations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:tourist_safety/app/theme/tokens.dart';

enum AppTransition { platform, fadeThrough, riseUp }

abstract final class AppPages {
  /// A page for [transition]. [AppTransition.platform] is the theme's own transition.
  static Page<void> of(
    AppTransition transition,
    GoRouterState state,
    Widget child,
  ) => switch (transition) {
    AppTransition.platform => MaterialPage<void>(
      key: state.pageKey,
      name: state.name,
      child: child,
    ),
    AppTransition.fadeThrough => fadeThrough(state, child),
    AppTransition.riseUp => sharedAxis(
      state,
      child,
      type: SharedAxisTransitionType.vertical,
    ),
  };

  static CustomTransitionPage<void> fadeThrough(
    GoRouterState state,
    Widget child,
  ) => _page(
    state,
    child,
    (context, animation, secondary, child) => FadeThroughTransition(
      animation: animation,
      secondaryAnimation: secondary,
      fillColor: Theme.of(context).scaffoldBackgroundColor,
      child: child,
    ),
  );

  static CustomTransitionPage<void> sharedAxis(
    GoRouterState state,
    Widget child, {
    SharedAxisTransitionType type = SharedAxisTransitionType.horizontal,
  }) => _page(
    state,
    child,
    (context, animation, secondary, child) => SharedAxisTransition(
      animation: animation,
      secondaryAnimation: secondary,
      transitionType: type,
      fillColor: Theme.of(context).scaffoldBackgroundColor,
      child: child,
    ),
  );

  static CustomTransitionPage<void> _page(
    GoRouterState state,
    Widget child,
    Widget Function(BuildContext, Animation<double>, Animation<double>, Widget)
    build,
  ) => CustomTransitionPage<void>(
    key: state.pageKey,
    name: state.name,
    child: child,
    transitionDuration: AppMotion.long,
    reverseTransitionDuration: AppMotion.medium,
    // "Remove animations" (accessibility): the page just appears.
    transitionsBuilder: (context, animation, secondary, child) =>
        MediaQuery.disableAnimationsOf(context)
        ? child
        : build(context, animation, secondary, child),
  );
}
