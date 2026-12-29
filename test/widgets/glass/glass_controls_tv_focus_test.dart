// 電視開液態玻璃時，自繪玻璃控件要能被遙控器選到並以 OK 觸發。
import 'package:dpad/dpad.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/build_flags.dart';
import 'package:kupod_musicdisk/core/glass/glass_mode.dart';
import 'package:kupod_musicdisk/widgets/glass/glass_controls.dart';
import 'package:kupod_musicdisk/widgets/glass/glass_tab_bar.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUp(() {
    debugIsTvDevice = true;
    kLiquidGlassEnabled.value = true;
  });
  tearDown(() {
    debugIsTvDevice = false;
    kLiquidGlassEnabled.value = false;
  });

  testWidgets('玻璃圖示鈕、開關列、頁籤都能用遙控器操作', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: Dpad.wrap(),
        home: Scaffold(
          body: Column(
            children: [
              DpadFocusable(
                autofocus: true,
                child: const SizedBox(width: 100, height: 40),
              ),
              AppIconButton(
                icon: const Icon(Icons.search),
                onPressed: () => log.add('icon'),
              ),
              AppSwitchTile(
                title: const Text('開關'),
                value: false,
                onChanged: (v) => log.add('switch $v'),
              ),
              GlassTabBar(
                labels: const ['單曲', '歌單'],
                selectedIndex: 0,
                onSelect: (i) => log.add('tab $i'),
                materialBuilder: () => const SizedBox(),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 500));
    }

    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.select);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.select);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.select);
    expect(log, ['icon', 'switch true', 'tab 1']);
    expect(tester.takeException(), isNull);
  });
}
