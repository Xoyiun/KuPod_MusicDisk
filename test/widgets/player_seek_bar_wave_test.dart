/// 进度条共享节拍订阅的帧率约定回归测试（AGENTS.md §10）
///
/// 进度与波浪共用 PlayerFrameDriver 的同一个订阅：
/// 1. md3Style + 播放中 → 订阅共享 60fps 节拍
/// 2. 暂停后波幅 550ms 收敛完成 → 必须解绑（不留空转帧提交）
/// 3. AM 皮肤播放中也订阅（只推进度，不起波），暂停即解绑
/// 4. 回退开关只关波浪，进度仍走共享节拍；暂停后解绑
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/core/services/player_frame_driver.dart';
import 'package:kupod_musicdisk/widgets/player_seek_bar.dart';

PlayerSeekBar _bar({
  required bool isPlaying,
  bool md3Style = true,
  bool waveEnabled = true,
}) => PlayerSeekBar(
  position: const Duration(seconds: 30),
  duration: const Duration(seconds: 100),
  isPlaying: isPlaying,
  md3Style: md3Style,
  waveEnabled: waveEnabled,
  activeColor: Colors.blue,
  inactiveColor: Colors.grey,
  labelColor: Colors.black,
);

Widget _harness(PlayerSeekBar bar) =>
    MaterialApp(home: Scaffold(body: bar));

void main() {
  testWidgets('md3 皮肤播放中订阅共享节拍，暂停收敛后解绑', (tester) async {
    await tester.pumpWidget(_harness(_bar(isPlaying: true)));
    expect(
      PlayerFrameDriver.instance.hasListeners,
      isTrue,
      reason: '播放中波浪相位与进度应挂到共享 60fps 节拍上',
    );

    await tester.pumpWidget(_harness(_bar(isPlaying: false)));
    // 等波幅 550ms 收敛动画走完再断言解绑（§10.4：停帧条件覆盖动画收敛）
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      PlayerFrameDriver.instance.hasListeners,
      isFalse,
      reason: '波形压平后必须解绑，不可持续产帧',
    );
  });

  testWidgets('AM 皮肤播放中订阅共享节拍推进进度，暂停即解绑', (tester) async {
    await tester.pumpWidget(_harness(_bar(isPlaying: true, md3Style: false)));
    expect(
      PlayerFrameDriver.instance.hasListeners,
      isTrue,
      reason: 'AM 皮肤不起波，但进度自驱动同样走共享节拍',
    );

    await tester.pumpWidget(_harness(_bar(isPlaying: false, md3Style: false)));
    await tester.pump(const Duration(milliseconds: 600));
    expect(PlayerFrameDriver.instance.hasListeners, isFalse);
  });

  testWidgets('回退开关关闭只停波浪，播放中进度仍走共享节拍；暂停后解绑', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(_bar(isPlaying: true, waveEnabled: false)),
    );
    expect(
      PlayerFrameDriver.instance.hasListeners,
      isTrue,
      reason: '关波浪不是回退到 2fps Timer：进度照常挂共享节拍',
    );

    await tester.pumpWidget(
      _harness(_bar(isPlaying: false, waveEnabled: false)),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(PlayerFrameDriver.instance.hasListeners, isFalse);
  });

  testWidgets('播放中关闭回退开关：进度继续绑定共享节拍，暂停后才解绑', (
    tester,
  ) async {
    await tester.pumpWidget(_harness(_bar(isPlaying: true)));
    expect(PlayerFrameDriver.instance.hasListeners, isTrue);

    await tester.pumpWidget(
      _harness(_bar(isPlaying: true, waveEnabled: false)),
    );
    // 波幅 550ms 收敛完成后波浪停拍，但进度仍在跑 → 共享订阅必须保留
    await tester.pump(const Duration(milliseconds: 600));
    expect(PlayerFrameDriver.instance.hasListeners, isTrue);

    await tester.pumpWidget(
      _harness(_bar(isPlaying: false, waveEnabled: false)),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(PlayerFrameDriver.instance.hasListeners, isFalse);
  });

  testWidgets('播放中重新打开回退开关：共享节拍保持订阅，暂停后解绑', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(_bar(isPlaying: true, waveEnabled: false)),
    );
    expect(PlayerFrameDriver.instance.hasListeners, isTrue);

    await tester.pumpWidget(_harness(_bar(isPlaying: true)));
    expect(PlayerFrameDriver.instance.hasListeners, isTrue);

    await tester.pumpWidget(_harness(_bar(isPlaying: false)));
    await tester.pump(const Duration(milliseconds: 600));
    expect(PlayerFrameDriver.instance.hasListeners, isFalse);
  });

  testWidgets('暂停压平与恢复起波时，画面不会突然变一次', (tester) async {
    tester.view.physicalSize = const Size(360, 80);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    // 播放点落在高潮区间内：已播那侧有渐隐拖尾，最容易在切换时露馅。
    Widget app(bool playing, int positionMs) => _harnessKeyed(
      key,
      PlayerSeekBar(
        position: Duration(milliseconds: positionMs),
        duration: const Duration(seconds: 200),
        isPlaying: playing,
        md3Style: true,
        activeColor: Colors.blue,
        inactiveColor: Colors.grey,
        labelColor: Colors.black,
        climaxStart: 70,
        climaxEnd: 110,
      ),
    );
    Uint8List? previous;
    // 推进 [count] 帧，返回每一帧与上一帧的像素差总和。
    Future<List<int>> diffs(int count) async {
      final result = <int>[];
      for (var i = 0; i < count; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          image.dispose();
          final bytes = data!.buffer.asUint8List();
          final last = previous;
          if (last != null) {
            var sum = 0;
            for (var j = 0; j < bytes.length; j++) {
              sum += (bytes[j] - last[j]).abs();
            }
            result.add(sum);
          }
          previous = bytes;
        });
      }
      return result;
    }

    await tester.pumpWidget(app(true, 80000));
    await tester.pump(const Duration(seconds: 1));
    final playing = (await diffs(20)).reduce((a, b) => a > b ? a : b);

    // 暂停时上报的是当下位置：节拍首帧只算 16ms，再加 20 帧 × 16ms
    await tester.pumpWidget(app(false, 80336));
    final pausing = (await diffs(45)).where((d) => d > 0).toList();
    expect(pausing.last, lessThan(playing * 0.5), reason: '最后一帧应平顺落定');
    expect(pausing.every((d) => d < playing * 1.5), isTrue, reason: '$pausing');

    await tester.pumpWidget(app(true, 80336));
    final resuming = await diffs(45);
    expect(
      resuming.firstWhere((d) => d > 0),
      lessThan(playing * 0.5),
      reason: '第一帧应平顺起波',
    );
    expect(
      resuming.every((d) => d < playing * 1.5),
      isTrue,
      reason: '$resuming',
    );
    await tester.pumpWidget(const SizedBox());
  });
}

Widget _harnessKeyed(GlobalKey key, PlayerSeekBar bar) => MaterialApp(
  home: RepaintBoundary(key: key, child: Scaffold(body: bar)),
);
