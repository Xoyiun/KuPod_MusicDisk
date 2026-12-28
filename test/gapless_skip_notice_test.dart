import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/services/gapless_skip_notice.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.kupod.musicdisk/task');
  final shown = <Object?>[];

  setUp(() {
    shown.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'showToast') shown.add(call.arguments);
      return null;
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  test('秒数四舍五入到一位小数，太短不显示', () {
    expect(formatGaplessSkipNotice(Duration.zero), '');
    expect(formatGaplessSkipNotice(const Duration(milliseconds: 49)), '');
    expect(formatGaplessSkipNotice(const Duration(milliseconds: 50)), '跳过 0.1 秒');
    expect(
      formatGaplessSkipNotice(const Duration(milliseconds: 1260)),
      '跳过 1.3 秒',
    );
  });

  test('前台用系统提示，后台不打扰', () async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    showGaplessSkipNotice(const Duration(seconds: 2));
    showGaplessSkipNotice(Duration.zero);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    showGaplessSkipNotice(const Duration(seconds: 3));
    await pumpEventQueue();
    expect(shown, [
      {'message': '跳过 2.0 秒'},
    ]);
  });
}
