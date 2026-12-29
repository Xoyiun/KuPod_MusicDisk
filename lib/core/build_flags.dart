import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 編譯期旗標（--dart-define）與啟動時偵測的裝置形態。
///
/// - MD3_FULL：全功能包（--flavor full）。同時啟用 3D 封面與端側分離，
///   推理執行環境與模型都隨包；lite 包不定義（預設 false）。
/// - [isTvDevice]：同一個安裝包裝在電視上時為 true，由 [detectTvDevice] 在
///   runApp 之前寫入，之後不再改變。
///
/// 電視沿用平板版面，[isTvDevice] 只決定遙控器焦點、按鍵與電視硬體的差異，
/// 不要用它另開一套版面。
bool get isTvDevice => _isTvDevice;
bool _isTvDevice = false;

const MethodChannel _deviceFormChannel = MethodChannel(
  'com.kupod.musicdisk/device_form',
);

/// 向原生端查詢是否為電視；查不到時當作一般裝置。
Future<void> detectTvDevice() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    _isTvDevice =
        await _deviceFormChannel.invokeMethod<bool>('isTv') ?? false;
  } on MissingPluginException {
    // 沒有 Activity 的背景引擎不註冊此通道，也不會畫介面。
  } on PlatformException catch (error) {
    debugPrint('[DeviceForm] 電視偵測失敗：$error');
  }
}

@visibleForTesting
set debugIsTvDevice(bool value) => _isTvDevice = value;

/// 全功能包（lite 包恒 false）。
///
/// lite（默认/对外公开）不含 3D 封面与端侧分离：APK 里没有 onnxruntime / tflite
/// 运行时，也没有深度模型与分离模型；Dart 侧靠本旗标把两块功能整段树摇剔除
/// （不只是运行时置灰，连相关 UI 代码都不编进包）。
const bool kFullBuild = bool.fromEnvironment('MD3_FULL');

/// 端侧人声/伴奏分离是否编入当前构建。
///
/// 分离的**运行时**可用性仍由 `StemSeparationService.available` 判定（模型是否
/// 随包 / 是否为 Android）；本旗标是**编译期**闸门：lite 下相关 UI 与调用点被
/// const 折叠掉，不会留下「入口看得见但点了没声」的入口。
const bool kStemSeparationAvailable = kFullBuild;

/// tv: TV overscan 安全边距上限（dp）。
///
/// 仅作为**比例自适应时的封顶值**保留：`app.dart` 原先对内容子树套了固定
/// 48dp 的 `Padding`（Android TV 建议的安全区下限，约 1080p 宽度的 2.5%），
/// 但实测在无过扫描的设备（平板/手机、多数现代零间隙屏电视）上会显示为
/// 四条纯黑边且与铺满整屏的背景层不同色，已于 2026-10-04 移除该 Padding。
/// 若日后确需恢复边距，按屏宽比例取值并以本常量封顶，不要直接写死 48。
/// 正常构建不引用。
const double kTvOverscanInset = 48;

/// tv: TV 构建下正文的缩放下限（10-foot 可读性）。
///
/// 经 MediaQuery.textScaler.clamp 应用：只抬下限不压上限——系统字体缩放
/// 大于该值时保持用户设置。取值依据（保守）：主路径实测列表标题
/// titleSmall=14sp、副标题 labelSmall=11sp、设置标题 bodyLarge=16sp；
/// 1.15 → 16.1/12.65/18.4sp，设置标题达 18sp 硬线，列表标题 14→16sp。
/// 刻意不再上探（拉到 18sp 需 ×1.29）：密集列表行与固定高度布局会溢出，
/// 违背"温和提升、宁保守"的约束。正常构建不引用。
const double kTvMinTextScale = 1.15;

/// TV 弱 GPU 设备的模糊上限（sigma）。全屏高斯模糊在低端 Mali 上是主要
/// 掉帧源，TV 构建把各处 [ImageFilter.blur] 的 sigma 钳制到该值以内；
/// 非電視上 [tvBlurSigma] 恒等返回原值（執行時判斷）。
const double kTvMaxBlurSigma = 12.0;

double tvBlurSigma(double sigma) {
  if (!isTvDevice) return sigma;
  return sigma > kTvMaxBlurSigma ? kTvMaxBlurSigma : sigma;
}
