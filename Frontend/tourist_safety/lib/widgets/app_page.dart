// NEW FILE  ->  lib/widgets/app_page.dart
//
// One page frame for every pushed screen: the floating SaarthiTopBar (with offline chip and
// scrim) over a body that already knows how far down to start. Replaces the mix of plain
// AppBars, coloured AppBars and custom headers. SettingsPage is the same idea for lists; use
// AppPage when the body is not a plain list (animated switchers, sliver scroll views, forms).
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../app/routes.dart';
import '../app/shell/saarthi_top_bar.dart';
import '../app/theme/tokens.dart';

class AppPage extends StatelessWidget {
  const AppPage({
    super.key,
    required this.title,
    required this.bodyBuilder,
    this.actions = const [],
    this.leading,
    this.showBack = true,
    this.fallbackRoute = Routes.home,
    this.onRefresh,
  });

  /// Convenience: a padded list.
  factory AppPage.list({
    Key? key,
    required String title,
    required List<Widget> children,
    List<Widget> actions = const [],
    String fallbackRoute = Routes.home,
    Future<void> Function()? onRefresh,
  }) =>
      AppPage(
        key: key,
        title: title,
        actions: actions,
        fallbackRoute: fallbackRoute,
        onRefresh: onRefresh,
        bodyBuilder: (context, inset) => ListView(
          physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
          padding: inset,
          children: children,
        ),
      );

  final String title;

  /// Builds the body. [inset] already clears the floating bar and the system navigation inset:
  /// use it as the scroll view's padding.
  final Widget Function(BuildContext context, EdgeInsets inset) bodyBuilder;
  final List<Widget> actions;
  final Widget? leading;
  final bool showBack;

  /// Where Back goes when the page was opened with nothing under it (a notification, a link).
  final String fallbackRoute;
  final Future<void> Function()? onRefresh;

  static double topInset(BuildContext context) =>
      MediaQuery.paddingOf(context).top + AppBars.gap + AppBars.topHeight + AppSpacing.md;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final top = topInset(context);
    final inset = EdgeInsets.fromLTRB(AppSpacing.lg, top, AppSpacing.lg, padding.bottom + AppSpacing.xxl);
    Widget body = bodyBuilder(context, inset);
    if (onRefresh != null) {
      body = RefreshIndicator(edgeOffset: top, onRefresh: onRefresh!, child: body);
    }
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(child: body),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SaarthiTopBar(
              title: title,
              leading: leading ??
                  (showBack
                      ? IconButton(
                          tooltip: 'Back',
                          icon: const Icon(Icons.arrow_back_rounded),
                          onPressed: () => context.canPop() ? context.pop() : context.go(fallbackRoute),
                        )
                      : null),
              actions: actions,
            ),
          ),
        ],
      ),
    );
  }
}
