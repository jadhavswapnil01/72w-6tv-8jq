import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/shell/shell_body.dart';

void main() {
  /// The shell's Scaffold under a window with the keyboard up and a status bar.
  Future<EdgeInsets> pageSees(WidgetTester t, {double? bannerSpace}) async {
    late EdgeInsets insets;
    late EdgeInsets padding;
    await t.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(400, 800),
          padding: EdgeInsets.only(top: 24, bottom: 16),
          viewInsets: EdgeInsets.only(bottom: 300),
        ),
        child: MaterialApp(
          home: Scaffold(
            body: ShellBody(
              bannerSpace: bannerSpace,
              child: Builder(
                builder: (context) {
                  insets = MediaQuery.viewInsetsOf(context);
                  padding = MediaQuery.paddingOf(context);
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      ),
    );
    expect(padding, isNotNull);
    return insets;
  }

  testWidgets('a page under the shell does not make room for the keyboard a second time', (t) async {
    expect((await pageSees(t)).bottom, 0, reason: 'the Scaffold already did');
    expect((await pageSees(t, bannerSpace: 60)).bottom, 0, reason: 'nor while the SOS banner shows');
  });

  testWidgets('the SOS banner coming and going keeps the pages as they are', (t) async {
    Widget shell(double? banner) => MaterialApp(
      home: Scaffold(body: ShellBody(bannerSpace: banner, child: const _Counter())),
    );
    await t.pumpWidget(shell(null));
    await t.tap(find.text('0'));
    await t.pump();
    expect(find.text('1'), findsOneWidget);
    await t.pumpWidget(shell(60));
    expect(find.text('1'), findsOneWidget, reason: 'the banner showing does not rebuild the pages from scratch');
    await t.pumpWidget(shell(null));
    expect(find.text('1'), findsOneWidget, reason: 'nor does it going');
  });

  testWidgets('with the SOS banner, pages start below it and lose the top inset', (t) async {
    late double top;
    late Offset at;
    await t.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(400, 800), padding: EdgeInsets.only(top: 24)),
        child: MaterialApp(
          home: Scaffold(
            body: ShellBody(
              bannerSpace: 60,
              child: Builder(
                builder: (context) {
                  top = MediaQuery.paddingOf(context).top;
                  return const SizedBox.expand(key: ValueKey('page'));
                },
              ),
            ),
          ),
        ),
      ),
    );
    at = t.getTopLeft(find.byKey(const ValueKey('page')));
    expect(top, 0);
    expect(at.dy, 84);
  });
}

class _Counter extends StatefulWidget {
  const _Counter();
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int n = 0;
  @override
  Widget build(BuildContext context) => Center(child: TextButton(onPressed: () => setState(() => n++), child: Text('$n')));
}
