import 'package:flutter/widgets.dart';

/// tv: 標記懸浮播放器的子樹。
///
/// 播放器在各 tab 的 Navigator 之外，`ResponsiveShell` 的焦點校正要靠這個標記
/// 認出「焦點停在播放器上」是合法的，否則會把使用者拉回內容區。
class TvPlayerBarScope extends InheritedWidget {
  const TvPlayerBarScope({super.key, required super.child});

  @override
  bool updateShouldNotify(TvPlayerBarScope oldWidget) => false;

  /// [node] 是否位於懸浮播放器內。
  static bool contains(FocusNode node) =>
      node.context
          ?.getElementForInheritedWidgetOfExactType<TvPlayerBarScope>() !=
      null;
}
