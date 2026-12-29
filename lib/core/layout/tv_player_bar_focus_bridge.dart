import 'package:flutter/widgets.dart';

/// tv: 內容區下邊緣 → 懸浮播放器的焦點移交橋。
///
/// 播放器在各 tab 的 Navigator（FocusScope）之外，dpad 自己找不到它。外殼與二級
/// 路由各有一個播放器，故依登記順序存放，取最後一個（畫面最上層）可用的節點。
class TvPlayerBarFocusBridge {
  TvPlayerBarFocusBridge._();

  static final TvPlayerBarFocusBridge instance = TvPlayerBarFocusBridge._();

  final List<FocusNode> _nodes = <FocusNode>[];

  void register(FocusNode node) {
    if (!_nodes.contains(node)) _nodes.add(node);
  }

  void unregister(FocusNode node) => _nodes.remove(node);

  /// 把焦點交給播放器；沒有可用的播放器時回傳 false。
  bool focusPlayerBar() {
    for (final node in _nodes.reversed) {
      if (node.context == null || !node.canRequestFocus) continue;
      node.requestFocus();
      return true;
    }
    return false;
  }
}
