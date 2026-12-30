import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/services/kugou_api/favorite_list_paging.dart';
import 'package:kupod_musicdisk/services/kugou_api/followed_artists.dart';

void main() {
  test('singerid 数字或字符串都能匹配，用户 ID 不会误配', () {
    final result = {
      'data': {
        'lists': [
          {'singerid': 3520, 'userid': 11},
          {'singerid': '88', 'userid': 12},
          {'singerid': 0, 'userid': 99},
        ],
      },
    };
    expect(isArtistInFollowList(result, '3520'), isTrue);
    expect(isArtistInFollowList(result, '88'), isTrue);
    expect(isArtistInFollowList(result, '99'), isFalse);
    expect(isArtistInFollowList(result, '0'), isFalse);
  });

  test('请求失败或结构不明时为未知，不能当成未关注', () {
    expect(isArtistInFollowList(null, '1'), isNull);
    expect(isArtistInFollowList({'status': 0}, '1'), isNull);
  });

  test('多个 singerid=0 的条目不会互相去重导致整份列表失败', () async {
    final result = await loadFavoritePages(
      pageSize: 100,
      listKeys: const ['lists'],
      identity: followRowIdentity,
      fetch: (page) async => {
        'status': 1,
        'data': {
          'total': 3,
          'lists': page == 1
              ? [
                  {'singerid': 0, 'userid': 1},
                  {'singerid': 0, 'userid': 2},
                  {'singerid': 7, 'userid': 3},
                ]
              : [],
        },
      },
    );
    expect((result!['data']['lists'] as List).length, 3);
    expect(isArtistInFollowList(result, '7'), isTrue);
  });
}
