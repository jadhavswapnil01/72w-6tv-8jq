// NEW FILE  ->  test/layout/overflow_matrix_test.dart
//
// R11 "nothing may overflow", enforced. Pumps the layout-critical widgets at small/large screens
// and 1.0x / 1.3x / 1.4x font scale (through the real appChrome, so the global clamp is under test)
// and fails on any RenderFlex overflow. Add every new fixed-size widget here.
//
// Run:  flutter test test/layout
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/shell/saarthi_bottom_bar.dart';
import 'package:tourist_safety/app/theme/app_chrome.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/groups/ui/group_page_parts.dart';
import 'package:tourist_safety/features/home/quick_actions.dart';
import 'package:tourist_safety/features/home/score_details_panel.dart';
import 'package:tourist_safety/features/home/score_factors.dart';
import 'package:tourist_safety/features/home/smart_actions.dart';
import 'package:iconsax/iconsax.dart';

const _sizes = <Size>[Size(320, 568), Size(360, 640), Size(411, 891), Size(800, 360), Size(900, 1200)];
const _scales = <double>[1.0, 1.3, 1.4, 2.0]; // 2.0 is clamped to 1.4 by appChrome

Future<void> _pump(WidgetTester t, Size size, double scale, Widget child, {Brightness b = Brightness.light}) async {
  t.view.devicePixelRatio = 2;
  t.view.physicalSize = size * 2;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(() {
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
    t.platformDispatcher.clearTextScaleFactorTestValue();
  });
  await t.pumpWidget(
    MaterialApp(
      theme: buildTheme(b),
      builder: appChrome,
      home: Scaffold(body: child),
    ),
  );
  await t.pump(const Duration(milliseconds: 400));
}

void _matrix(String name, Widget Function() build) {
  for (final size in _sizes) {
    for (final scale in _scales) {
      for (final b in Brightness.values) {
        testWidgets('$name @ ${size.width.toInt()}x${size.height.toInt()} x$scale ${b.name}', (t) async {
          await _pump(t, size, scale, build(), b: b);
          expect(t.takeException(), isNull);
        });
      }
    }
  }
}

void main() {
  _matrix(
    'bottom bar',
    () => Align(
      alignment: Alignment.bottomCenter,
      child: SaarthiBottomBar(index: 1, onSelect: (_) {}, onSos: () {}, sosActive: true),
    ),
  );

  // Four tiles, every label as long as it gets.
  _matrix('quick actions (worst case)', () {
    final actions = homeActions(
      const HomeSignals(
        sosOn: true,
        nearbySos: [(sid: 'a', name: 'Aishwarya Venkataraman')],
        dangerAlerts: [(id: '1', title: 'x')],
        unread: [(id: 'c', title: 'Backpackers of Rajasthan', count: 120, group: true)],
        locationOn: false,
        protectionOn: false,
        bluetoothOff: true,
      ),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: QuickActions(actions: actions, onAction: (_) async {}),
    );
  });

  // All five factor kinds at once.
  _matrix(
    'factor tiles (5)',
    () => SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: FactorTiles(
        factors: scoreFactors(const [
          'Inside a danger zone',
          'Poor air quality',
          'It is night',
          'Battery low',
          'Something else worth knowing',
        ]),
      ),
    ),
  );

  _matrix(
    'group actions row',
    () => Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: GroupAction(icon: Iconsax.messages_2, label: 'Chat', onPressed: () {})),
          Expanded(child: GroupAction(icon: Iconsax.user_add, label: 'Invite', onPressed: () {})),
          Expanded(child: GroupAction(icon: Iconsax.location, label: 'Share location', onPressed: () {})),
          Expanded(child: GroupAction(icon: Iconsax.setting_2, label: 'Settings', onPressed: () {})),
        ],
      ),
    ),
  );
}
