import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:tourist_safety/widgets/app_qr_code.dart';

const _data = 'https://saarthi.app/join/abc';

/// The code as drawn: RGBA pixels of the widget.
Future<({int width, int height, ByteData rgba})> _capture(WidgetTester t, GlobalKey key) async =>
    (await t.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final shot = (width: image.width, height: image.height, rgba: rgba);
      image.dispose();
      return shot;
    }))!;

void main() {
  testWidgets('draws exactly the data, dark modules on white, with a light margin, at the size asked for', (t) async {
    final key = GlobalKey();
    await t.pumpWidget(MaterialApp(
      home: Center(child: RepaintBoundary(key: key, child: const AppQrCode(_data, size: 220))),
    ));
    expect(t.getSize(find.byType(AppQrCode)), const Size(220, 220));

    final shot = await _capture(t, key);
    bool dark(int x, int y) {
      final i = (y * shot.width + x) * 4;
      final r = shot.rgba.getUint8(i), g = shot.rgba.getUint8(i + 1), b = shot.rgba.getUint8(i + 2);
      return r + g + b < 3 * 128;
    }

    // The dark pixels' bounds are the symbol's: finder patterns sit in three of its corners.
    var left = shot.width, top = shot.height, right = -1, bottom = -1;
    for (var y = 0; y < shot.height; y++) {
      for (var x = 0; x < shot.width; x++) {
        if (!dark(x, y)) continue;
        if (x < left) left = x;
        if (x > right) right = x;
        if (y < top) top = y;
        if (y > bottom) bottom = y;
      }
    }
    final expected = QrImage(QrCode.fromData(data: _data, errorCorrectLevel: QrErrorCorrectLevel.L));
    final n = expected.moduleCount;
    final module = (right - left + 1) / n;
    expect((bottom - top + 1) / n, closeTo(module, 0.5), reason: 'square modules');
    expect(left, greaterThanOrEqualTo((1.5 * module).floor()), reason: 'a light margin cameras need, in dark mode too');
    expect(dark(0, 0), isFalse);

    final drawn = [
      for (var r = 0; r < n; r++)
        for (var c = 0; c < n; c++) dark((left + (c + 0.5) * module).floor(), (top + (r + 0.5) * module).floor()),
    ];
    final want = [
      for (var r = 0; r < n; r++)
        for (var c = 0; c < n; c++) expected.isDark(r, c),
    ];
    expect(drawn, want, reason: 'the code carries exactly the data');
  });

  testWidgets('reads out as an image with its label', (t) async {
    final semantics = t.ensureSemantics();
    await t.pumpWidget(const MaterialApp(home: Center(child: AppQrCode(_data, semanticsLabel: 'Invite code'))));
    expect(find.bySemanticsLabel('Invite code'), findsOneWidget);
    expect(t.getSemantics(find.byType(AppQrCode)), isSemantics(label: 'Invite code', isImage: true));
    semantics.dispose();
  });
}
