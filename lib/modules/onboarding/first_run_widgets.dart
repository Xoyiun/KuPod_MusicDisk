import 'package:material_ui/material_ui.dart';

import '../../core/build_flags.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion_constants.dart';

/// 首启流程（安全提示 → 用户协议 → 新手引导）共用的主按钮。
///
/// 形状跟随全局主题；三处共用一份，避免各页高度 / 圆角 / 字号各写各的。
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
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: FilledButton(
        // TV：主动作拿首焦点，避免首停点落在勾选框上
        autofocus: isTvDevice,
        onPressed: onPressed,
        child: AnimatedSwitcher(
          duration: M3ExpressiveMotion.defaultDuration,
          child: Text(
            label,
            key: ValueKey(label),
            style: const TextStyle(fontSize: 16),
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
