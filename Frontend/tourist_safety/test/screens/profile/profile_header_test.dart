import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/app/theme/app_theme.dart';
import 'package:tourist_safety/core/ui/collapsing_header.dart';
import 'package:tourist_safety/screens/profile/profile_header.dart';

const statusBar = 24.0;

Future<({ScrollController scroll, HeaderTitleFade fade})> pump(WidgetTester t) async {
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 2.75;
  t.view.padding = const FakeViewPadding(top: statusBar * 2.75);
  addTearDown(t.view.reset);

  final scroll = ScrollController();
  final fade = HeaderTitleFade(scroll: scroll);
  addTearDown(() {
    fade.dispose();
    scroll.dispose();
  });

  await t.pumpWidget(
    ProviderScope(child: MaterialApp(
      theme: buildTheme(Brightness.dark),
      home: Builder(
        builder: (context) {
          final tint = headerTint(context);
          fade.barBottom = HeaderMetrics.barBottom(statusBar);
          return Scaffold(
            body: Stack(
              children: [
                OverscrollBackdrop(controller: scroll, color: tint, headerExtent: HeaderMetrics.maxExtent(statusBar)),
                CustomScrollView(
                  controller: scroll,
                  physics: const BouncingScrollPhysics(),
                  slivers: [
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: CollapsingAvatarHeader(
                        topPadding: statusBar,
                        tint: tint,
                        titleFade: fade,
                        title: 'Asha Rao',
                        subtitle: 'asha@example.com',
                        leading: const BackButton(),
                        avatar: (size) => ProfileAvatar(
                          name: 'Asha Rao',
                          photoPath: null,
                          size: size,
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: HeaderIdentity(
                        nameKey: fade.anchor,
                        name: 'Asha Rao',
                        caption: 'asha@example.com',
                        tint: tint,
                        children: const [SizedBox(height: 32)],
                      ),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 3000)),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    )),
  );
  await t.pump();
  fade.refresh();
  await t.pump();
  return (scroll: scroll, fade: fade);
}

void main() {
  testWidgets('open: the big avatar sits below the bar, and titleFade is 0', (t) async {
    final (:scroll, :fade) = await pump(t);
    expect(scroll.offset, 0);
    expect(fade.value, 0);
    final avatar = t.getRect(find.byType(ProfileAvatar));
    expect(avatar.width, closeTo(HeaderMetrics.bigAvatar, 0.5));
    expect(avatar.top, greaterThanOrEqualTo(statusBar + HeaderMetrics.bar));
    expect(find.text('AR'), findsOneWidget);
  });

  testWidgets('scrolled: the small avatar sits after the back button, below the status bar, and titleFade is 1', (t) async {
    final (:scroll, :fade) = await pump(t);
    scroll.jumpTo(600);
    await t.pump();
    fade.refresh();
    await t.pump();

    expect(fade.value, 1);
    final avatar = t.getRect(find.byType(ProfileAvatar));
    expect(avatar.width, closeTo(HeaderMetrics.smallAvatar, 0.5));
    expect(avatar.left, closeTo(HeaderMetrics.smallAvatarLeft, 0.5));
    expect(avatar.top, greaterThanOrEqualTo(statusBar));
  });

  testWidgets('pulled down past the top, OverscrollBackdrop fills the gap', (t) async {
    await pump(t);
    final gesture = await t.startGesture(t.getCenter(find.byType(HeaderIdentity)));
    await gesture.moveBy(const Offset(0, 200));
    await t.pump();

    final backdrop = find.descendant(
      of: find.byType(OverscrollBackdrop),
      matching: find.byType(SizedBox),
    );
    expect(backdrop, findsOneWidget);
    expect(t.getSize(backdrop).height, greaterThan(0));

    await gesture.up();
    await t.pumpAndSettle();
  });
}
