import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/services/player_frame_driver.dart';

/// 播放位置的平滑推算：上報之間按螢幕幀時鐘推進，避免進度條隨上報一格一格跳。
///
/// - 只在播放且可見時掛 [PlayerFrameDriver] 共享節拍（跟隨螢幕刷新率），暫停即停在上報值；
/// - 上報值比畫面稍舊時（抖動、整秒取整）不回跳；差距超過 [tolerance] 視為跳轉或
///   切歌，立即對齊；
/// - 上報停住時（緩衝）最多超前 [tolerance]，之後原地等上報追上。
class SmoothPosition extends ValueNotifier<Duration> {
  SmoothPosition({
    this.source,
    this.tolerance = const Duration(seconds: 1),
    this.clockMs,
  }) : super(Duration.zero);

  /// 可選的位置來源，每拍讀一次；沒有時由宿主呼叫 [report]。
  final Duration Function()? source;
  final Duration tolerance;

  /// 測試用的毫秒時鐘；正式執行時用 [PlayerFrameDriver.clock]。
  final int Function()? clockMs;

  int _totalMs = 0;
  double _speed = 1;
  bool _running = false;
  int _reportedMs = 0;
  double _baseMs = 0;
  double _baseAt = 0;

  double get _now =>
      clockMs?.call().toDouble() ??
      PlayerFrameDriver.instance.clock.inMicroseconds / 1000;

  /// 更新播放狀態，可重複呼叫。[running] = 播放中且畫面可見。
  void configure({
    required Duration total,
    required bool running,
    double speed = 1,
  }) {
    if (_running) _rebase(_predict(_now));
    _totalMs = total.inMilliseconds;
    _speed = speed;
    if (running != _running) {
      _running = running;
      if (running) {
        _rebase(_reportedMs.toDouble());
        PlayerFrameDriver.instance.addListener(_onTick);
      } else {
        PlayerFrameDriver.instance.removeListener(_onTick);
      }
    }
    final Duration Function()? read = source;
    if (read != null) report(read());
    if (!_running) _show(_reportedMs.toDouble());
  }

  /// 收到新的播放位置。
  void report(Duration position) {
    _reportedMs = position.inMilliseconds;
    final double shown = _running ? _predict(_now) : _reportedMs.toDouble();
    final double ahead = shown - _reportedMs;
    if (_running && ahead > 0 && ahead <= tolerance.inMilliseconds) {
      _rebase(shown);
      return;
    }
    _rebase(_reportedMs.toDouble());
    _show(_reportedMs.toDouble());
  }

  /// 使用者拖動：畫面立即跟到落點，不套用防回跳。
  void jumpTo(Duration position) {
    _reportedMs = position.inMilliseconds;
    _rebase(_reportedMs.toDouble());
    _show(_reportedMs.toDouble());
  }

  void _rebase(double ms) {
    _baseMs = ms;
    _baseAt = _now;
  }

  double _predict(double now) {
    final double next = _baseMs + math.max(0.0, now - _baseAt) * _speed;
    // 已經顯示出去的位置不往回收，只是不再往前走。
    final double limit = math.max(
      _baseMs,
      (_reportedMs + tolerance.inMilliseconds).toDouble(),
    );
    final double capped = math.min(next, limit);
    return _totalMs > 0 ? math.min(capped, _totalMs.toDouble()) : capped;
  }

  void _onTick() {
    final Duration? read = source?.call();
    if (read != null && read.inMilliseconds != _reportedMs) report(read);
    _show(_predict(_now));
  }

  void _show(double ms) => value = Duration(milliseconds: ms.round());

  @override
  void dispose() {
    PlayerFrameDriver.instance.removeListener(_onTick);
    super.dispose();
  }
}

/// 把 [position] 平滑推算後交給 [builder]，供 Slider 一類的播放條使用。
///
/// builder 的 `jumpTo` 要在使用者拖動時呼叫，滑塊才會貼著手指走。
class SmoothPositionBuilder extends StatefulWidget {
  const SmoothPositionBuilder({
    super.key,
    required this.position,
    required this.total,
    required this.playing,
    required this.builder,
    this.speed = 1,
    this.tolerance = const Duration(seconds: 1),
    this.debugClockMs,
  });

  final Duration position;
  final Duration total;
  final bool playing;
  final double speed;
  final Duration tolerance;
  final Widget Function(
    BuildContext context,
    Duration position,
    ValueChanged<Duration> jumpTo,
  )
  builder;

  @visibleForTesting
  final int Function()? debugClockMs;

  @override
  State<SmoothPositionBuilder> createState() => _SmoothPositionBuilderState();
}

class _SmoothPositionBuilderState extends State<SmoothPositionBuilder> {
  late final SmoothPosition _smooth = SmoothPosition(
    tolerance: widget.tolerance,
    clockMs: widget.debugClockMs,
  )..report(widget.position);

  void _configure() {
    _smooth.configure(
      total: widget.total,
      speed: widget.speed,
      // 共享節拍不受 TickerMode 約束，被其他頁面蓋住時要自己停。
      running:
          widget.playing &&
          widget.total > Duration.zero &&
          TickerMode.valuesOf(context).enabled,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _configure();
  }

  @override
  void didUpdateWidget(SmoothPositionBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position) _smooth.report(widget.position);
    _configure();
  }

  @override
  void dispose() {
    _smooth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Duration>(
    valueListenable: _smooth,
    builder: (context, position, _) =>
        widget.builder(context, position, _smooth.jumpTo),
  );
}
