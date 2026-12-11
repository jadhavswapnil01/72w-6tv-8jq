import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/sos/sos_hold_button.dart';

class _Haptics implements SosHaptics {
  final log = <String>[];

  @override
  void holding() => log.add('holding');

  @override
  void released() => log.add('released');

  @override
  void sent() => log.add('sent');
}

void main() {
  late _Haptics haptics;
  late int sent;

  Future<void> pump(WidgetTester tester) async {
    haptics = _Haptics();
    sent = 0;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.dark),
      home: Scaffold(body: Center(child: SosHoldButton(onSent: () => sent++, haptics: haptics))),
    ));
  }

  testWidgets('holding for 5 s sends the SOS once', (tester) async {
    await pump(tester);
    final gesture = await tester.startGesture(tester.getCenter(find.byType(SosHoldButton)));
    await tester.pump(); // the hold's clock starts with the next frame
    await tester.pump(const Duration(milliseconds: 4900));
    expect(sent, 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(sent, 1);
    await tester.pump(const Duration(seconds: 3));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(sent, 1);
    expect(haptics.log, ['holding', 'sent']);
  });

  testWidgets('letting go early sends nothing and starts over', (tester) async {
    await pump(tester);
    var gesture = await tester.startGesture(tester.getCenter(find.byType(SosHoldButton)));
    await tester.pump(); // the hold's clock starts with the next frame
    await tester.pump(const Duration(seconds: 3));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(sent, 0);
    expect(haptics.log, ['holding', 'released']);

    gesture = await tester.startGesture(tester.getCenter(find.byType(SosHoldButton)));
    await tester.pump(); // the hold's clock starts with the next frame
    await tester.pump(const Duration(seconds: 3));
    expect(sent, 0, reason: 'the second hold starts from zero');
    await tester.pump(const Duration(milliseconds: 2100));
    expect(sent, 1);
    await gesture.up();
  });

  testWidgets('says what to do, for screen readers too', (tester) async {
    await pump(tester);
    expect(find.text('Hold for 5 seconds'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Hold for 5 seconds to send an SOS')), findsOneWidget);
  });

  test('the hold waveform: 150 ms pulses every 500 ms, getting stronger', () {
    final w = holdWaveform(const Duration(seconds: 5));
    expect(w.timings.length, w.amplitudes.length);
    expect(w.timings.take(4), [0, 150, 350, 150]);
    expect(w.amplitudes.take(4), [0, w.amplitudes[1], 0, w.amplitudes[3]]);
    final pulses = [for (var i = 1; i < w.amplitudes.length; i += 2) w.amplitudes[i]];
    expect(pulses.length, 10);
    expect(pulses.first, greaterThanOrEqualTo(40));
    expect(pulses.last, 255);
    for (var i = 1; i < pulses.length; i++) {
      expect(pulses[i], greaterThan(pulses[i - 1]));
    }
    expect(w.timings.reduce((a, b) => a + b), lessThanOrEqualTo(5000));
  });
}
