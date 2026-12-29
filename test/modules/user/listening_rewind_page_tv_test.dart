// 年度回顾页 TV 焦点/翻页契约测试。
//
// 参考库风格的全屏故事页：
//   - 进入页面 autofocus 落在故事区（整页单停点），无焦点死区；
//   - 左右键翻页、OK 下一页（裸 Focus.onKeyEvent）；
//   - 新 UI 不再有顶部时段/年份胶囊，页面在元素树中不引入额外 TV 停点。
//
// kTvBuild 是编译期常量（普通 flutter test 里恒 false），两组用例用 skip 互斥
// （同 test/core/remote/tv_card_focus_test.dart 先例），TV 契约需单跑：
//   flutter test test/modules/user/listening_rewind_page_tv_test.dart \
//     --dart-define=MD3_TV=true

import 'package:dpad/dpad.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:kupod_musicdisk/core/build_flags.dart';
import 'package:kupod_musicdisk/modules/user/listening_rewind/listening_rewind_page.dart';

import '../../test_helpers/rewind_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpUntil(
    WidgetTester tester,
    Finder finder, {
    int maxLoops = 60,
  }) async {
    var loops = 0;
    while (loops < maxLoops) {
      if (finder.evaluate().isNotEmpty) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      loops++;
    }
    fail('等待超时：未出现 $finder');
  }

  Future<void> pumpWidgetPage(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: Dpad.wrap(theme: const DpadThemeData()),
        home: ListeningRewindPage(
          load: () async => yearRewind(),
          artworkResolver: offlineArtworkResolver(),
        ),
      ),
    );
    await tester.pump();
  }

  bool focusIsStory() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context is! Element) return false;
    final widget = context.widget;
    return widget is Focus && widget.autofocus && widget.onKeyEvent != null;
  }

  double? currentPage(WidgetTester tester) {
    final pageView = tester.widget<PageView>(find.byType(PageView));
    return pageView.controller?.page;
  }

  Future<void> pressKey(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
  }

  group('非 TV 构建（普通 flutter test）', () {
    testWidgets('裸 Focus 不含 TV 停点，桌面键盘左右键翻页', (tester) async {
      await pumpWidgetPage(tester);
      await pumpUntil(
        tester,
        find.byKey(const ValueKey<String>('rewind_slide_intro')),
      );

      // kTvBuild 为 const false：TV 停点/区域不得进入元素树
      expect(find.byType(DpadFocusable), findsNothing);
      expect(find.byType(DpadRegion), findsNothing);

      await pressKey(tester, LogicalKeyboardKey.arrowRight);
      expect(currentPage(tester), closeTo(1, 0.001));
      expect(find.text('你收听了'), findsOneWidget);

      await pressKey(tester, LogicalKeyboardKey.arrowLeft);
      expect(currentPage(tester), closeTo(0, 0.001));

      // 左边界：夹取不回绕（线性叙事，非轮播）
      await pressKey(tester, LogicalKeyboardKey.arrowLeft);
      expect(currentPage(tester), closeTo(0, 0.001));
    }, skip: kTvBuild);
  });

  group('TV 构建（MD3_TV=true）', () {
    testWidgets('autofocus 落故事区（无焦点死区），左右键翻页', (tester) async {
      await pumpWidgetPage(tester);
      await pumpUntil(
        tester,
        find.byKey(const ValueKey<String>('rewind_slide_intro')),
      );

      expect(focusIsStory(), isTrue, reason: '进入页面后必须有焦点落点（无死区）');

      await pressKey(tester, LogicalKeyboardKey.arrowRight);
      expect(currentPage(tester), closeTo(1, 0.001));
      expect(find.text('你收听了'), findsOneWidget);

      await pressKey(tester, LogicalKeyboardKey.arrowLeft);
      expect(currentPage(tester), closeTo(0, 0.001));
    });

    testWidgets('OK 键翻到下一页', (tester) async {
      await pumpWidgetPage(tester);
      await pumpUntil(
        tester,
        find.byKey(const ValueKey<String>('rewind_slide_intro')),
      );

      await pressKey(tester, LogicalKeyboardKey.select);
      expect(currentPage(tester), closeTo(1, 0.001));
      expect(find.text('你收听了'), findsOneWidget);
    });
  }, skip: !kTvBuild);
}
