import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart'
    hide RoundedPolygon, CornerRounding;

import '../../core/build_flags.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion_constants.dart';

/// 首启各页在平板 / 桌面上的内容宽度上限，避免文字行过长。
const double kFirstRunMaxWidth = 840;

/// 首启流程（安全提示 → 用户协议 → 新手引导）共用的主按钮。
///
/// 与应用内其他主按钮同用 [M3EFilledButton]，尺寸与字号取 medium（56dp）规格，
/// 按压时有 M3 Expressive 的圆角变形。宽屏下限宽居中，不拉成长条。
class FirstRunPrimaryButton extends StatelessWidget {
  const FirstRunPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Center(
      heightFactor: 1,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(maxWidth: 480),
        child: M3EFilledButton(
          size: M3EButtonSize.md,
          // TV：主动作拿首焦点，避免首停点落在勾选框上
          autofocus: isTvDevice,
          onPressed: onPressed,
          child: AnimatedSwitcher(
            duration: M3ExpressiveMotion.defaultDuration,
            child: Text(label, key: ValueKey(label)),
          ),
        ),
      ),
    );
  }
}

/// 首启流程各页的路由：统一淡入；壁纸模式下被覆盖的旧页让位，避免透明页串影。
class FirstRunPageRoute<T> extends PageRouteBuilder<T> {
  FirstRunPageRoute({super.settings, required WidgetBuilder builder})
    : super(
        pageBuilder: (context, _, _) => builder(context),
        transitionDuration: M3ExpressiveMotion.emphasisDuration,
      );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => wallpaperSafeTransition(
    context,
    this,
    secondaryAnimation,
    FadeTransition(opacity: animation, child: child),
  );
}

/// 主页路由：自身入场与首启流程同为淡入，之后被二级页覆盖时仍走全局默认转场。
///
/// 冷启动直达主页时它是初始路由，没有入场动画，不受影响。
class HomePageRoute<T> extends MaterialPageRoute<T> {
  HomePageRoute({super.settings, required super.builder});

  // 委派转场会接管被覆盖的旧页，使 [FirstRunPageRoute] 收不到让位信号而串影。
  @override
  DelegatedTransitionBuilder? get delegatedTransition => null;

  @override
  Duration get transitionDuration => M3ExpressiveMotion.emphasisDuration;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(
    opacity: animation,
    child: super.buildTransitions(
      context,
      kAlwaysCompleteAnimation,
      secondaryAnimation,
      child,
    ),
  );
}
