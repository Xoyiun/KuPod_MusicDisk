import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// 所有連續移動共用的節拍：每次螢幕刷新一拍（60Hz 即 60fps、120Hz 即 120fps）。
///
/// 回呼發生在該幀繪製之前，改動當幀就上屏。大家掛同一節拍，不會各自用計時器
/// 錯開產幀。
///
/// 省電的訂閱者用 `half: true`，幀率是刷新率的一半（120Hz → 60fps、90Hz → 45fps、
/// 60Hz → 30fps），會低於 30fps 時不減。所有訂閱者都減半時，中間那幀不會產生。
///
/// 首個訂閱者到來時開始要幀，最後一個離開時停止；App 退到背景／熄屏時一併停止，
/// 回到前景再按訂閱情況恢復。
class PlayerFrameDriver with WidgetsBindingObserver {
  PlayerFrameDriver._() {
    WidgetsBinding.instance.addObserver(this);
  }

  static final PlayerFrameDriver instance = PlayerFrameDriver._();

  /// 名義步進，只作為第一拍的 [delta]。實際間隔隨螢幕而定。
  static const Duration step = Duration(milliseconds: 16);

  /// 卡頓後單拍最多補這麼多，避免動畫一次跳一大截。
  static const Duration _maxDelta = Duration(milliseconds: 50);

  /// 減半後的間隔上限：比 1/30 秒略長，60Hz 的小誤差不會被當成低於 30fps。
  static const Duration _maxHalfInterval = Duration(milliseconds: 35);

  /// 距該訂閱者上一拍的實際時間，供回呼推進動畫。
  Duration get delta => _delta;
  Duration _delta = step;
  Duration? _lastFrame;

  /// 螢幕幀時鐘：只在每次刷新時前進該幀的間隔，兩幀之間讀到的都一樣。
  ///
  /// 用它計算的位置與畫面同步，不受回呼早晚幾毫秒影響。停止產幀時不走。
  Duration get clock => _clock;
  Duration _clock = Duration.zero;

  int? _frameCallbackId;

  /// 等著跳過一幀的計時器；只在所有訂閱者都減半時使用。
  Timer? _skipTimer;

  /// 訂閱者 → 是否減半。
  final Map<VoidCallback, bool> _listeners = <VoidCallback, bool>{};

  /// 減半的訂閱者自上一拍以來累計的時間。
  Duration _halfElapsed = Duration.zero;

  /// 下一拍輪到減半的訂閱者。
  bool _halfDue = true;

  /// App 是否处于「引擎不产帧」的生命周期（后台 / 熄屏）。
  ///
  /// 闸门放在驱动侧而非各订阅方：一处停表即覆盖全部订阅者，订阅方不必各自
  /// 再记一份生命周期状态（对照 [FlowingBackground] 里那份是历史实现）。
  ///
  /// md3 fork 口径：inactive（可见但无焦点——车机投屏、浮窗、通知栏下拉）
  /// 时引擎**照常合成帧**，不算挂起；否则投屏/浮窗场景下频谱与封面全部
  /// 冻结（与 MusicHapticsService 的前端口径对齐）。
  bool _suspended = false;

  /// 是否已有订阅者（诊断用）。
  bool get hasListeners => _listeners.isNotEmpty;

  /// 当前是否真的在产帧：挂起或无订阅者时为 false（诊断与测试用）。
  bool get isRunning => _frameCallbackId != null || _skipTimer != null;

  /// 订阅共享节拍。[half] = 省電，幀率減半（見類別說明）。
  void addListener(VoidCallback listener, {bool half = false}) {
    if (_listeners.containsKey(listener)) return;
    _listeners[listener] = half;
    // 正在跳過一幀時來了滿幀的訂閱者，不必等計時器。
    if (!half) _endSkip();
    _syncSchedule();
  }

  /// 讓減半的訂閱者下一幀就推進：畫面內容剛換，跳過會多停一幀舊的。
  void expedite() {
    _halfDue = true;
    _endSkip();
  }

  void _endSkip() {
    if (_skipTimer == null) return;
    _skipTimer!.cancel();
    _skipTimer = null;
    _requestFrame();
  }

  /// 取消订阅；最后一个订阅者离开时停止要帧。
  void removeListener(VoidCallback listener) {
    if (_listeners.remove(listener) == null) return;
    _syncSchedule();
  }

  /// 要帧的唯一收口：有订阅者且未被生命周期挂起时才跑。
  void _syncSchedule() {
    if (_listeners.isNotEmpty && !_suspended) {
      if (!isRunning) _scheduleNext();
    } else {
      final int? id = _frameCallbackId;
      if (id != null) SchedulerBinding.instance.cancelFrameCallbackWithId(id);
      _frameCallbackId = null;
      _skipTimer?.cancel();
      _skipTimer = null;
      _halfElapsed = Duration.zero;
      _halfDue = true;
      _lastFrame = null;
      _delta = step;
    }
  }

  /// 剛輪完減半的一拍、而且沒有滿幀的訂閱者：等下一幀過了再要幀，真的少產一幀。
  void _scheduleNext() {
    if (!_halfDue && !_listeners.containsValue(false)) {
      // 落在第一、二次刷新之間：太早會趕上該跳過的那幀，太晚會錯過下一幀。
      _skipTimer = Timer(_refreshPeriod * 1.4, () {
        _halfDue = true;
        _endSkip();
      });
      return;
    }
    _requestFrame();
  }

  Duration get _refreshPeriod {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final double hz = views.isEmpty ? 60 : views.first.display.refreshRate;
    return Duration(microseconds: (1e6 / (hz > 0 ? hz : 60)).round());
  }

  /// 減半後仍不低於 30fps。
  bool get _canHalve => _refreshPeriod * 2 <= _maxHalfInterval;

  void _requestFrame() {
    _frameCallbackId = SchedulerBinding.instance.scheduleFrameCallback(
      _onFrame,
    );
  }

  /// 停表而非在 [_onFrame] 里早退：后台不该留着待执行的要帧
  /// 请求（§10.4.3）。
  ///
  /// 恢复后不重置任何订阅方的时间基线：挂起期间订阅关系不变，
  /// 用真实帧间隔推进的订阅方（如 SpectrumArtwork 的包络）自行钳制 dt。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // md3 fork：只有引擎真正不产帧的状态才挂起（后台/熄屏）。inactive 下引擎
    // 仍合成帧，停表会让车机投屏等场景频谱/封面冻结。
    final bool suspended = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (suspended == _suspended) return;
    _suspended = suspended;
    _syncSchedule();
  }

  void _onFrame(Duration timestamp) {
    _frameCallbackId = null;
    final Duration? last = _lastFrame;
    _lastFrame = timestamp;
    if (last == null) {
      _clock += step;
    } else {
      final Duration elapsed = timestamp - last;
      if (!elapsed.isNegative) _clock += elapsed;
      _delta = elapsed.isNegative
          ? Duration.zero
          : (elapsed > _maxDelta ? _maxDelta : elapsed);
    }
    _halfElapsed += _delta;
    final Duration fullDelta = _delta;
    final Duration halfDelta = _halfElapsed;
    final bool runHalf = _halfDue;
    if (runHalf) _halfElapsed = Duration.zero;
    _halfDue = !runHalf || !_canHalve;
    // 先排下一拍再通知：回呼裡的耗時不會拖慢節拍，全部退訂時也會把它取消。
    _scheduleNext();
    // 拷贝快照：回调内可能增删订阅（如收敛停帧）
    for (final entry in Map<VoidCallback, bool>.of(_listeners).entries) {
      if (entry.value && !runHalf) continue;
      // 同一拍较早的回调可能销毁另一个订阅者；跳过已移除项，避免对已卸载
      // Widget 再触发一次 setState。
      if (!_listeners.containsKey(entry.key)) continue;
      _delta = entry.value ? halfDelta : fullDelta;
      entry.key();
    }
    if (_listeners.isNotEmpty) _delta = fullDelta;
  }
}

/// 省電模式（歌詞、進度條）的預設：超過 90Hz 的手機開啟，其他關閉。
///
/// 取不到刷新率（測試環境、早期啟動）與桌面端都視為關閉。
bool defaultHalfFrameRate() {
  if (defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    return false;
  }
  return PlatformDispatcher.instance.displays.any(
    (display) => display.refreshRate.isFinite && display.refreshRate > 90,
  );
}
