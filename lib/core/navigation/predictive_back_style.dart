/// 预测性返回手势跟手预览的动画风格。
///
/// 只影响 Android 预测性返回期间当前页面的视觉变换；普通 push/pop 仍走原有
/// 页面转场。枚举名直接持久化到 SharedPreferences，新增/调整顺序不影响旧值。
enum PredictiveBackAnimationStyle {
  /// 直接使用系统默认的预测性返回动画（Flutter 内置 PredictiveBackPageTransitionsBuilder）。
  systemDefault,

  /// 轻移 + 缩放 + 轻微淡出。
  classic,

  /// 随手势方向侧滑，露出下层页面。
  slide,

  /// 向中心缩放并淡出。
  zoom,

  /// 沿屏幕边缘做轻微 3D 翻页。
  flip;

  /// 从持久化字符串恢复；未知/空值回落到 [systemDefault]。
  static PredictiveBackAnimationStyle fromStorage(String? raw) {
    for (final style in values) {
      if (style.name == raw) return style;
    }
    return systemDefault;
  }
}