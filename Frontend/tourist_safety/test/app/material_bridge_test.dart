// The one place the SDK's Material may be imported: to stand in for third-party widgets still built on it.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as legacy;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/app/app.dart';
import 'package:tourist_safety/app/theme/app_chrome.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';

void main() {
  testWidgets('legacy Material widgets see the app theme through the bridge', (t) async {
    final theme = buildTheme(Brightness.dark);
    late legacy.ThemeData seen;
    legacy.MaterialLocalizations? labels;
    late BuildContext probe;
    await t.pumpWidget(MaterialApp(
      theme: theme,
      darkTheme: theme,
      themeMode: ThemeMode.dark,
      builder: appChrome,
      home: Builder(builder: (context) {
        probe = context;
        seen = legacy.Theme.of(context);
        labels = legacy.MaterialLocalizations.of(context);
        return const SizedBox();
      }),
    ));
    expect(seen.colorScheme.primary, theme.colorScheme.primary);
    expect(seen.brightness, Brightness.dark);
    expect(labels, isNotNull);
    // The bridge's legacy Theme re-applies ambient styles below it; the app's own must survive.
    expect(IconTheme.of(probe).color, theme.iconTheme.color);
    expect(DefaultSelectionStyle.of(probe).cursorColor, theme.textSelectionTheme.cursorColor);
    expect(DefaultSelectionStyle.of(probe).selectionColor, theme.textSelectionTheme.selectionColor);
  });

  testWidgets('routes without a pageBuilder get Material transitions', (t) async {
    late BuildContext probe;
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => Builder(builder: (context) {
          probe = context;
          return const SizedBox();
        }),
      ),
    ]);
    addTearDown(router.dispose);
    await t.pumpWidget(saarthiMaterialApp(routerConfig: router, themeMode: ThemeMode.dark));
    await t.pumpAndSettle();
    expect(ModalRoute.of(probe), isA<MaterialRouteTransitionMixin<dynamic>>());
  });
}
