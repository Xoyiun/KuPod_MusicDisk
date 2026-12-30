import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/services/player_frame_driver.dart';
import 'package:kupod_musicdisk/widgets/player_seek_bar.dart';
import 'package:kupod_musicdisk/widgets/smooth_position.dart';
import 'package:material_ui/material_ui.dart';

const _total = Duration(seconds: 240);

void main() {
  int now = 0;
  setUp(() => now = 0);

  /// 逐拍推進，讓假時鐘跟著共享節拍走。
  Future<void> run(WidgetTester tester, int ms, [VoidCallback? each]) async {
    for (var t = 0; t < ms; t += 16) {
      now += 16;
      await tester.pump(const Duration(milliseconds: 16));
      each?.call();
    }
  }

  SmoothPosition playing(int positionMs) {
    final s = SmoothPosition(clockMs: () => now)
      ..report(Duration(milliseconds: positionMs))
      ..configure(total: _total, running: true);
    addTearDown(s.dispose);
    return s;
  }

  testWidgets('上報之間連續推進，每步不超過半個實體像素', (tester) async {
    final s = playing(30000);
    final steps = <int>[];
    var last = s.value.inMilliseconds;
    s.addListener(() {
      steps.add(s.value.inMilliseconds - last);
      last = s.value.inMilliseconds;
    });
    var reported = 30000;
    await run(tester, 2000, () {
      if (now % 208 == 0) {
        reported = 30000 + now;
        s.report(Duration(milliseconds: reported));
      }
    });
    expect(s.value.inMilliseconds, closeTo(32000, 80));
    expect(steps.every((d) => d >= 0), isTrue, reason: '不可回跳');
    // 1000px / 240s：半個像素 = 120ms
    expect(steps.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(120));
    s.configure(total: _total, running: false);
  });

  testWidgets('每次刷新走的距離等於該幀的間隔', (tester) async {
    final s = SmoothPosition(tolerance: _total)
      ..report(const Duration(seconds: 30))
      ..configure(total: _total, running: true);
    addTearDown(s.dispose);
    await tester.pump(const Duration(milliseconds: 8));
    for (var i = 0; i < 10; i++) {
      final before = s.value;
      await tester.pump(const Duration(milliseconds: 8));
      expect(s.value - before, const Duration(milliseconds: 8));
    }
    s.configure(total: _total, running: false);
  });

  testWidgets('抖動不回跳、跳轉立即對齊、拖動小幅後退也跟手', (tester) async {
    final s = playing(30000);
    await run(tester, 512);
    final shown = s.value;
    s.report(const Duration(milliseconds: 30300));
    expect(s.value, shown);
    s.report(const Duration(seconds: 10));
    expect(s.value, const Duration(seconds: 10));
    s.jumpTo(const Duration(milliseconds: 9800));
    expect(s.value, const Duration(milliseconds: 9800));
    s.configure(total: _total, running: false);
  });

  testWidgets('上報停住時最多超前容許值，暫停後停在上報值並解綁節拍', (tester) async {
    final s = playing(30000);
    await run(tester, 5000);
    expect(s.value.inMilliseconds, inInclusiveRange(30900, 31000));
    s.configure(total: _total, running: false);
    expect(s.value, const Duration(seconds: 30));
    expect(PlayerFrameDriver.instance.hasListeners, isFalse);
  });

  testWidgets('元件被其他頁面蓋住或移除時解綁節拍', (tester) async {
    Widget host(bool enabled) => MaterialApp(
      home: TickerMode(
        enabled: enabled,
        child: SmoothPositionBuilder(
          position: const Duration(seconds: 5),
          total: _total,
          playing: true,
          builder: (_, position, _) => Text('${position.inSeconds}'),
        ),
      ),
    );
    await tester.pumpWidget(host(true));
    expect(PlayerFrameDriver.instance.hasListeners, isTrue);
    await tester.pumpWidget(host(false));
    expect(PlayerFrameDriver.instance.hasListeners, isFalse);
    await tester.pumpWidget(host(true));
    expect(PlayerFrameDriver.instance.hasListeners, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(PlayerFrameDriver.instance.hasListeners, isFalse);
  });

  testWidgets('波浪末端落在真正的播放位置，不以 2px 為單位跳動', (tester) async {
    Future<double> endAt(int ms) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerSeekBar(
              key: ValueKey(ms),
              position: Duration(milliseconds: ms),
              duration: _total,
              isPlaying: true,
              md3Style: true,
              activeColor: Colors.blue,
              inactiveColor: Colors.grey,
              labelColor: Colors.black,
              debugClockMs: () => 0,
            ),
          ),
        ),
      );
      final box = tester.renderObject(
        find.descendant(
          of: find.byType(PlayerSeekBar),
          matching: find.byType(CustomPaint),
        ).first,
      );
      double? right;
      expect(
        box,
        paints
          ..something((method, args) {
            if (method != #drawPath) return false;
            right = (args.first as ui.Path).getBounds().right;
            return true;
          }),
      );
      return right!;
    }

    // 800px / 240s：120ms = 0.4px
    final ends = [
      for (var i = 0; i < 6; i++) await endAt(60000 + i * 120),
    ];
    for (var i = 1; i < ends.length; i++) {
      expect(ends[i] - ends[i - 1], closeTo(0.4, 0.05));
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('波浪左端固定在中線與軌道起點，不隨相位跳動', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PlayerSeekBar(
            position: Duration(seconds: 120),
            duration: _total,
            isPlaying: true,
            md3Style: true,
            activeColor: Colors.blue,
            inactiveColor: Colors.grey,
            labelColor: Colors.black,
          ),
        ),
      ),
    );
    final painted = find
        .descendant(
          of: find.byType(PlayerSeekBar),
          matching: find.byType(CustomPaint),
        )
        .first;
    final starts = <Offset>{};
    final middles = <double>{};
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (i < 10) continue; // 等波幅展開
      expect(
        tester.renderObject(painted),
        paints
          ..something((method, args) {
            if (method != #drawPath) return false;
            final metric = (args.first as ui.Path).computeMetrics().first;
            final stroke = (args[1] as Paint).strokeWidth;
            final start = metric.getTangentForOffset(0)!.position;
            starts.add(start);
            expect(start.dx, stroke / 2, reason: '圓頭左緣要落在 0');
            middles.add(metric.getTangentForOffset(100)!.position.dy);
            return true;
          }),
      );
    }
    expect(starts, hasLength(1));
    expect(middles.length, greaterThan(5), reason: '中段仍要起伏');
    await tester.pumpWidget(const SizedBox());
  });
}
