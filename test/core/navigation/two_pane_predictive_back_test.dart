import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/layout/adaptive_navigator.dart';
import 'package:kupod_musicdisk/core/layout/responsive_layout.dart';
import 'package:kupod_musicdisk/core/navigation/back_coordinator.dart';
import 'package:kupod_musicdisk/core/navigation/back_intent.dart';
import 'package:kupod_musicdisk/core/navigation/back_target_registry.dart';
import 'package:kupod_musicdisk/core/navigation/predictive_back_transition_builder.dart';

import '../../support/back_gesture.dart';

void main() {
  const tabletSize = Size(1280, 853);

  setUp(() {
    kWindowsTwoPaneEnabled.value = true;
  });
  tearDown(() => kWindowsTwoPaneEnabled.value = false);

  testWidgets('TwoPanePage：详情栈为空可预测返回页面，详情栈有页时驱动详情栈', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = tabletSize;
    addTearDown(tester.view.reset);

    final navKey = GlobalKey<NavigatorState>();
    final registry = BackTargetRegistry();
    final coordinator = BackCoordinator(
      registry: registry,
      platformOverride: TargetPlatform.android,
      isEnabled: () => true,
      resolver: () {
        final nav = navKey.currentState;
        final top = registry.rootTopRoute;
        if (top == null) return const StateBackIntent('empty');
        final pane = registry.paneDetailFor(top);
        if (pane != null) {
          final detailTop = pane.topRoute();
          if (detailTop != null && !detailTop.isFirst) {
            return intentForTopRoute(detailTop, pane.navigator());
          }
        }
        return intentForTopRoute(top, nav);
      },
    )..attach();
    addTearDown(coordinator.dispose);

    await tester.pumpWidget(
      BackCoordinatorScope(
        coordinator: coordinator,
        child: MaterialApp(
          navigatorKey: navKey,
          navigatorObservers: [registry.rootObserver],
          theme: ThemeData(
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: {
                TargetPlatform.android:
                    AppPredictiveBackPageTransitionsBuilder(),
              },
            ),
          ),
          home: const Scaffold(body: Center(child: Text('home-page'))),
        ),
      ),
    );

    navKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const TwoPanePage(child: _MasterProbe()),
      ),
    );
    await tester.pumpAndSettle();
    final twoPaneRoute = registry.rootTopRoute! as TransitionRoute<dynamic>;

    final sim = BackGestureSimulator();
    await sim.start(progress: 0.0);
    await tester.pump();
    expect(coordinator.activeRoute, same(twoPaneRoute));
    await sim.update(progress: 0.5);
    await tester.pump();
    expect(twoPaneRoute.animation!.value, closeTo(0.5, 0.001));
    await sim.cancel();
    await tester.pumpAndSettle();
    expect(find.text('master-page'), findsOneWidget);

    await sim.start(progress: 0.0);
    await sim.update(progress: 0.5);
    await sim.commit();
    await tester.pumpAndSettle();
    expect(find.text('master-page'), findsNothing);
    expect(find.text('home-page'), findsOneWidget);

    // 再开一次：详情进入自带面板栈，预测手势先驱动详情栈顶。
    navKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const TwoPanePage(child: _MasterProbe()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open-detail'));
    await tester.pumpAndSettle();
    expect(find.text('detail-page'), findsOneWidget);
    final pane = registry.paneDetailFor(registry.rootTopRoute)!;
    final detailRoute = pane.topRoute()! as TransitionRoute<dynamic>;
    expect(detailRoute.isFirst, isFalse);

    await sim.start(progress: 0.0);
    await tester.pump();
    expect(coordinator.activeRoute, same(detailRoute));
    await sim.update(progress: 0.6);
    await tester.pump();
    expect(detailRoute.animation!.value, closeTo(0.4, 0.001));
    await sim.commit();
    await tester.pumpAndSettle();
    expect(find.text('detail-page'), findsNothing);
    expect(find.text('master-page'), findsOneWidget);
  });

  testWidgets('TwoPanePage：返回手勢中，兩欄之間不透出下層頁面', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 1000);
    addTearDown(tester.view.reset);
    final navKey = GlobalKey<NavigatorState>();
    final boundary = GlobalKey();
    const below = Color(0xFFFF0000);
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          navigatorKey: navKey,
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: {
                TargetPlatform.android:
                    AppPredictiveBackPageTransitionsBuilder(),
              },
            ),
          ),
          home: const ColoredBox(color: below),
        ),
      ),
    );
    navKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const TwoPanePage(child: _MasterProbe()),
      ),
    );
    await tester.pumpAndSettle();
    final route =
        ModalRoute.of(tester.element(find.text('master-page')))!
            as TransitionRoute<dynamic>;
    route.handleStartBackGesture(progress: 1);
    route.handleUpdateBackGestureProgress(progress: 0.5);
    await tester.pump();
    await tester.pump();

    final page = tester.getRect(find.byType(DesktopTwoPane));
    late int leaked;
    await tester.runAsync(() async {
      final image = await (boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary)
          .toImage();
      final data = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final y = page.center.dy.round();
      leaked = 0;
      for (var x = page.left.ceil() + 1; x < page.right.floor() - 1; x++) {
        if (x >= image.width) break;
        final i = (y * image.width + x) * 4;
        if (data.getUint8(i) == 255 &&
            data.getUint8(i + 1) == 0 &&
            data.getUint8(i + 2) == 0) {
          leaked++;
        }
      }
      image.dispose();
    });
    expect(page.width, lessThan(1600), reason: '頁面應已跟手縮小');
    expect(leaked, 0, reason: '頁面範圍內透出下層頁面的像素數');
    route.handleCancelBackGesture();
    await tester.pumpAndSettle();
  });
}

class _MasterProbe extends StatelessWidget {
  const _MasterProbe();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('master-page'),
            TextButton(
              onPressed: () => AdaptiveNav.openDetail<void>(
                context,
                (_) => const Scaffold(body: Center(child: Text('detail-page'))),
              ),
              child: const Text('open-detail'),
            ),
          ],
        ),
      ),
    );
  }
}