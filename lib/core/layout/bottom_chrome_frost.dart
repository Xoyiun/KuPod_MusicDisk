/// 顶栏、悬浮底栏与悬浮播放器的毛玻璃外观：开关、作用域与共用部件。
///
/// 默认关闭（[kBottomChromeBlurEnabled]）。开启后：
/// - 悬浮底栏与悬浮播放器的形状、位置都不变，只把不透明底色换成
///   「高斯模糊 + 半透明着色」；
/// - 页面顶栏浮在内容之上，背景换成同一套模糊（见 `TopBarFrostLayer` /
///   `appBarFloats`）。
///
/// 液态玻璃有自己的一套材质，两者互斥；桌面外壳与 TV 不使用。
library;

import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart'
    hide RoundedPolygon, CornerRounding;
import 'package:provider/provider.dart';

import '../../providers/theme_provider.dart';
import '../build_flags.dart';
import '../glass/glass_mode.dart';
import 'responsive_layout.dart';

/// 毛玻璃外观开关（默认关闭）。
final ValueNotifier<bool> kBottomChromeBlurEnabled = ValueNotifier<bool>(false);

/// 毛玻璃当前是否生效（全局口径）。
bool get bottomChromeBlurActive =>
    kBottomChromeBlurEnabled.value &&
    !isTvDevice &&
    !kDesktopModeEnabled.value &&
    !(kLiquidGlassSupported && kLiquidGlassEnabled.value);

/// 毛玻璃底栏的高斯模糊半径（逻辑像素）。
const double kBottomChromeBlurSigma = 20.0;

/// 毛玻璃的着色：半透明表面色，叠在 [BackdropFilter] 的模糊结果之上。
///
/// 壁纸模式（[useBackgroundImage]）下比普通模式略透一些，让模糊后的壁纸仍能
/// 透出；普通模式取 0.72，保证文字图标在模糊内容上的可读性。[base] 省略时用
/// `surface`，悬浮底栏与播放器传入各自原本的容器色。
Color resolveBottomChromeFrostTint(
  ColorScheme cs, {
  bool useBackgroundImage = false,
  Color? base,
}) => (base ?? cs.surface).withValues(alpha: useBackgroundImage ? 0.5 : 0.72);

/// 标记「当前子树处于毛玻璃形态」。
///
/// 挂在 `MaterialApp.builder`、Navigator 之上，push 出来的二级页也能拿到。
/// 常驻、用 [active] 表达是否生效：开关切换只翻转字段值，不换包装类型，
/// Navigator 与页面子树原地更新（不重挂、不丢路由和滚动状态）。
class BottomChromeFrostScope extends InheritedWidget {
  const BottomChromeFrostScope({
    super.key,
    required this.active,
    required super.child,
  });

  /// 毛玻璃形态当前是否生效（底栏 + 顶栏共用）。
  final bool active;

  /// 当前是否处于毛玻璃形态。建立 InheritedWidget 依赖：开关切换时消费方
  /// （页面底部留白、页面顶栏浮动/内衬、MiniPlayer 底色、顶栏模糊层）随之重建。
  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<BottomChromeFrostScope>()
          ?.active ??
      false;

  @override
  bool updateShouldNotify(BottomChromeFrostScope oldWidget) =>
      active != oldWidget.active;
}

/// 毛玻璃面板：把子内容画在一层高斯模糊 + 半透明着色之上。
///
/// 先裁切把模糊限制在本面板内（不向外洇开），再模糊其下方已绘制的页面内容，
/// 最后叠半透明表面色。内容再包一层 `RepaintBoundary`：滚动只驱动模糊层重绘，
/// 不连带重绘面板内的文字图标。
///
/// 外层不能套 `Opacity` / `FadeTransition`：它们会把背景隔离掉，模糊失效。
class BottomChromeFrostBar extends StatelessWidget {
  const BottomChromeFrostBar({
    super.key,
    required this.child,
    this.borderRadius = BorderRadius.zero,
    this.color,
  });

  final Widget child;
  final BorderRadius borderRadius;

  /// 着色的基色；省略时用 `surface`。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final bool useBackgroundImage = context.select<ThemeProvider, bool>(
      (ThemeProvider p) => p.useBackgroundImage,
    );
    final Color tint = resolveBottomChromeFrostTint(
      Theme.of(context).colorScheme,
      useBackgroundImage: useBackgroundImage,
      base: color,
    );
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: kBottomChromeBlurSigma,
          sigmaY: kBottomChromeBlurSigma,
        ),
        child: RepaintBoundary(
          // 用 Material 承接按压波纹；换成 ColoredBox 会把波纹盖住。
          child: Material(color: tint, child: child),
        ),
      ),
    );
  }
}
