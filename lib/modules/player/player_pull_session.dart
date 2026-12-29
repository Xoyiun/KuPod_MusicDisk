import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../core/layout/display_space.dart';
import '../../core/theme/motion_constants.dart';
import '../../core/utils/app_haptics.dart';
import '../../core/utils/swipe_trigger_haptic.dart';
import 'full_player_route.dart';
import 'player_morph_scene.dart';

/// 從懸浮播放器上拉展開播放頁的一次手勢。
///
/// 手勢、回彈與交接都由這裡持有，而不是播放器元件：展開面板畫在 Navigator 之上，
/// 拖曳途中播放器被移除（換頁、轉向、沒有歌曲）時面板還在，得有人把它收掉。
/// 因此按下後直接向 [PointerRouter] 訂閱該手指，元件消失也收得到放開事件。
///
/// 手勢期間絕不 push 路由（會切斷事件流），跟手畫面由 `PlayerDragOverlay` 負責；
/// 放開後再 push，並讓路由從當前進度續展開。
class PlayerPullSession {
  PlayerPullSession._({
    required this.pointer,
    required this.navigator,
    required this.isOwnerAlive,
    required this.canActivate,
    required this.onActivated,
    required this.scene,
    required this.reduceMotion,
    required Offset down,
    required Duration timeStamp,
  }) : _down = down,
       _lastY = down.dy,
       _lastTime = timeStamp;

  static PlayerPullSession? _current;
  static final _PullSettle _settle = _PullSettle();

  /// 開始追蹤一根手指。已在追蹤其他手指時回傳 null。
  ///
  /// 這裡不中止進行中的回彈：只是點一下不會接管面板，停掉回彈就沒有人再推進它。
  static PlayerPullSession? start(
    BuildContext context,
    PointerDownEvent event, {
    required PlayerMorphScene scene,
    required bool reduceMotion,
    required bool Function() isOwnerAlive,
    required bool Function() canActivate,
    required VoidCallback onActivated,
  }) {
    if (_current != null) return null;
    final session = PlayerPullSession._(
      pointer: event.pointer,
      navigator: Navigator.of(context, rootNavigator: true),
      isOwnerAlive: isOwnerAlive,
      canActivate: canActivate,
      onActivated: onActivated,
      scene: scene,
      reduceMotion: reduceMotion,
      down: toDisplaySpace(context, event.position),
      timeStamp: event.timeStamp,
    );
    _current = session;
    GestureBinding.instance.pointerRouter.addRoute(
      event.pointer,
      session._route,
    );
    return session;
  }

  /// 收掉還在回彈的面板（即將改由路由開啟播放頁）。
  static void finishSettling() => _settle.finish();

  final int pointer;
  final NavigatorState navigator;

  /// 起手的播放器是否還在。不在了就只收回，不再展開播放頁。
  final bool Function() isOwnerAlive;
  final bool Function() canActivate;
  final VoidCallback onActivated;

  /// 起手那一刻播放器的形態快照。
  final PlayerMorphScene scene;
  Rect get _body => scene.panelRect;
  final bool reduceMotion;

  final Offset _down;
  final SwipeTriggerHaptic _haptic = SwipeTriggerHaptic(HapticCategory.gesture);

  /// 已確認為上拉。放開後仍保持 true，讓同一次手勢隨後派發的點擊／橫滑回呼讓位。
  bool get activated => _activated;
  bool _activated = false;

  /// 已確認為橫滑，本次手勢不再轉成上拉。
  ///
  /// 橫滑要看這裡，不能只看橫向識別器是否勝出：往上滑時點擊先放棄，它會因為
  /// 沒有對手而自動勝出。
  bool get horizontal => _horizontal;
  bool _horizontal = false;

  double _distance = 0;
  double _lastY;
  Duration _lastTime;

  /// 向上為正，按事件時間戳差分。
  double? _velocity;
  double _acceleration = 0;

  double get _screenHeight => MediaQuery.sizeOf(navigator.context).height;

  void _route(PointerEvent event) {
    if (event is PointerMoveEvent) {
      _move(event);
    } else if (event is PointerUpEvent) {
      _release();
      if (_activated) _end();
    } else if (event is PointerCancelEvent) {
      _release();
      // 系統打斷（來電、手勢被搶）：沒有人期待動畫，直接歸零。
      if (_activated) _reset();
    }
  }

  void _release() {
    GestureBinding.instance.pointerRouter.removeRoute(pointer, _route);
    if (identical(_current, this)) _current = null;
  }

  static void _reset() {
    playerDragActive.value = false;
    playerExpansion.value = 0.0;
  }

  void _move(PointerMoveEvent event) {
    if (!navigator.mounted) return;
    final p = toDisplaySpace(navigator.context, event.position);
    final deltaY = _down.dy - p.dy;
    if (!_activated) {
      if (_horizontal || !isOwnerAlive() || !canActivate()) return;
      final dx = (p.dx - _down.dx).abs();
      if (dx >= kTouchSlop && dx > deltaY.abs()) {
        _horizontal = true;
        return;
      }
      if (deltaY < kTouchSlop || deltaY <= dx) return;
      _activated = true;
      _settle.stop();
      onActivated();
      playerDragActive.value = true;
    } else if (!playerDragActive.value) {
      return; // 拖曳中被返回鍵收掉
    }
    _distance = deltaY.clamp(0.0, double.infinity);
    final dt = (event.timeStamp - _lastTime).inMicroseconds / 1e6;
    if (dt > 0) {
      final v = (_lastY - p.dy) / dt;
      final last = _velocity;
      if (last != null) _acceleration = (v - last) / dt;
      _velocity = v;
    }
    _lastY = p.dy;
    _lastTime = event.timeStamp;
    if (_body.top <= 0) return;
    playerExpansion.value = (_distance / _body.top).clamp(0.0, 1.0);
    _haptic.update(
      activePlayerRoute == null &&
              _distance >= _screenHeight * kPlayerExpandDistanceRatio
          ? 1
          : 0,
    );
  }

  void _end() {
    if (!playerDragActive.value) return;
    if (!navigator.mounted) return _reset();
    final expand =
        isOwnerAlive() &&
        shouldExpandPlayer(
          dragDistance: _distance,
          screenHeight: _screenHeight,
          velocity: _velocity ?? 0.0,
          acceleration: _acceleration,
        );
    if (expand) {
      _expand();
    } else {
      _settle.start(reduceMotion: reduceMotion);
    }
  }

  void _expand() {
    final progress = playerExpansion.value;
    // 堆疊裡已有播放頁（與 openFullPlayer 同語義）就放棄本次上拉。
    if (activePlayerRoute != null || _body.top <= 0 || progress <= 0) {
      return _reset();
    }
    _haptic.commit(1);
    handOffDragToRoute(
      navigator: navigator,
      route: fullPlayerRoute(
        navigator.context,
        scene: scene,
        dragOriginTop: _body.top,
        dragOriginBottom: _body.bottom,
        screenHeight: _screenHeight,
      ),
      progress: progress,
      onOverlayRelease: () => playerDragActive.value = false,
    );
  }
}

/// 未達門檻時把面板動畫回彈到 0，期間保持 [playerDragActive]（覆蓋層繼續畫）。
class _PullSettle implements TickerProvider {
  AnimationController? _controller;

  @override
  Ticker createTicker(TickerCallback onTick) => Ticker(onTick);

  void start({required bool reduceMotion}) {
    stop();
    final begin = playerExpansion.value;
    if (begin <= 0 || reduceMotion) return PlayerPullSession._reset();
    final controller = AnimationController(
      vsync: this,
      duration: kPlayerDragCancelDuration,
    );
    _controller = controller;
    controller
      ..addListener(() {
        // 回彈途中被返回鍵收掉：進度已歸零，不再寫回。
        if (!playerDragActive.value) return stop();
        playerExpansion.value =
            begin *
            (1 -
                M3ExpressiveMotion.panelCollapseEasing.transform(
                  controller.value,
                ));
      })
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) finish();
      })
      ..forward();
  }

  /// 直接落到終點；沒有回彈時不動作。
  void finish() {
    if (_controller == null) return;
    stop();
    PlayerPullSession._reset();
  }

  /// 只中止動畫，面板狀態交給接手的一方。
  void stop() {
    _controller?.dispose();
    _controller = null;
  }
}
