import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/layout/adaptive_navigator.dart';
import 'package:kupod_musicdisk/core/layout/covered_navigation.dart';
import 'package:kupod_musicdisk/core/layout/responsive_layout.dart';
import 'package:kupod_musicdisk/core/layout/responsive_shell.dart';
import 'package:kupod_musicdisk/core/services/desktop_lyric_service.dart';
import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/modules/player/secondary_mini_player.dart';
import 'package:kupod_musicdisk/providers/car_mode_provider.dart';
import 'package:kupod_musicdisk/providers/device_provider.dart';
import 'package:kupod_musicdisk/providers/player_provider.dart';
import 'package:kupod_musicdisk/providers/tab_config_provider.dart';
import 'package:kupod_musicdisk/providers/theme_provider.dart';
import 'package:kupod_musicdisk/widgets/resizable_splitter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePlayer extends PlayerProvider {
  @override
  Song? get currentSong => Song(
    id: 's',
    title: '標題',
    artist: '歌手',
    album: '專輯',
    duration: const Duration(seconds: 60),
  );
}

/// 側欄放在一級頁裡：二級頁直接蓋住它，側欄自己不動。
void main() {
  Zone.root.run<void>(() => DesktopLyricService.instance);

  late _FakePlayer player;
  late ValueNotifier<int> selected;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    kRailCoverProgress.value = 0;
    kSecondaryCoverProgress.value = 0;
    player = _FakePlayer();
    selected = ValueNotifier(0);
  });
  tearDown(() {
    kWindowsTwoPaneEnabled.value = false;
    player.dispose();
    selected.dispose();
  });

  final rail = find.byType(NavigationRail, skipOffstage: false);

  Future<void> pumpApp(
    WidgetTester tester, {
    Size size = const Size(900, 600),
    NavigationDestinationLabelBehavior? labels,
    int count = 2,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    // brush 是一般頁，favorites 走雙欄。
    const tabs = [
      TabItem(id: 'brush', label: 'A'),
      TabItem(id: 'favorites', label: 'B'),
    ];
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PlayerProvider>.value(value: player),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(create: (_) => CarModeProvider()),
          ChangeNotifierProvider(create: (_) => DeviceProvider()),
          ChangeNotifierProvider(create: (_) => TabConfigProvider()),
        ],
        child: MaterialApp(
          theme: ThemeData(
            navigationBarTheme: NavigationBarThemeData(labelBehavior: labels),
          ),
          home: ValueListenableBuilder<int>(
            valueListenable: selected,
            builder: (context, index, _) => ResponsiveScaffold(
              railInRootPage: true,
              hideRailNavigation: false,
              destinations: [
                for (int i = 0; i < count; i++)
                  NavigationDestination(
                    icon: const Icon(Icons.home_outlined),
                    label: 'T$i',
                  ),
              ],
              railDestinations: [
                for (int i = 0; i < count; i++)
                  NavigationRailDestination(
                    icon: const Icon(Icons.home_outlined),
                    selectedIcon: const Icon(Icons.home),
                    label: Text('T$i'),
                  ),
              ],
              drawerDestinations: const [],
              selectedIndex: index,
              onDestinationSelected: (i) => selected.value = i,
              body: SecondaryMiniPlayerHost(
                ownsBottomBar: true,
                tabId: tabs[index].id,
                child: ResponsiveShell(
                  visibleTabs: tabs,
                  selectedIndex: index,
                  pageBuilder: (id, _) => Scaffold(
                    key: ValueKey('page-$id'),
                    body: Builder(
                      builder: (context) => TextButton(
                        onPressed: () => AdaptiveNav.openDetail<void>(
                          context,
                          (_) => const Scaffold(key: Key('detail')),
                        ),
                        child: Text('open-$id'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Rect rectOf(WidgetTester tester, Finder f) => tester.getRect(f);
  final detail = find.byKey(const Key('detail'));

  for (final id in ['brush', 'favorites']) {
    testWidgets('$id：二級頁蓋滿整個畫面，側欄與一級頁寬度不變', (tester) async {
      selected.value = id == 'brush' ? 0 : 1;
      await pumpApp(tester);
      final page = find.byKey(ValueKey('page-$id'), skipOffstage: false);
      final railWidth = tester.getSize(rail).width;
      final pageSize = tester.getSize(page);
      expect(rectOf(tester, rail).left, 0);
      expect(pageSize.width, lessThanOrEqualTo(900 - railWidth));

      await tester.tap(find.text('open-$id'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getSize(rail).width, railWidth);
      expect(tester.getSize(page), pageSize);
      await tester.pumpAndSettle();
      expect(rectOf(tester, detail).right, greaterThan(850));
      expect(rectOf(tester, detail).left, lessThan(50));
      expect(find.byType(NavigationRail).hitTestable(), findsNothing);
      // 播放器回到整寬置中。
      expect(
        rectOf(tester, find.byType(SecondaryMiniPlayer)).center.dx,
        closeTo(450, 0.5),
      );

      tester.state<NavigatorState>(
        find.ancestor(of: detail, matching: find.byType(Navigator)).first,
      ).pop();
      await tester.pumpAndSettle();
      expect(find.byType(NavigationRail).hitTestable(), findsOneWidget);
      expect(tester.getSize(page), pageSize);
      expect(
        rectOf(tester, find.byType(SecondaryMiniPlayer)).left,
        greaterThanOrEqualTo(railWidth),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('並排雙欄：開詳情時側欄仍在，播放器不移動', (tester) async {
    kWindowsTwoPaneEnabled.value = true;
    selected.value = 1;
    await pumpApp(tester, size: const Size(1400, 900));
    final before = rectOf(tester, find.byType(SecondaryMiniPlayer));
    await tester.tap(find.text('open-favorites'));
    await tester.pumpAndSettle();
    expect(detail, findsOneWidget);
    expect(find.byType(NavigationRail).hitTestable(), findsOneWidget);
    expect(
      rectOf(tester, detail).left,
      greaterThan(rectOf(tester, rail).right),
    );
    expect(rectOf(tester, find.byType(SecondaryMiniPlayer)), before);
  });

  testWidgets('並排雙欄：按返回鍵時佔位接著淡入，右欄不會空白到動畫結束', (tester) async {
    kWindowsTwoPaneEnabled.value = true;
    selected.value = 1;
    await pumpApp(tester, size: const Size(1400, 900));
    final empty = find.byType(DetailEmptyState);
    await tester.tap(find.text('open-favorites'));
    await tester.pumpAndSettle();
    expect(empty, findsNothing);

    final route = ModalRoute.of(tester.element(detail))!;
    route.navigator!.pop();
    await tester.pump();
    await tester.pump(route.reverseTransitionDuration * 0.5);
    expect(route.animation!.status, AnimationStatus.reverse);
    expect(empty, findsOneWidget);
    await tester.pumpAndSettle();
    expect(empty, findsOneWidget);
    expect(detail, findsNothing);
  });

  testWidgets('並排雙欄：右欄從分隔線鋪滿到螢幕右緣，分隔線仍可拖動', (tester) async {
    kWindowsTwoPaneEnabled.value = true;
    selected.value = 1;
    await pumpApp(tester, size: const Size(1600, 1000));
    await tester.tap(find.text('open-favorites'));
    await tester.pumpAndSettle();
    final splitter = find.byType(ResizableSplitter);
    final line = find.descendant(
      of: splitter,
      matching: find.byWidgetPredicate(
        (w) => w is Container && w.constraints?.maxWidth == 1,
      ),
    );
    expect(rectOf(tester, detail).left, rectOf(tester, line).right);
    expect(rectOf(tester, detail).right, 1600);
    expect(
      rectOf(tester, find.byKey(const ValueKey('page-favorites'))).right,
      rectOf(tester, line).left,
    );

    final before = rectOf(tester, detail).left;
    // 從右欄那一側按住也能拖。
    await tester.dragFrom(
      rectOf(tester, line).centerRight + const Offset(4, 0),
      const Offset(80, 0),
    );
    await tester.pumpAndSettle();
    expect(rectOf(tester, detail).left, greaterThan(before + 40));
    expect(rectOf(tester, detail).left, rectOf(tester, line).right);
  });

  testWidgets('切換 tab：側欄是同一份，選中動畫接著播', (tester) async {
    await pumpApp(tester);
    final state = tester.state(rail);
    await tester.tap(find.text('T1'));
    await tester.pump();
    expect(rail, findsOneWidget);
    expect(tester.state(rail), same(state));
    await tester.pumpAndSettle();
    expect(find.text('open-favorites'), findsOneWidget);
    expect(find.byIcon(Icons.home), findsOneWidget);
  });

  for (final labels in NavigationDestinationLabelBehavior.values) {
    testWidgets('$labels：膠囊全程不超出側欄與項目', (tester) async {
      await pumpApp(tester, labels: labels);
      await tester.tap(find.byIcon(Icons.home_outlined).last);
      for (int i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        for (final e in find.byType(NavigationIndicator).evaluate()) {
          final r = tester.getRect(find.byWidget(e.widget));
          expect(r.width, lessThanOrEqualTo(56.01));
          expect(r.left, greaterThanOrEqualTo(0));
          expect(r.right, lessThanOrEqualTo(rectOf(tester, rail).right));
        }
      }
      await tester.pumpAndSettle();
    });
  }

  testWidgets('項目太多、螢幕太矮時側欄可捲動，不溢出', (tester) async {
    await pumpApp(tester, size: const Size(900, 360), count: 12);
    expect(tester.takeException(), isNull);
    expect(
      find.descendant(of: rail, matching: find.byType(Scrollable)),
      findsOneWidget,
    );
  });
}
