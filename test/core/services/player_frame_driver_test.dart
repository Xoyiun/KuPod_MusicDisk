import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/services/player_frame_driver.dart';

void main() {
  // 驱动挂在 WidgetsBinding 上收口生命周期（后台停表），
  // 未经初始化的绑定下构造单例会抛错。
  TestWidgetsFlutterBinding.ensureInitialized();

  test('同一帧中被其他回调移除的订阅者不会再收到回调', () async {
    final driver = PlayerFrameDriver.instance;
    var removedCallbackCount = 0;
    void removeLater() => removedCallbackCount++;
    void remover() => driver.removeListener(removeLater);

    driver.addListener(remover);
    driver.addListener(removeLater);
    try {
      await Future<void>.delayed(PlayerFrameDriver.step * 2);
      expect(removedCallbackCount, 0);
    } finally {
      driver.removeListener(remover);
      driver.removeListener(removeLater);
    }
  });

  testWidgets('退后台停表、回前台恢复，且挂起不改订阅关系', (tester) async {
    final driver = PlayerFrameDriver.instance;
    void noop() {}
    try {
      driver.addListener(noop);
      expect(driver.isRunning, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(driver.isRunning, isFalse, reason: '后台不得保留 16ms 定时器（纯功耗）');
      expect(driver.hasListeners, isTrue, reason: '挂起只停表，不动订阅关系');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(driver.isRunning, isTrue, reason: '回前台且仍有订阅者时必须恢复产帧');
    } finally {
      driver.removeListener(noop);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
  });

  testWidgets('inactive 可见失焦时仍保持帧驱动运行', (tester) async {
    final driver = PlayerFrameDriver.instance;
    void noop() {}
    try {
      driver.addListener(noop);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(driver.isRunning, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(driver.isRunning, isFalse);
    } finally {
      driver.removeListener(noop);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
  });

  testWidgets('挂起期间订阅清空，回前台后不得空转', (tester) async {
    final driver = PlayerFrameDriver.instance;
    void noop() {}
    try {
      driver.addListener(noop);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      driver.removeListener(noop);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(driver.hasListeners, isFalse);
      expect(driver.isRunning, isFalse, reason: '无订阅者时不得重启定时器');
    } finally {
      driver.removeListener(noop);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
  });

  testWidgets('每拍在幀內回呼並給出實際間隔，卡頓時有上限', (tester) async {
    final driver = PlayerFrameDriver.instance;
    final deltas = <Duration>[];
    void onTick() => deltas.add(driver.delta);
    driver.addListener(onTick);
    try {
      const frame = Duration(microseconds: 8333);
      for (var i = 0; i < 5; i++) {
        await tester.pump(frame);
      }
      expect(deltas, hasLength(5), reason: '每次螢幕刷新一拍，不限 60fps');
      expect(deltas.skip(1), everyElement(frame));
      await tester.pump(const Duration(milliseconds: 500));
      expect(deltas.last, const Duration(milliseconds: 50));
    } finally {
      driver.removeListener(onTick);
    }
    expect(driver.isRunning, isFalse);
  });

  /// 在 [hz] 螢幕上跑一秒，回傳（減半訂閱者推進次數、實際產生的幀數）。
  Future<(int, int)> runHalf(
    WidgetTester tester,
    double hz, {
    bool withFull = false,
  }) async {
    tester.view.display.refreshRate = hz;
    addTearDown(tester.view.display.resetRefreshRate);
    final driver = PlayerFrameDriver.instance;
    var beats = 0;
    var frames = 0;
    void half() => beats++;
    void full() {}
    driver.addListener(half, half: true);
    if (withFull) driver.addListener(full);
    try {
      for (var i = 0; i < hz.round(); i++) {
        // 只有真的要了幀，引擎才會產生這一幀。
        final period = Duration(microseconds: (1e6 / hz).round());
        await tester.binding.delayed(period);
        if (!tester.binding.hasScheduledFrame) continue;
        frames++;
        await tester.pump();
      }
    } finally {
      driver.removeListener(half);
      driver.removeListener(full);
    }
    return (beats, frames);
  }

  testWidgets('省電：刷新率除以 2、最低 30fps，跳過的那幀不會產生', (tester) async {
    for (final (hz, fps) in [
      (144.0, 72),
      (120.0, 60),
      (90.0, 45),
      (60.0, 30),
      (48.0, 48),
    ]) {
      expect(await runHalf(tester, hz), (fps, fps), reason: '$hz Hz');
    }
  });

  testWidgets('同時有滿幀訂閱者時，省電的仍只推進一半', (tester) async {
    expect(await runHalf(tester, 120, withFull: true), (60, 120));
  });

  testWidgets('expedite 讓省電訂閱者下一幀就推進', (tester) async {
    final driver = PlayerFrameDriver.instance;
    var beats = 0;
    void half() => beats++;
    driver.addListener(half, half: true);
    try {
      await tester.pump(const Duration(milliseconds: 16));
      expect(beats, 1);
      driver.expedite();
      await tester.pump(const Duration(milliseconds: 1));
      expect(beats, 2);
    } finally {
      driver.removeListener(half);
    }
  });

  testWidgets('幀時鐘每次刷新前進一個幀間隔，停止產幀時不走', (tester) async {
    const frame = Duration(microseconds: 8333);
    final driver = PlayerFrameDriver.instance;
    void noop() {}
    driver.addListener(noop);
    try {
      await tester.pump(frame);
      for (var i = 0; i < 5; i++) {
        final before = driver.clock;
        await tester.pump(frame);
        expect(driver.clock - before, frame);
      }
      // 長卡頓不截斷，播放位置才不會落後。
      final before = driver.clock;
      await tester.pump(const Duration(milliseconds: 500));
      expect(driver.clock - before, const Duration(milliseconds: 500));
    } finally {
      driver.removeListener(noop);
    }
    final stopped = driver.clock;
    await tester.pump(const Duration(seconds: 1));
    expect(driver.clock, stopped);
  });
}
