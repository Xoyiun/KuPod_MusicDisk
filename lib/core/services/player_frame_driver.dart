import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// 所有連續移動共用的節拍：每次螢幕刷新一拍（60Hz 即 60fps、120Hz 即 120fps）。
///
/// 回呼發生在該幀繪製之前，改動當幀就上屏。大家掛同一節拍，不會各自用計時器
/// 錯開產幀。需要較低幀率的訂閱者（歌詞省電模式用 [HalfFrameRate]、流光背景）累計 [delta] 自行分頻。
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

  /// 距上一拍的實際時間，供回呼推進動畫。
  Duration get delta => _delta;
  Duration _delta = step;
  Duration? _lastFrame;

  int? _frameCallbackId;
  final List<VoidCallback> _listeners = <VoidCallback>[];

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
  bool get isRunning => _frameCallbackId != null;

  /// 订阅共享节拍。
  void addListener(VoidCallback listener) {
    if (_listeners.contains(listener)) return;
    _listeners.add(listener);
    _syncSchedule();
  }

  /// 取消订阅；最后一个订阅者离开时停止要帧。
  void removeListener(VoidCallback listener) {
    if (!_listeners.remove(listener)) return;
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
      _lastFrame = null;
      _delta = step;
    }
  }

  void _scheduleNext() {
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
    if (last != null) {
      final Duration elapsed = timestamp - last;
      _delta = elapsed.isNegative
          ? Duration.zero
          : (elapsed > _maxDelta ? _maxDelta : elapsed);
    }
    // 先排下一拍再通知：回呼裡的耗時不會拖慢節拍，全部退訂時也會把它取消。
    _scheduleNext();
    // 拷贝快照：回调内可能增删订阅（如收敛停帧）
    final List<VoidCallback> snapshot = List<VoidCallback>.of(_listeners);
    for (final VoidCallback cb in snapshot) {
      // 同一拍较早的回调可能销毁另一个订阅者；跳过已移除项，避免对已卸载
      // Widget 再触发一次 setState。
      if (_listeners.contains(cb)) cb();
    }
  }
}

/// 把螢幕刷新率除以 2（120Hz → 60fps、90Hz → 45fps、60Hz → 30fps），最低 30fps。
class HalfFrameRate {
  /// 兩拍間隔的上限：比 1/30 秒略長，60Hz 的小誤差不會被當成低於 30fps。
  static const Duration _maxInterval = Duration(milliseconds: 35);

  Duration _held = Duration.zero;

  /// 每拍呼叫一次。這拍該推進時回傳累計的時間，該跳過時回傳 null。
  ///
  /// [force] = 這拍不能跳過（畫面內容剛換，跳過會多停一幀舊的）。
  Duration? advance(Duration delta, {bool force = false}) {
    if (!force && _held == Duration.zero && delta * 2 <= _maxInterval) {
      _held = delta;
      return null;
    }
    final Duration elapsed = _held + delta;
    _held = Duration.zero;
    return elapsed;
  }
}
