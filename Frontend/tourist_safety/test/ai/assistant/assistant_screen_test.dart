import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/core/net/connectivity_service.dart';
import 'package:tourist_safety/app/nav/drop_focus_on_push.dart';
import 'package:tourist_safety/app/shell/shell_tabs.dart';
import 'package:tourist_safety/features/ai/assistant/assistant_screen.dart';
import 'package:tourist_safety/features/chat/ui/chat_sections.dart';
import 'package:tourist_safety/main_screen.dart';
import 'package:tourist_safety/providers/sse_providers.dart';

/// The shell hosts tab pages in a resizing Scaffold and hides its bottom bar while
/// the keyboard is up, so the page only learns about the keyboard from the window.
Widget _shell() => ProviderScope(
  overrides: [netStateProvider.overrideWith((ref) => Stream.value(NetState.initial))],
  child: MaterialApp(
    navigatorObservers: [DropFocusOnPush()],
    theme: buildTheme(Brightness.dark),
    home: const Scaffold(body: AssistantScreen()),
  ),
);

void main() {
  testWidgets('the input sits just above the keyboard, and above the bottom bar without it', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_shell());
    await tester.pumpAndSettle();
    final screenHeight = 2400 / 2.75;
    final field = find.byType(TextField);
    final clearance = AppBars.bottomSpace(EdgeInsets.zero);
    expect(screenHeight - tester.getBottomLeft(field).dy, greaterThan(clearance));

    const keyboard = 300.0;
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard * 2.75);
    await tester.pumpAndSettle();
    final gap = screenHeight - keyboard - tester.getBottomLeft(field).dy;
    expect(gap, lessThan(AppSpacing.xl), reason: 'gap above the keyboard was $gap');

    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(screenHeight - tester.getBottomLeft(field).dy, greaterThan(clearance));
  });

  testWidgets('the input takes focus when the Chat tab settles and lets go when it leaves', (tester) async {
    addTearDown(() => MainShell.currentTab.value = ShellTabs.home);
    MainShell.currentTab.value = ShellTabs.home;
    await tester.pumpWidget(_shell());
    await tester.pumpAndSettle();
    bool focused() => tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus;
    expect(focused(), isFalse);

    MainShell.currentTab.value = ShellTabs.chat;
    await tester.pump(const Duration(milliseconds: 100));
    expect(focused(), isFalse, reason: 'waits for the page swipe to settle');
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(focused(), isTrue);

    MainShell.currentTab.value = ShellTabs.map;
    await tester.pump();
    expect(focused(), isFalse);
  });

  group('a screen opened over the chat and closed again', () {
    Future<NavigatorState> openChat(WidgetTester tester) async {
      MainShell.currentTab.value = ShellTabs.chat;
      await tester.pumpWidget(_shell());
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      return tester.state<NavigatorState>(find.byType(Navigator));
    }

    bool focused(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus;
    Route<void> page() => MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Offline models')));

    testWidgets('does not bring the keyboard back', (tester) async {
      addTearDown(() => MainShell.currentTab.value = ShellTabs.home);
      final nav = await openChat(tester);
      expect(focused(tester), isTrue, reason: 'arriving at an empty chat opens it');
      nav.push(page());
      await tester.pumpAndSettle();
      nav.pop();
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      expect(focused(tester), isFalse);
    });

    testWidgets('with a message half written, the keyboard comes back for it', (tester) async {
      addTearDown(() => MainShell.currentTab.value = ShellTabs.home);
      final nav = await openChat(tester);
      await tester.enterText(find.byType(TextField), 'nearest pharm');
      nav.push(page());
      await tester.pumpAndSettle();
      nav.pop();
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      expect(focused(tester), isTrue);
    });

    testWidgets('after the tab changed underneath, the chat does not take the keyboard', (tester) async {
      addTearDown(() => MainShell.currentTab.value = ShellTabs.home);
      final nav = await openChat(tester);
      nav.push(page());
      await tester.pumpAndSettle();
      MainShell.currentTab.value = ShellTabs.home; // a link opened home under the screen on top
      await tester.pump();
      nav.pop();
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      expect(focused(tester), isFalse);
    });
  });

  testWidgets('closed by the user, the keyboard stays down when they come back to the tab', (tester) async {
    addTearDown(() => MainShell.currentTab.value = ShellTabs.home);
    addTearDown(tester.view.resetViewInsets);
    MainShell.currentTab.value = ShellTabs.chat;
    await tester.pumpWidget(_shell());
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    bool focused() => tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus;
    expect(focused(), isTrue);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300); // keyboard up
    await tester.pump();
    tester.view.resetViewInsets(); // the user puts it away
    await tester.pump();
    expect(focused(), isFalse);

    MainShell.currentTab.value = ShellTabs.map;
    await tester.pumpAndSettle();
    MainShell.currentTab.value = ShellTabs.chat;
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(focused(), isFalse);
  });

  testWidgets('switching the Chat tab to Messages lets go of the keyboard; back to Saarthi takes it again', (
    tester,
  ) async {
    addTearDown(() => MainShell.currentTab.value = ShellTabs.home);
    addTearDown(() => ChatSections.current.value = ChatSection.saarthi);
    MainShell.currentTab.value = ShellTabs.chat;
    await tester.pumpWidget(_shell());
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    bool focused() => tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus;
    expect(focused(), isTrue);
    addTearDown(tester.view.resetViewInsets);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300); // typing
    await tester.pump();

    ChatSections.current.value = ChatSection.messages;
    await tester.pump();
    expect(focused(), isFalse);
    tester.view.resetViewInsets();
    await tester.pump();
    ChatSections.current.value = ChatSection.saarthi;
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(focused(), isTrue, reason: 'the user was typing when they switched away');
  });

  testWidgets('an answer that came while Messages was in front: its dot goes once Saarthi is opened', (tester) async {
    addTearDown(() {
      MainShell.currentTab.value = ShellTabs.home;
      ChatSections.current.value = ChatSection.saarthi;
      ChatSections.assistantUnread.value = false;
    });
    MainShell.currentTab.value = ShellTabs.chat;
    ChatSections.current.value = ChatSection.messages;
    await tester.pumpWidget(_shell());
    await tester.pumpAndSettle();
    ChatSections.assistantUnread.value = true;
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(ChatSections.assistantUnread.value, isTrue, reason: 'still unread behind Messages');
    ChatSections.current.value = ChatSection.saarthi;
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(ChatSections.assistantUnread.value, isFalse);
  });

  test('the assistant never asks for GPS (it reuses the guardian estimate)', () {
    final gps = RegExp(r'geolocator|Geolocator|getCurrentPosition|package:location/');
    final offenders = [
      for (final f in Directory('lib/features/ai').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && gps.hasMatch(f.readAsStringSync())) f.path,
    ];
    expect(offenders, isEmpty);
  });
}
