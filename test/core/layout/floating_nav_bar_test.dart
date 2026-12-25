import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/layout/floating_nav_bar.dart';
import 'package:material_ui/material_ui.dart';

const _labels = ['发现', '收藏', '启动台', '音乐库', '我的', '搜索', '封面流'];

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required NavigationDestinationLabelBehavior behavior,
    double width = 360,
    int count = 5,
    int selected = 1,
    ValueChanged<int>? onSelected,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        navigationBarTheme: NavigationBarThemeData(labelBehavior: behavior),
      ),
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: FloatingNavBar(
            destinations: [
              for (final label in _labels.take(count))
                NavigationDestination(
                  icon: const Icon(Icons.circle),
                  label: label,
                ),
            ],
            selectedIndex: selected,
            onSelected: onSelected ?? (_) {},
          ),
        ),
      ),
    ),
  );

  Rect container(WidgetTester tester) => tester.getRect(
    find
        .descendant(
          of: find.byType(FloatingNavBar),
          matching: find.byType(Material),
        )
        .first,
  );

  testWidgets('不顯示文字：容器依內容收緊、置中', (tester) async {
    await pump(tester, behavior: NavigationDestinationLabelBehavior.alwaysHide);
    final rect = container(tester);
    // 8 + 4×48 + 56 + 4×4 + 8
    expect(rect.size, const Size(280, 64));
    expect(rect.center.dx, 180);
    expect(find.text('收藏'), findsNothing);
    // 選中項的圖示在膠囊正中央：8 + 48 + 4 + 56/2。
    expect(
      tester.getCenter(find.byIcon(Icons.circle).at(1)).dx,
      closeTo(rect.left + 88, 0.5),
    );
  });

  testWidgets('只顯示目前頁：文字在圖示旁邊，切換後換到新的一頁', (tester) async {
    const behavior = NavigationDestinationLabelBehavior.onlyShowSelected;
    await pump(tester, behavior: behavior);
    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('发现'), findsNothing);
    expect(
      tester.getCenter(find.text('收藏')).dy,
      closeTo(tester.getCenter(find.byIcon(Icons.circle).at(1)).dy, 1),
    );
    await pump(tester, behavior: behavior, selected: 3);
    await tester.pumpAndSettle();
    expect(find.text('收藏'), findsNothing);
    expect(find.text('音乐库'), findsOneWidget);
  });

  for (final behavior in NavigationDestinationLabelBehavior.values) {
    testWidgets('各種寬度與項目數都放得下，且每項都點得到 $behavior', (tester) async {
      for (final width in [320.0, 360.0, 412.0, 600.0]) {
        for (int count = 2; count <= 7; count++) {
          final tapped = <int>[];
          await pump(
            tester,
            behavior: behavior,
            width: width,
            count: count,
            onSelected: tapped.add,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$width × $count');
          expect(container(tester).left, greaterThanOrEqualTo(15.99));
          for (int i = 0; i < count; i++) {
            await tester.tapAt(
              tester.getCenter(find.byIcon(Icons.circle).at(i)),
            );
          }
          expect(tapped, List.generate(count, (i) => i));
        }
      }
    });
  }

  testWidgets('讀屏能讀到名稱與選中狀態', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, behavior: NavigationDestinationLabelBehavior.alwaysHide);
    expect(
      tester.getSemantics(find.bySemanticsLabel('收藏')),
      isSemantics(label: '收藏', isButton: true, isSelected: true, hasTapAction: true),
    );
    handle.dispose();
  });
}
