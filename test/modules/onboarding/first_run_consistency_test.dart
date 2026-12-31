// 首启流程一致性回归：底色跟随主题、主按钮位置与形状相同、转场统一。
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/theme/app_theme.dart';
import 'package:kupod_musicdisk/modules/onboarding/first_run_widgets.dart';
import 'package:kupod_musicdisk/modules/onboarding/onboarding_page.dart';
import 'package:kupod_musicdisk/modules/onboarding/security_notice_page.dart';
import 'package:kupod_musicdisk/modules/onboarding/user_agreement_page.dart';
import 'package:kupod_musicdisk/providers/car_mode_provider.dart';
import 'package:kupod_musicdisk/providers/theme_provider.dart';
import 'package:material_ui/material_ui.dart';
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
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).style,
          isNull,
        );
        rects.add(tester.getRect(find.byType(FilledButton)));
      }
      expect(rects[1], rects[0]);
      expect(rects[2], rects[0]);
    });
  }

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
