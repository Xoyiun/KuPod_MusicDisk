import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'release_info.dart';

/// 从 302 的 Location 头解析 tag 名。
///
/// `/releases/latest` 的 Location 形如
/// `https://github.com/<owner>/<repo>/releases/tag/v5.6.5`。
/// 解析不出返回 null（回退链路放弃，不抛异常）。
String? parseTagFromRedirectLocation(String? location) {
  if (location == null) return null;
  const marker = '/releases/tag/';
  final start = location.indexOf(marker);
  if (start < 0) return null;
  var tag = location.substring(start + marker.length);
  for (final separator in const ['?', '#', '/']) {
    final end = tag.indexOf(separator);
    if (end >= 0) tag = tag.substring(0, end);
  }
  tag = tag.trim();
  return tag.isEmpty ? null : tag;
}

/// GitHub Release 客户端：REST API 为主链路，HTML 302 为回退链路。
///
/// 为什么需要回退：部分网络环境下 `api.github.com` 易超时，且未鉴权
/// 限额 60 次/小时/IP。`github.com/<repo>/releases/latest` 的 302
/// `Location` 头能给出同样的 tag 名，且不消耗 API 配额。
class GithubReleaseClient implements ReleaseSource {
  GithubReleaseClient({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              sendTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 8),
              // 非 2xx/302 也交回调用方，由状态码分支处理，不抛异常
              validateStatus: (_) => true,
            ),
          );

  /// 检测目标（唯一来源；换仓库只改这两行）
  static const String owner = 'Xoyiun';
  static const String repo = 'KuPod_MusicDisk';

  /// GitHub 要求 User-Agent 非空，显式声明产品标识避免被拒。
  static const String userAgent = 'KuPod_MusicDisk';

  static final Uri apiLatestUri = Uri.parse(
    'https://api.github.com/repos/$owner/$repo/releases/latest',
  );
  static final Uri htmlLatestUri = Uri.parse(
    'https://github.com/$owner/$repo/releases/latest',
  );

  static final Uri _fallbackHtmlUri = Uri.parse(
    'https://github.com/$owner/$repo/releases',
  );

  static Uri apiReleasesUri({int perPage = 10}) => Uri.parse(
    'https://api.github.com/repos/$owner/$repo/releases?per_page=$perPage',
  );

  final Dio _dio;

  Map<String, String> get _apiHeaders => const {
    'User-Agent': userAgent,
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
  };

  @override
  Future<ReleaseInfo?> fetchLatest() async {
    final viaApi = await fetchLatestDetails();
    if (viaApi != null) return viaApi;
    return _fetchViaRedirect();
  }

  /// 读取完整 Release 元数据。Windows 自动更新与更新页面需要更新日志与资产，
  /// 因此不使用只有 tag 的 302 回退结果。
  Future<ReleaseInfo?> fetchLatestDetails() => _fetchViaApi();

  /// 读取近期 Release 列表，供更新页面展示历史版本。
  Future<List<ReleaseInfo>> fetchReleases({int perPage = 10}) async {
    try {
      final response = await _dio.getUri<List<dynamic>>(
        apiReleasesUri(perPage: perPage),
        options: Options(headers: _apiHeaders),
      );
      if (response.statusCode != 200 || response.data == null) {
        debugPrint('[UpdateCheck] Releases 列表返回 ${response.statusCode}');
        return const [];
      }
      final results = <ReleaseInfo>[];
      for (final item in response.data!) {
        if (item is! Map<String, dynamic>) continue;
        final info = _parseReleaseMap(item);
        if (info != null) results.add(info);
      }
      return results;
    } catch (error) {
      debugPrint('[UpdateCheck] Releases 列表查询失败：$error');
      return const [];
    }
  }

  /// 主链路：GitHub REST API。
  Future<ReleaseInfo?> _fetchViaApi() async {
    try {
      final response = await _dio.getUri<Map<String, dynamic>>(
        apiLatestUri,
        options: Options(headers: _apiHeaders),
      );
      if (response.statusCode != 200 || response.data == null) {
        debugPrint('[UpdateCheck] API 返回 ${response.statusCode}，转回退链路');
        return null;
      }
      final info = _parseReleaseMap(response.data!);
      if (info == null) {
        debugPrint('[UpdateCheck] API 响应缺少 tag_name，转回退链路');
      }
      return info;
    } catch (error) {
      debugPrint('[UpdateCheck] API 查询失败：$error');
      return null;
    }
  }

  ReleaseInfo? _parseReleaseMap(Map<String, dynamic> data) {
    final tagName = (data['tag_name'] as String?)?.trim();
    if (tagName == null || tagName.isEmpty) return null;

    final htmlUrl = (data['html_url'] as String?)?.trim();
    final body = (data['body'] as String?) ?? '';
    final publishedAtRaw = (data['published_at'] as String?)?.trim();
    final publishedAt = (publishedAtRaw != null && publishedAtRaw.isNotEmpty)
        ? DateTime.tryParse(publishedAtRaw)?.toLocal()
        : null;
    final isPrerelease = data['prerelease'] == true;

    final bareVersion = tagName.replaceFirst(RegExp(r'^[vV]'), '');
    final expectedWindowsAssetName = 'kupod_musicdisk-windows-$bareVersion.zip';

    final rawAssets = data['assets'];
    final assets = <ReleaseAsset>[];
    ReleaseAsset? windowsAsset;
    if (rawAssets is List) {
      for (final value in rawAssets) {
        if (value is! Map<String, dynamic>) continue;
        final name = (value['name'] as String?)?.trim();
        final url = (value['browser_download_url'] as String?)?.trim();
        if (name == null || name.isEmpty || url == null || url.isEmpty) {
          continue;
        }
        final asset = ReleaseAsset(
          name: name,
          downloadUrl: url,
          size: value['size'] as int?,
          digest: value['digest'] as String?,
          contentType: value['content_type'] as String?,
        );
        assets.add(asset);
        if (name == expectedWindowsAssetName) {
          windowsAsset = asset;
        }
      }
    }

    return ReleaseInfo.fromTag(
      tagName: tagName,
      htmlUrl: (htmlUrl == null || htmlUrl.isEmpty)
          ? _fallbackHtmlUri.toString()
          : htmlUrl,
      body: body,
      publishedAt: publishedAt,
      isPrerelease: isPrerelease,
      assets: List.unmodifiable(assets),
      windowsZipUrl: windowsAsset?.downloadUrl,
      windowsZipSize: windowsAsset?.size,
      windowsZipDigest: windowsAsset?.digest,
    );
  }

  /// 回退链路：读 `/releases/latest` 的 302 Location，不消耗 API 配额。
  Future<ReleaseInfo?> _fetchViaRedirect() async {
    try {
      final response = await _dio.getUri<void>(
        htmlLatestUri,
        options: Options(
          headers: {'User-Agent': userAgent},
          // 关闭跟随重定向，否则拿不到 Location 头
          followRedirects: false,
          validateStatus: (_) => true,
        ),
      );
      final tagName = parseTagFromRedirectLocation(
        response.headers.value('location'),
      );
      if (tagName == null) {
        debugPrint(
          '[UpdateCheck] 回退链路未解析出 tag（status=${response.statusCode}）',
        );
        return null;
      }
      return ReleaseInfo.fromTag(
        tagName: tagName,
        htmlUrl: 'https://github.com/$owner/$repo/releases/tag/$tagName',
      );
    } catch (error) {
      debugPrint('[UpdateCheck] 回退链路失败：$error');
      return null;
    }
  }
}
