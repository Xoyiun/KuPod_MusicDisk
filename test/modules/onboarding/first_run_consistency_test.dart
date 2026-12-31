// 首启流程一致性回归：底色跟随主题、主按钮位置与形状相同、转场统一。
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/theme/app_theme.dart';
import 'package:kupod_musicdisk/modules/onboarding/first_run_widgets.dart';
import 'package:kupod_musicdisk/modules/onboarding/onboarding_content.dart';
import 'package:kupod_musicdisk/modules/onboarding/onboarding_page.dart';
import 'package:kupod_musicdisk/modules/onboarding/security_notice_page.dart';
import 'package:kupod_musicdisk/modules/onboarding/user_agreement_page.dart';
import 'package:kupod_musicdisk/providers/car_mode_provider.dart';
import 'package:kupod_musicdisk/providers/theme_provider.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart'
    hide RoundedPolygon, CornerRounding;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in const [Size(400, 860), Size(900, 1200), Size(1200, 800)]) {
    testWidgets('三页主按钮同位同形且不盖住壁纸 $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);

      final rects = <Rect>[];
      for (final page in [
        SecurityNoticePage(onAgreed: () {}),
        UserAgreementPage(onAgreed: () {}),
        const OnboardingPage(),
      ]) {
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
              ChangeNotifierProvider(create: (_) => CarModeProvider()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightThemeFromSeed(
                AppTheme.defaultSeedColor,
              ).copyWith(scaffoldBackgroundColor: Colors.transparent),
              home: page,
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          isNull,
        );
        expect(tester.getSize(find.byType(M3EFilledButton)).height, 56);
        rects.add(tester.getRect(find.byType(M3EFilledButton)));
      }
      expect(rects[1], rects[0]);
      expect(rects[2], rects[0]);
    });
  }

  for (final size in const [Size(400, 860), Size(1200, 800)]) {
    testWidgets('滑到最后一页：顶栏不动，标题只渐显不重播 $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ChangeNotifierProvider(create: (_) => CarModeProvider()),
          ],
          child: const MaterialApp(home: OnboardingPage()),
        ),
      );
      final brand = tester.getRect(find.text('酷播音碟').first);
      for (var i = 0; i < onboardingPages.length - 2; i++) {
        await tester.tap(find.byType(M3EFilledButton));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byType(M3EFilledButton));

      final title = find.text(onboardingPages.last.title);
      var lastOpacity = 0.0;
      var lastTop = double.infinity;
      for (var frame = 0; frame < 60; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.getRect(find.text('酷播音碟').first), brand);
        if (title.evaluate().isEmpty) continue;
        final fade = tester.widget<FadeTransition>(
          find.ancestor(of: title, matching: find.byType(FadeTransition)).first,
        );
        final top = tester.getTopLeft(title).dy;
        expect(fade.opacity.value, greaterThanOrEqualTo(lastOpacity));
        expect(top, lessThanOrEqualTo(lastTop));
        lastOpacity = fade.opacity.value;
        lastTop = top;
      }
      await tester.pumpAndSettle();
      expect(lastOpacity, 1);
      expect(find.text('开始使用'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in const [
    Size(320, 568),
    Size(640, 320),
    Size(800, 1280),
    Size(1280, 800),
  ]) {
    testWidgets('每一页在小屏大字体下都不溢出 $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ChangeNotifierProvider(create: (_) => CarModeProvider()),
          ],
          child: const MaterialApp(home: OnboardingPage()),
        ),
      );
      for (final page in onboardingPages) {
        expect(find.text(page.title), findsOneWidget);
        expect(tester.takeException(), isNull, reason: page.title);
        if (page == onboardingPages.last) break;
        await tester.tap(find.byType(M3EFilledButton));
        await tester.pumpAndSettle();
      }
    });
  }

  testWidgets('重看教程：沿用当前播放页样式，选色会关掉系统取色', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeProvider();
    await tester.pump();
    await theme.setUseAmStylePlayer(true);
    await theme.setUseCoverSeedColor(true);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: theme),
          ChangeNotifierProvider(create: (_) => CarModeProvider()),
        ],
        child: const MaterialApp(home: OnboardingPage(isReview: true)),
      ),
    );
    Future<void> next() async {
      await tester.tap(find.byType(M3EFilledButton));
      await tester.pumpAndSettle();
    }

    while (find.text('选一个主题色').evaluate().isEmpty) {
      await next();
    }
    await tester.tap(find.bySemanticsLabel('红色'));
    await tester.pumpAndSettle();
    expect(theme.useCoverSeedColor, isFalse);
    expect(theme.effectiveSeedColor, AppTheme.presetSeedColors[6]);

    await next();
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text('Apple Music'),
          matching: find.byType(InkWell),
        ),
        matching: find.byIcon(Icons.check_circle),
      ),
      findsOneWidget,
    );
  });

  testWidgets('壁纸模式：转场中旧页让位，最后淡入主页', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: ThemeData(scaffoldBackgroundColor: Colors.transparent),
        onGenerateRoute: (s) => s.name == '/'
            ? HomePageRoute<void>(
                settings: s,
                builder: (_) => const Scaffold(body: Text('home')),
              )
            : FirstRunPageRoute<void>(
                settings: s,
                builder: (_) => Scaffold(body: Text(s.name!)),
              ),
        onGenerateInitialRoutes: (_) => [
          FirstRunPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('notice')),
          ),
        ],
      ),
    );
    nav.currentState!.pushReplacementNamed('guide');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('notice'), findsNothing);
    expect(find.text('guide'), findsOneWidget);
    await tester.pumpAndSettle();

    nav.currentState!.pushNamedAndRemoveUntil('/', (_) => false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('guide'), findsNothing);
    final fades = tester.widgetList<FadeTransition>(
      find.ancestor(
        of: find.text('home'),
        matching: find.byType(FadeTransition),
      ),
    );
    expect(fades.any((f) => f.opacity.value > 0 && f.opacity.value < 1), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    expect(nav.currentState!.canPop(), isFalse);
  });
}
