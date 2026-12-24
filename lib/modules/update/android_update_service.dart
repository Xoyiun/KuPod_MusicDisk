import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'github_release_client.dart';
import 'release_info.dart';

enum ApkInstallLaunchResult {
  launched,
  needsPermission,
}

/// Android 應用內 APK 下載、校驗與手動跳轉安裝介面服務。
///
/// 變體自動鎖定當前安裝套件（`packageName` + 裝置 ABI）：
/// - `com.apple.android.music` -> `apple-music-arm64-v8a.apk`
/// - `com.kupod.musicdisk.tv`  -> `tv-arm64-v8a.apk` / `tv-armeabi-v7a.apk`
/// - 其他（預設 `com.kupod.musicdisk`）-> `standard-arm64-v8a.apk`
class AndroidUpdateService {
  AndroidUpdateService({Dio? dio}) : _dio = dio ?? Dio();

  static final AndroidUpdateService instance = AndroidUpdateService();

  static const MethodChannel _channel = MethodChannel(
    'com.kupod.musicdisk/apk_installer',
  );

  final Dio _dio;

  Future<List<String>> getSupportedAbis() async {
    if (kIsWeb || !Platform.isAndroid) return const [];
    try {
      final raw = await _channel.invokeListMethod<String>('getSupportedAbis');
      return raw ?? const [];
    } catch (e) {
      debugPrint('[AndroidUpdate] 讀取裝置 ABI 失敗：$e');
      return const [];
    }
  }

  /// 正規化包名並去掉除錯版的 `.debug` 後綴，讓除錯版沿用同變體的判斷。
  static String _basePackageName(String packageName) {
    final pkg = packageName.trim().toLowerCase();
    const debugSuffix = '.debug';
    return pkg.endsWith(debugSuffix)
        ? pkg.substring(0, pkg.length - debugSuffix.length)
        : pkg;
  }

  /// 依目前安裝包 `packageName` 與裝置支援 ABI 選出唯一對應的 APK 資產。
  ReleaseAsset? matchAssetForCurrentBuild(
    ReleaseInfo release, {
    required String packageName,
    required List<String> supportedAbis,
  }) {
    final apks = release.assets.where((a) => a.isApk).toList();
    if (apks.isEmpty) return null;

    final pkg = _basePackageName(packageName);

    if (pkg == 'com.apple.android.music') {
      return _findFirst(apks, 'apple-music-arm64-v8a') ??
          _findFirst(apks, 'apple-music');
    }

    if (pkg.endsWith('.tv')) {
      final preferArm64 =
          supportedAbis.isEmpty || supportedAbis.contains('arm64-v8a');
      if (preferArm64) {
        return _findFirst(apks, 'tv-arm64-v8a') ??
            _findFirst(apks, 'tv-armeabi-v7a');
      }
      return _findFirst(apks, 'tv-armeabi-v7a') ??
          _findFirst(apks, 'tv-arm64-v8a');
    }

    return _findFirst(apks, 'standard-arm64-v8a') ??
        _findFirst(apks, 'standard');
  }

  /// 取得目前安裝包的顯示標籤。
  String variantLabelForPackage(
    String packageName, {
    List<String> supportedAbis = const [],
  }) {
    final pkg = _basePackageName(packageName);
    if (pkg == 'com.apple.android.music') {
      return '隨身聽相容版（arm64-v8a）';
    }
    if (pkg.endsWith('.tv')) {
      final isArm64 =
          supportedAbis.isEmpty || supportedAbis.contains('arm64-v8a');
      return isArm64 ? 'TV 版（arm64-v8a）' : 'TV 版（armeabi-v7a）';
    }
    return '標準版（arm64-v8a）';
  }

  ReleaseAsset? _findFirst(List<ReleaseAsset> apks, String needle) {
    final lowerNeedle = needle.toLowerCase();
    for (final asset in apks) {
      if (asset.name.toLowerCase().contains(lowerNeedle)) {
        return asset;
      }
    }
    return null;
  }

  /// 下載 APK 至 App 快取目錄 `updates/`（配合 `file_paths.xml` `<cache-path>`）。
  /// 若 Release 資產附帶 `sha256:<hex>` 摘要則自動進行完整性校驗。
  Future<File> download(
    ReleaseAsset asset, {
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    final tempDir = await getTemporaryDirectory();
    final updateDir = await Directory(
      '${tempDir.path}${Platform.pathSeparator}updates',
    ).create(recursive: true);

    final apkFile = File(
      '${updateDir.path}${Platform.pathSeparator}${asset.name}',
    );
    if (await apkFile.exists()) {
      await apkFile.delete();
    }

    try {
      await _dio.download(
        asset.downloadUrl,
        apkFile.path,
        cancelToken: cancelToken,
        onReceiveProgress: onProgress,
        options: Options(
          headers: const {'User-Agent': GithubReleaseClient.userAgent},
          receiveTimeout: const Duration(minutes: 10),
          followRedirects: true,
        ),
      );
    } catch (_) {
      if (await apkFile.exists()) {
        try {
          await apkFile.delete();
        } catch (_) {}
      }
      rethrow;
    }

    final expectedDigest = asset.digest?.trim();
    if (expectedDigest != null && expectedDigest.startsWith('sha256:')) {
      final expectedHex = expectedDigest.substring('sha256:'.length).toLowerCase();
      final actualHex = (await sha256.bind(apkFile.openRead()).first).toString();
      if (actualHex.toLowerCase() != expectedHex) {
        try {
          await apkFile.delete();
        } catch (_) {}
        throw StateError('安裝包校驗失敗（SHA-256 不一致），已刪除檔案');
      }
    }

    return apkFile;
  }

  Future<bool> canRequestPackageInstalls() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('canRequestPackageInstalls') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openUnknownSourcesSettings() async {
    if (kIsWeb || !Platform.isAndroid) return;
    await _channel.invokeMethod<void>('openUnknownSourcesSettings');
  }

  /// 由使用者手動點擊後拉起系統安裝介面。
  Future<ApkInstallLaunchResult> launchInstaller(File apkFile) async {
    final res = await _channel.invokeMapMethod<String, dynamic>(
      'installApk',
      {'path': apkFile.path},
    );
    final status = res?['status'] as String?;
    if (status == 'needs_permission') {
      return ApkInstallLaunchResult.needsPermission;
    }
    return ApkInstallLaunchResult.launched;
  }
}
