/// 关注列表（`/user/follow`）条目的歌手 ID；普通用户条目没有有效的 singerid，返回 null。
String? followedSingerId(Map<dynamic, dynamic> row) {
  final id = '${row['singerid'] ?? row['singer_id'] ?? ''}'.trim();
  return id.isEmpty || id == '0' ? null : id;
}

/// 关注列表分页去重键。
///
/// 上游可能用 `singerid: 0` 表示「不是歌手」，不能拿它当键：否则多个条目会被
/// 当成同一个，合并数永远凑不齐 total，整份列表按加载失败处理。
/// 返回空串时由分页器退回整条记录去重。
String followRowIdentity(Map<String, dynamic> row) {
  final singerId = followedSingerId(row);
  if (singerId != null) return 'singer:$singerId';
  final userId = '${row['userid'] ?? row['id'] ?? ''}'.trim();
  return userId.isEmpty || userId == '0' ? '' : 'user:$userId';
}

/// 完整关注列表里是否有 [artistId]。响应无法识别时返回 null（未知），
/// 调用方不能把它当成「未关注」。
bool? isArtistInFollowList(Map<String, dynamic>? result, String artistId) {
  final data = result?['data'];
  final rows = data is Map ? data['lists'] : null;
  if (rows is! List) return null;
  return rows.any((row) => row is Map && followedSingerId(row) == artistId);
}
