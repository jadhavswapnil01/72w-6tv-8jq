import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/features/ai/assistant/offline_strip.dart';

void main() {
  test('which note shows', () {
    OfflineStripState? of(bool offline, bool model, bool downloading) =>
        OfflineStripState.of(offline: offline, hasModel: model, downloading: downloading);
    expect(of(false, false, false), isNull);
    expect(of(true, false, false), OfflineStripState.setUp);
    expect(of(true, false, true), OfflineStripState.waiting);
    expect(of(true, true, false), OfflineStripState.ready);
  });

  test('closed with the cross: away for a week, and only that note', () async {
    SharedPreferences.setMockInitialValues({});
    final day = DateTime(2026, 12, 1, 9);
    await OfflineStripMemory.close(OfflineStripState.setUp, now: day);
    expect(await OfflineStripMemory.closed(OfflineStripState.setUp, now: day.add(const Duration(days: 6))), isTrue);
    expect(await OfflineStripMemory.closed(OfflineStripState.setUp, now: day.add(const Duration(days: 8))), isFalse);
    expect(await OfflineStripMemory.closed(OfflineStripState.ready, now: day), isFalse);
  });

  testWidgets('tap sets it up, the cross closes it', (t) async {
    var setUp = 0, closed = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: Scaffold(
          body: OfflineStrip(state: OfflineStripState.setUp, onSetUp: () => setUp++, onClose: () => closed++),
        ),
      ),
    );
    await t.tap(find.textContaining('Set up offline Saarthi', findRichText: true));
    await t.tap(find.byTooltip('Hide for a week'));
    expect((setUp, closed), (1, 1));
  });
}
