import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/utils/app_toast.dart';
import 'github_release_client.dart';

const updateProjectUrl =
    'https://github.com/${GithubReleaseClient.owner}/${GithubReleaseClient.repo}';
const updateOfficialWebsiteUrl = '$updateProjectUrl/releases/latest';

/// 网页下载是应用内更新之外的备用入口，优先交给系统默认浏览器处理。
/// 部分 Android 11+ 机型对 externalApplication 解析较严格，失败时回退
/// platformDefault，仍无法拉起则自动复制链接便于手动访问。
Future<void> openUpdateWebPage(String url) async {
  final uri = Uri.parse(url);
  for (final mode in const [
    LaunchMode.externalApplication,
    LaunchMode.platformDefault,
    LaunchMode.inAppBrowserView,
  ]) {
    try {
      if (await launchUrl(uri, mode: mode)) {
        return;
      }
    } catch (_) {
      // 继续尝试下一个打开方式，统一在全部失败后提示并复制链接。
    }
  }
  await Clipboard.setData(ClipboardData(text: url));
  showToast('無法開啟瀏覽器，已複製連結：$url', long: true);
}
