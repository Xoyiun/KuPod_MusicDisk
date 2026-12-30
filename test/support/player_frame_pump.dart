import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/services/player_frame_driver.dart';

extension PlayerFramePump on WidgetTester {
  /// 等到除了共享節拍以外的動畫都結束。
  ///
  /// 播放中 [PlayerFrameDriver] 每次螢幕刷新都要一幀，`pumpAndSettle` 永遠等不到
  /// 「沒有下一幀」。
  Future<void> pumpUntilOnlyPlayerFrames([
    Duration step = const Duration(milliseconds: 100),
  ]) async {
    const int maxPumps = 6000;
    for (var i = 0; i < maxPumps; i++) {
      await pump(step);
      if (!PlayerFrameDriver.instance.isRunning) {
        if (!binding.hasScheduledFrame) return;
      } else if (binding.transientCallbackCount <= 1) {
        // 剩下的那一個就是共享節拍自己。
        return;
      }
    }
    fail('動畫一直沒有結束');
  }

  /// 以 60Hz 逐幀推進 [duration]，讓共享節拍像真機一樣每幀一拍。
  Future<void> pumpPlayerFrames(Duration duration) async {
    const Duration frame = Duration(microseconds: 16667);
    for (var t = Duration.zero; t < duration; t += frame) {
      await pump(frame);
    }
  }
}
