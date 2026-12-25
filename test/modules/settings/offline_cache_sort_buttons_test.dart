import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/modules/settings/widgets/offline_cache_songs_sheet.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';

/// 排序按鈕要能切換，且按住時有彈性變寬的回饋（相連款按鈕組沒有此互動）。
void main() {
  testWidgets('管理離線歌曲：排序按鈕按住會變寬，放開後切換', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // 載入中的指示動畫不會停，不能用 pumpAndSettle。
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => OfflineCacheSongsSheet.show(context),
              child: const Text('開啟'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('開啟'));
    await settle();

    final recent = find.text('最近播放').hitTestable();
    final button = find.ancestor(
      of: recent,
      matching: find.byType(M3EToggleButton),
    );
    final idleWidth = tester.getSize(button).width;

    final gesture = await tester.startGesture(tester.getCenter(recent));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(button).width, greaterThan(idleWidth + 2));

    await gesture.up();
    await settle();
    expect(
      tester
          .widget<M3EToggleButtonGroup>(find.byType(M3EToggleButtonGroup))
          .selectedIndex,
      1,
    );
    expect(tester.takeException(), isNull);
  });
}
