import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/chat/data/chat_models.dart';
import 'package:tourist_safety/features/chat/ui/chat_view.dart';
import 'package:tourist_safety/features/guardian/guardian_providers.dart';
import 'package:tourist_safety/features/home/home_actions_section.dart';
import 'package:tourist_safety/features/home/smart_actions.dart';
import 'package:tourist_safety/features/sos/sos_controller.dart';

import '../chat/ui/fake_chat_view.dart';

GuardianStatus status({bool enabled = true, bool scanner = true}) =>
    GuardianStatus(enabled: enabled, running: enabled, scannerEnabled: scanner, scannerActive: scanner);

MeshSos sos(String sid, String name) => MeshSos(
      sid: sid, own: false, state: MeshSessionState.active, hop: 1, name: name,
      sentAtMs: 0, lastHeardMs: 0, relaying: true,
    );

ChatConversation unread(String id, String title) => ChatConversation(
      id: id, kind: ConversationKind.direct, title: title, unread: 1, updatedAt: 5,
      lastMessage: ChatMessage(id: 'm', conversationId: id, senderId: 'x', kind: ChatKind.text, body: 'hi',
          origin: ChatOrigin.online, createdAt: 5, state: DeliveryState.received),
    );

class Rig {
  final sos = ValueNotifier(const SosState());
  final mesh = StreamController<MeshInfo>.broadcast();
  final chat = ValueNotifier<ChatView?>(FakeChatView());
  final location = StreamController<bool>.broadcast();
  bool bluetooth = true;

  late final sources = HomeSignalSources(
    sos: sos,
    meshLoad: () async => MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: const []),
    meshUpdates: mesh.stream,
    chat: chat,
    locationOn: () async => true,
    locationChanges: location.stream,
    bluetoothOn: () async => bluetooth,
  );

  Future<void> Function(HomeAction a) onAction = (_) async {};

  Future<void> pump(WidgetTester t, {GuardianStatus? guardian}) async {
    await t.pumpWidget(ProviderScope(
      overrides: [guardianStatusProvider.overrideWith((ref) => Stream.value(guardian ?? status()))],
      child: MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: Scaffold(body: HomeActionsSection(alerts: const [], sources: sources, onAction: (a) => onAction(a))),
      ),
    ));
    await t.pumpAndSettle();
  }
}

void main() {
  hintTests();
  testWidgets('follows what happens: a message comes in, then an SOS is heard nearby', (t) async {
    final rig = Rig();
    await rig.pump(t);
    expect(find.text('Call 112'), findsOneWidget);
    expect(find.text('Reply to Ravi'), findsNothing);

    rig.chat.value = FakeChatView(conversations: [unread('d-1', 'Ravi')]);
    await t.pumpAndSettle();
    expect(find.text('Reply to Ravi'), findsOneWidget);

    rig.mesh.add(MeshInfo(hasIdentity: true, scanning: true, bluetoothOn: true, bleSupported: true, scanPermitted: true, advertisePermitted: true, advertising: true, advertiseFailed: false, serviceRunning: true, sessions: [sos('a1b2c3d4', 'Meera')]));
    await t.pumpAndSettle();
    expect(t.getTopLeft(find.text('Help Meera')).dx, lessThan(t.getTopLeft(find.text('Reply to Ravi')).dx));

    rig.sos.value = const SosState(phase: SosPhase.active);
    await t.pumpAndSettle();
    expect(find.text('SOS is on'), findsOneWidget);
  });

  testWidgets('location turned off shows the fix at once', (t) async {
    final rig = Rig();
    await rig.pump(t);
    rig.location.add(false);
    await t.pumpAndSettle();
    expect(find.text('Turn on location'), findsOneWidget);
  });

  testWidgets('Bluetooth off, with the SOS scanner on, offers to turn it on', (t) async {
    await (Rig()..bluetooth = false).pump(t);
    expect(find.text('Turn on Bluetooth'), findsOneWidget);
  });

  testWidgets('once Bluetooth is turned on, the fix goes away (no dialog, so no return to the app)', (t) async {
    final rig = Rig()..bluetooth = false;
    rig.onAction = (a) async {
      if (a.kind == HomeActionKind.turnOnBluetooth) rig.bluetooth = true; // Android switches it a moment later
    };
    await rig.pump(t);
    await t.tap(find.text('Turn on Bluetooth'));
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(find.text('Turn on Bluetooth'), findsNothing);
  });

  testWidgets('Bluetooth off does not matter while the SOS scanner is paused', (t) async {
    await (Rig()..bluetooth = false).pump(t, guardian: status(scanner: false));
    expect(find.text('Turn on Bluetooth'), findsNothing);
  });

  testWidgets('paused protection offers to resume it', (t) async {
    await Rig().pump(t, guardian: status(enabled: false));
    expect(find.text('Resume protection'), findsOneWidget);
  });
}

void hintTests() {
  testWidgets('a pause of a second names what needs attention, once; a touch puts it away', (t) async {
    await Rig().pump(t, guardian: status(enabled: false));
    expect(find.textContaining('Protection is paused'), findsNothing);
    await t.pump(const Duration(milliseconds: 1100));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Protection is paused'), findsOneWidget);

    await t.tapAt(const Offset(5, 500));
    await t.pumpAndSettle();
    expect(find.textContaining('Protection is paused'), findsNothing);

    // Said once: another pause stays quiet.
    await t.pump(const Duration(milliseconds: 1500));
    await t.pumpAndSettle();
    expect(find.textContaining('Protection is paused'), findsNothing);
  });
}
