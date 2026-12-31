import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/data/models/song.dart';
import 'package:kupod_musicdisk/modules/settings/backup/app_backup.dart';
import 'package:kupod_musicdisk/modules/settings/backup/playlist_backup.dart';
import 'package:kupod_musicdisk/modules/settings/backup/settings_backup_page.dart';
import 'package:kupod_musicdisk/providers/favorites_provider.dart';
import 'package:kupod_musicdisk/providers/playlist_collection_notifier.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_models.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _song(String hash, {String title = '歌'}) => Song(
  id: hash,
  title: title,
  artist: '歌手',
  album: '专辑',
  albumId: '12',
  albumAudioId: '34',
  duration: const Duration(seconds: 200),
  url: 'https://example.com/secret',
  isOnline: true,
);

KugouPlaylistBrief _brief(
  String name, {
  String listId = '1',
  String? gid,
  int type = 0,
  int count = 0,
}) => KugouPlaylistBrief(
  id: listId,
  name: name,
  listId: listId,
  globalCollectionId: gid,
  type: type,
  songCount: count,
);

class _Account implements PlaylistAccount {
  _Account([this.playlists = const []]);

  List<KugouPlaylistBrief> playlists;
  Map<String, List<Song>> contents = {};
  String? createdId = '99';
  bool reorderFails = false;
  final log = <String>[];

  @override
  bool get isLoggedIn => true;

  @override
  Future<List<KugouPlaylistBrief>> list() async => playlists;

  @override
  bool isCollected(KugouPlaylistBrief playlist) => playlist.type == 1;

  @override
  Future<List<Song>> songs(
    BuildContext context,
    KugouPlaylistBrief playlist,
  ) async => contents[playlist.listId] ?? const [];

  @override
  Future<String?> create(String name, {required bool isPrivate}) async {
    if (name == '坏') throw const PlaylistBackupException('不行');
    log.add('create $name $isPrivate');
    playlists = [...playlists, _brief(name, listId: '99')];
    return createdId;
  }

  @override
  Future<void> collect(PlaylistArchive playlist) async =>
      log.add('collect ${playlist.gid}');

  @override
  Future<void> add(String listId, String data) async =>
      log.add('add $listId $data');

  @override
  Future<void> reorder(String listId, List<String> hashes) async {
    if (reorderFails) throw StateError('order');
    log.add('reorder $listId ${hashes.join(' ')}');
  }
}

/// 真的收藏状态会在建立时连网，这里只需要知道缓存有没有失效。
class _Favorites extends ChangeNotifier implements FavoritesProvider {
  int invalidated = 0;

  @override
  void invalidateCloudFavoriteSongs() => invalidated++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<BuildContext> _context(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  return tester.element(find.byType(SizedBox));
}

void main() {
  test('歌单写进备份再读回，不含播放地址；旧备份没有歌单', () async {
    SharedPreferences.setMockInitialValues({});
    final temp = Directory.systemTemp.createTempSync('playlist_backup_test_');
    addTearDown(() => temp.deleteSync(recursive: true));
    final zip = File('${temp.path}/backup.zip');
    Future<AppBackup> roundTrip(List<PlaylistArchive> playlists) async {
      await AppBackup.write(
        target: zip,
        prefs: await SharedPreferences.getInstance(),
        groups: {},
        appVersion: '1',
        exportTime: DateTime(2026),
        playlists: playlists,
      );
      return AppBackup.open(zip, staging: Directory('${temp.path}/staging'));
    }

    final backup = await roundTrip([
      PlaylistArchive(
        name: '夜晚',
        isPrivate: true,
        gid: 'g1',
        songs: [
          _song('b2', title: 'A, "B"|C'),
          _song('a1'),
        ],
      ),
    ]);
    final files = ZipDecoder().decodeBytes(zip.readAsBytesSync());
    final manifest = utf8.decode(files.findFile('manifest.json')!.readBytes()!);
    final bytes = files.findFile('playlists/001 夜晚.csv')!.readBytes()!;
    // Excel 靠开头的 BOM 认出 UTF-8。
    expect(bytes.take(3), [0xEF, 0xBB, 0xBF]);
    final csv = utf8.decode(bytes);
    expect(csv, startsWith('Track name,Artist name,Album,'));
    expect(csv, contains('"A, ""B""|C",歌手,专辑,夜晚,200,b2,12,34\r\n'));
    // 自建歌单的编号带有用户 ID。
    expect(manifest + csv, isNot(contains('g1')));
    expect(manifest + csv, isNot(contains('secret')));
    final playlist = backup.playlists.single;
    expect(
      (playlist.name, playlist.isPrivate, playlist.collected),
      ('夜晚', true, false),
    );
    expect(playlist.songs.map((s) => s.id), ['b2', 'a1']);
    expect(playlist.songs.first.title, 'A, "B"|C');
    expect(playlist.songs.first.albumAudioId, '34');
    expect(playlist.songs.first.duration, const Duration(seconds: 200));

    // 空歌单、同名歌单与收藏歌单的编号都要保留。
    final others = (await roundTrip([
      const PlaylistArchive(name: '空', songs: []),
      PlaylistArchive(name: '空', songs: [_song('a')]),
      const PlaylistArchive(name: '收', gid: 'g', collected: true, songs: []),
    ])).playlists;
    expect(others.map((p) => p.songs.length), [0, 1, 0]);
    expect(others.map((p) => p.gid), [null, null, 'g']);

    expect((await roundTrip([])).playlists, isEmpty);
    await expectLater(
      roundTrip([
        PlaylistArchive(name: 'x', songs: [_song('a|1,b')]),
      ]),
      throwsA(isA<BackupFormatException>()),
    );
  });

  test('自建歌单比对名称，收藏的比对编号，每张只对应一次', () {
    PlaylistArchive archive(String name, {String? gid}) => PlaylistArchive(
      name: name,
      gid: gid,
      collected: gid != null,
      songs: const [],
    );
    final account = _Account([
      _brief('同名', listId: '0', gid: 'x', type: 1),
      _brief('同名', listId: '1'),
      _brief('改名了', listId: '3', gid: 'g3', type: 1),
    ]);
    final matches = matchPlaylists(account, [
      archive('同名'),
      archive('同名'),
      archive('收藏', gid: 'g3'),
      archive('改名了', gid: 'other'),
    ], account.playlists);
    expect(matches.map((m) => m?.listId), ['1', null, '3', null]);
  });

  testWidgets('新建歌单：分隔符换成全角，加完后还原顺序', (tester) async {
    final context = await _context(tester);
    final account = _Account();
    final archive = PlaylistArchive(
      name: '新',
      isPrivate: true,
      songs: [
        _song('B', title: 'x,y|z'),
        _song('a'),
        _song('b'),
      ],
    );
    var result = await restorePlaylist(context, account, archive);
    expect(result, (added: 2, ordered: true));
    expect(account.log, [
      'create 新 true',
      'add 99 歌|b|12|34,歌|a|12|34',
      'reorder 99 b a',
    ]);

    // 响应里没有编号时，从歌单列表里找；顺序失败不算整张失败。
    final other = _Account()
      ..createdId = null
      ..reorderFails = true;
    result = await restorePlaylist(
      context,
      other,
      PlaylistArchive(
        name: '新',
        songs: [
          _song('a', title: 'x,y|z'),
          _song('c'),
        ],
      ),
    );
    expect(result, (added: 2, ordered: false));
    expect(other.log.last, 'add 99 x，y｜z|a|12|34,歌|c|12|34');
  });

  testWidgets('已有的歌单只补缺少的歌曲；收藏的歌单重新收藏', (tester) async {
    final context = await _context(tester);
    final account = _Account()
      ..contents = {
        '5': [_song('A')],
      };
    final result = await restorePlaylist(
      context,
      account,
      PlaylistArchive(name: '旧', songs: [_song('a'), _song('b')]),
      existing: _brief('旧', listId: '5'),
    );
    expect(result.added, 1);
    expect(account.log, ['add 5 歌|b|12|34']);

    account.log.clear();
    const collected = PlaylistArchive(
      name: '别人的',
      gid: 'g',
      collected: true,
      songs: [],
    );
    await restorePlaylist(context, account, collected);
    await restorePlaylist(
      context,
      account,
      collected,
      existing: _brief('别人的', type: 1),
    );
    expect(account.log, ['collect g']);
  });

  testWidgets('导出页列出账号歌单，导入页预选有缺的并写回账号', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final messenger = tester.binding.defaultBinaryMessenger;
    const toast = MethodChannel('PonnamKarthik/fluttertoast');
    final toasts = <String>[];
    messenger.setMockMethodCallHandler(toast, (call) async {
      toasts.add('${(call.arguments as Map)['msg']}');
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(toast, null));
    bool? value(String title) => tester
        .widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, title))
        .value;

    final account = _Account([
      _brief('齐全', listId: '1', count: 1),
      _brief('收藏的', listId: '2', gid: 'g', type: 1, count: 3),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsBackupPage.export(
          categories: const [],
          playlistAccount: account,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('2 张'), findsOneWidget);
    expect(find.text('收藏 · 3 首'), findsOneWidget);
    expect(value('齐全'), isTrue);
    await tester.pumpWidget(const SizedBox());

    final temp = Directory.systemTemp.createTempSync('playlist_backup_test_');
    addTearDown(() => temp.deleteSync(recursive: true));
    final backup = (await tester.runAsync(() async {
      final zip = File('${temp.path}/backup.zip');
      await AppBackup.write(
        target: zip,
        prefs: await SharedPreferences.getInstance(),
        groups: {},
        appVersion: '1',
        exportTime: DateTime(2026),
        playlists: [
          PlaylistArchive(name: '齐全', songs: [_song('a')]),
          const PlaylistArchive(
            name: '收藏的',
            gid: 'g',
            collected: true,
            songs: [],
          ),
          PlaylistArchive(name: '没有的', songs: [_song('a')]),
          PlaylistArchive(name: '坏', songs: [_song('a')]),
        ],
      );
      return AppBackup.open(zip, staging: Directory('${temp.path}/staging'));
    }))!;
    final favorites = _Favorites();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<FavoritesProvider>.value(value: favorites),
          ChangeNotifierProvider(create: (_) => PlaylistCollectionNotifier()),
        ],
        child: MaterialApp(
          home: SettingsBackupPage.import(
            categories: const [],
            backup: backup,
            playlistAccount: account,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(value('齐全'), isFalse);
    expect(value('收藏的'), isFalse);
    expect(find.text('备份 0 首 · 已收藏'), findsOneWidget);
    expect(value('没有的'), isTrue);

    await tester.tap(find.widgetWithText(FilledButton, '导入所选内容'));
    await tester.pumpAndSettle();
    expect(find.textContaining('写入目前登录的酷狗账号'), findsOneWidget);
    await tester.tap(find.text('导入').last);
    for (var i = 0; i < 500 && !toasts.any((t) => t.startsWith('已导入')); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(account.log, ['create 没有的 false', 'add 99 歌|a|12|34']);
    expect(favorites.invalidated, 1);
    // 单张失败不影响其他歌单，并告诉用户是哪一张。
    final message = toasts.singleWhere((t) => t.startsWith('已导入'));
    expect(message, contains('1 张歌单（加入 1 首歌）'));
    expect(message, contains('「坏」不行'));
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(backup.dispose);
  });
}
