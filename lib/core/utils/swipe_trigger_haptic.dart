import 'app_haptics.dart';

/// 滑动手势的触发点震动：**越过触发点的那一刻**震一次，而不是起手或松手时震。
///
/// 触发点 = 「此刻松手就会生效」的位移阈值。用法：
/// - 手势开始 / 取消：[reset]；
/// - 每次位移更新：[update]，传入此刻松手会触发的方向（0 = 还不会触发）；
/// - 松手判定生效：[commit]。位移未到阈值、靠甩动速度生效的手势，触发点就是松手
///   这一刻，由它补震；已经在越过阈值时震过的不会重复。
///
/// 拖回阈值以内会静默复位，再次越过时重新震动，让手感始终等于「现在松手算不算数」。
class SwipeTriggerHaptic {
  SwipeTriggerHaptic(this.category);

  final HapticCategory category;

  /// 已越过触发点的方向；0 = 未越过。
  int _side = 0;

  void reset() => _side = 0;

  void update(int side) {
    if (side == _side) return;
    _side = side;
    if (side != 0) AppHaptics.click(category);
  }

  void commit(int side) {
    update(side);
    _side = 0;
  }
}
