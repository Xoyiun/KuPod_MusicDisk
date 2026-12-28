import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const MethodChannel _taskChannel = MethodChannel('com.kupod.musicdisk/task');

/// 跳过的秒数，保留一位小数；不足 0.05 秒会显示成 0.0，返回空字符串。
String formatGaplessSkipNotice(Duration skipped) {
  if (skipped <= Duration.zero) return '';
  final tenths = (skipped.inMilliseconds / 100).round();
  if (tenths <= 0) return '';
  return '跳过 ${(tenths / 10).toStringAsFixed(1)} 秒';
}

/// 无缝衔接跳过静音后，用系统 Toast 提示。
///
/// 只在本应用处于前台时显示，免得在后台听歌时每首都弹到别的应用上。
void showGaplessSkipNotice(Duration skipped) {
  final message = formatGaplessSkipNotice(skipped);
  if (message.isEmpty) return;
  if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    return;
  }
  unawaited(
    _taskChannel
        .invokeMethod<void>('showToast', {'message': message})
        .catchError((Object _) {}),
  );
}
