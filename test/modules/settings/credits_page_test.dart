import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/modules/settings/credits_data.g.dart';
import 'package:kupod_musicdisk/modules/settings/credits_page.dart';
import 'package:m3e_core/m3e_core.dart' show M3ESegmentedItem;
import 'package:material_ui/material_ui.dart';

/// 模擬離線：所有頭像都下載失敗。
class _OfflineCacheManager implements BaseCacheManager {
  int requestCount = 0;

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) {
    requestCount++;
    return Stream<FileResponse>.error(StateError('offline'));
  }

  @override
  Future<void> removeFile(String key) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final cache = _OfflineCacheManager();
  setUpAll(() => CachedNetworkImageProvider.defaultCacheManager = cache);

  testWidgets('點倉庫行開倉庫、點人名行開個人主頁', (tester) async {
    final launched = <String>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'launch') {
        launched.add((call.arguments as Map)['url'] as String);
      }
      return true;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    await tester.pumpWidget(const MaterialApp(home: CreditsPage()));
    await tester.tap(find.text('KuPod_MusicDisk'));
    await tester.pump();
    await tester.tap(find.text('@Xoyiun'));
    await tester.pump();
    expect(launched, [
      'https://github.com/Xoyiun/KuPod_MusicDisk',
      'https://github.com/Xoyiun',
    ]);

    await tester.scrollUntilVisible(
      find.text(kCreditRepos.last.path.split('/').last),
      600,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 200,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('只有倉庫擁有者用主色底強調', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: CreditsPage()));
    final colors = Theme.of(
      tester.element(find.byType(CreditsPage)),
    ).colorScheme;
    Color? colorOf(String text) => tester
        .widget<M3ESegmentedItem>(
          find.ancestor(
            of: find.text(text),
            matching: find.byType(M3ESegmentedItem),
          ),
        )
        .color;
    expect(colorOf('@Xoyiun'), colors.primaryContainer);
    expect(colorOf('KuPod_MusicDisk'), isNull);
    expect(colorOf('@zzyoxml'), isNull);
  });

  test('每個倉庫都列出擁有者', () {
    for (final repo in kCreditRepos) {
      final owner = repo.path.split('/').first.toLowerCase();
      expect(
        repo.people.where((person) => person.login?.toLowerCase() == owner),
        hasLength(1),
        reason: repo.path,
      );
    }
  });

  test('本專案與上游依序排最前，其餘倉庫按首字母排', () {
    final names = [
      for (final repo in kCreditRepos) repo.path.split('/').last.toLowerCase(),
    ];
    expect(kCreditRepos.take(2).map((repo) => repo.path), [
      'Xoyiun/KuPod_MusicDisk',
      'zzyoxml/md3Music',
    ]);
    expect(names.skip(2), orderedEquals(names.skip(2).toList()..sort()));
  });

  testWidgets('頭像只在捲到時下載，下載失敗就用預設頭像', (tester) async {
    cache.requestCount = 0;
    imageCache.clear();
    await tester.pumpWidget(const MaterialApp(home: CreditsPage()));
    await tester.pumpAndSettle();
    expect(cache.requestCount, inInclusiveRange(1, 30));
    final item = find.ancestor(
      of: find.text('@Xoyiun'),
      matching: find.byType(M3ESegmentedItem),
    );
    expect(
      find.descendant(
        of: item,
        matching: find.image(
          const AssetImage('assets/images/credits_default_avatar.png'),
        ),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('未連結帳號的提交者用預設頭像且不能點', (tester) async {
    final person = kCreditRepos.first.people.firstWhere(
      (person) => person.login == null,
    );
    final anonymous = find.text(person.name);
    await tester.pumpWidget(const MaterialApp(home: CreditsPage()));
    await tester.scrollUntilVisible(
      anonymous,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    final item = find.ancestor(
      of: anonymous,
      matching: find.byType(M3ESegmentedItem),
    );
    expect(
      find.descendant(of: item, matching: find.text('非 GitHub 帳號')),
      findsOneWidget,
    );
    expect(tester.widget<M3ESegmentedItem>(item).onTap, isNull);
    final image = tester.widget<Image>(
      find.descendant(of: item, matching: find.byType(Image)),
    );
    expect(
      (image.image as AssetImage).assetName,
      'assets/images/credits_default_avatar.png',
    );
    expect(
      image.color,
      Theme.of(tester.element(item)).colorScheme.secondaryContainer,
    );
    await rootBundle.load('assets/images/credits_default_avatar.png');
  });

  test('有帳號的人才有連結與 GitHub 頭像', () {
    for (final person in kCreditRepos.expand((repo) => repo.people)) {
      if (person.login == null) {
        expect(person.url, isNull, reason: person.name);
        expect(person.avatar, isNull, reason: person.name);
        continue;
      }
      expect(person.url, isNotNull, reason: person.login);
      final uri = Uri.parse(person.avatar!);
      expect(uri.scheme, 'https', reason: person.login);
      expect(uri.host, 'avatars.githubusercontent.com', reason: person.login);
      expect(uri.queryParameters['s'], '96', reason: person.login);
    }
  });

  test('鳴謝名單與 README 的致谢、贡献者一致', () {
    final readme = File('README.md').readAsStringSync();
    final linked = RegExp(r'https://github\.com/([\w.-]+(?:/[\w.-]+)?)')
        .allMatches(
          readme.substring(readme.indexOf('## 🤝'), readme.indexOf('## 📄')),
        )
        .map((m) => m[1]!)
        .toSet();
    final repos = kCreditRepos.map((repo) => repo.path).toSet();
    final people = kCreditRepos
        .expand((repo) => repo.people)
        .map((person) => person.login)
        .nonNulls
        .toSet();
    // 本專案與上游不列在 README 的致谢段落。
    expect(
      repos.difference({'Xoyiun/KuPod_MusicDisk', 'zzyoxml/md3Music'}),
      linked.where((path) => path.contains('/')).toSet(),
    );
    expect(people, containsAll(linked.where((path) => !path.contains('/'))));
  });
}
