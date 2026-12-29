import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../data/repositories/settings_repository.dart';

/// 遙控器模式設定。
///
/// - auto（預設）：電視上開啟
/// - always_on   ：強制開啟，給不回報自己是電視的盒子用，重啟後生效
///
/// 是否真的以電視方式操作由 `isTvDevice` 決定（原生端會一併讀取本設定）。
class RemoteControlProvider extends ChangeNotifier {
  RemoteControlProvider() {
    // 触发异步初始化；UI 侧无需等待，完成后 notifyListeners 驱动刷新。
    unawaited(restored);
  }

  static const MethodChannel _deviceFormChannel = MethodChannel(
    'com.kupod.musicdisk/device_form',
  );

  /// 'auto' / 'always_on' / 'always_off'
  String _mode = 'auto';

  /// null = 设备形态未知（检测中/检测失败）。
  bool? _isTvDevice;

  /// 异步初始化完成信号（测试用；UI 侧无需 await）。
  Future<void> get restored => _restored;
  late final Future<void> _restored = _restore();

  String get mode => _mode;

  bool get isTvDevice => _isTvDevice ?? false;

  bool get enabled {
    switch (_mode) {
      case 'always_on':
        return true;
      case 'always_off':
        return false;
      default:
        return _isTvDevice ?? false;
    }
  }

  Future<void> _restore() async {
    try {
      final settings = SettingsRepository();
      _mode = await settings.getRemoteControlMode();
      if (_isTvDevice == null) {
        try {
          _isTvDevice =
              await _deviceFormChannel.invokeMethod<bool>('isTv');
        } catch (_) {
          // 通道未实现（正常构建/测试环境）→ 视为非 TV
          _isTvDevice = false;
        }
      }
    } catch (_) {
      // 偏好读取失败保持默认 auto
    }
    notifyListeners();
  }

  Future<void> setMode(String value) async {
    if (_mode == value) return;
    _mode = value;
    await SettingsRepository().setRemoteControlMode(value);
    notifyListeners();
  }
}
