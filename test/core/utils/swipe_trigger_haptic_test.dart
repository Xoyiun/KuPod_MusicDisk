import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/utils/app_haptics.dart';
import 'package:kupod_musicdisk/core/utils/swipe_trigger_haptic.dart';
import 'package:kupod_musicdisk/modules/player/cover_switch_physics.dart';
import 'package:kupod_musicdisk/modules/player/widgets/cover_flip_crossfade.dart';
import 'package:kupod_musicdisk/modules/player/widgets/cover_switch_pager.dart';
import 'package:material_ui/material_ui.dart';

/// 滑动手势的震动必须落在「越过触发点」那一刻：起手不震、松手不重复震。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> haptics;

  setUp(() {
    haptics = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            haptics.add(call.arguments as String);
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('SwipeTriggerHaptic', () {
    test('越过触发点震一次，停在外侧与松手都不重复', () {
      final h = SwipeTriggerHaptic(HapticCategory.gesture)
        ..reset()
        ..update(0);
      expect(haptics, isEmpty);
      h
        ..update(1)
        ..update(1)
        ..commit(1);
      expect(haptics, ['HapticFeedbackType.lightImpact']);
    });

    test('拖回阈值内静默复位，再次越过重新震', () {
      SwipeTriggerHaptic(HapticCategory.gesture)
        ..update(1)
        ..update(0)
        ..update(1);
      expect(haptics, hasLength(2));
    });

    test('没到距离、靠甩动生效：松手时补震一次', () {
      SwipeTriggerHaptic(HapticCategory.gesture)
        ..update(0)
        ..commit(-1);
      expect(haptics, ['HapticFeedbackType.lightImpact']);
    });
  });

  /// 慢拖越过 [past] 再松手；返回时各阶段的震动次数已断言。
  Future<void> dragPastThenRelease(WidgetTester tester, Finder target) async {
    final gesture = await tester.startGesture(tester.getCenter(target));
    await gesture.moveBy(const Offset(-30, 0));
    await gesture.moveBy(const Offset(-60, 0));
    await tester.pump();
    expect(haptics, isEmpty, reason: '还没过半：起手与途中都不该震');

    await gesture.moveBy(const Offset(-120, 0));
    await tester.pump();
    expect(haptics, ['HapticFeedbackType.lightImpact'], reason: '手指还按着，过半那一刻就该震');

    await gesture.up();
    await tester.pump();
    expect(haptics, hasLength(1), reason: '松手提交不得再震一次');
  }

  testWidgets('MD 封面翻页：过半即震，松手不重复', (tester) async {
    final commits = <CoverSwitchIntent>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: CoverSwitchPager(
            side: 300,
            radius: 12,
            pages: const [SizedBox(), SizedBox(), SizedBox()],
            canGoPrevious: true,
            canGoNext: true,
            onCommit: commits.add,
          ),
        ),
      ),
    );
    await dragPastThenRelease(tester, find.byType(CoverSwitchPager));
    expect(commits, [CoverSwitchIntent.next]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('MD 封面翻页：到头翻不动时不震', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: CoverSwitchPager(
            side: 300,
            radius: 12,
            pages: const [SizedBox(), SizedBox(), SizedBox()],
            canGoPrevious: true,
            canGoNext: false,
            onCommit: (_) {},
          ),
        ),
      ),
    );
    await tester.drag(find.byType(CoverSwitchPager), const Offset(-250, 0));
    await tester.pumpAndSettle();
    expect(haptics, isEmpty);
  });

  testWidgets('AM 封面翻面：过半即震，松手不重复', (tester) async {
    final commits = <CoverSwitchIntent>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox.square(
            dimension: 300,
            child: CoverFlipCrossfade(
              version: 'a',
              fallbackFilePath: null,
              iconSize: 48,
              radius: 16,
              enabled: true,
              swipeEnabled: true,
              canGoPrevious: true,
              canGoNext: true,
              onSwipeCommit: commits.add,
              readinessProbe: (_, _, _) async => true,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await dragPastThenRelease(tester, find.byType(CoverFlipCrossfade));
    expect(commits, [CoverSwitchIntent.next]);
    await tester.pumpWidget(const SizedBox());
  });
}
