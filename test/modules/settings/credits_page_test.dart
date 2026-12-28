import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/modules/settings/credits_data.g.dart';
import 'package:kupod_musicdisk/modules/settings/credits_page.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
    await tester.tap(find.text('md3Music'));
    await tester.pump();
    await tester.tap(find.text('@zzyoxml'));
    await tester.pump();
    expect(launched, [
      'https://github.com/zzyoxml/md3Music',
      'https://github.com/zzyoxml',
    ]);

    await tester.scrollUntilVisible(
      find.text(kCreditRepos.last.path.split('/').last),
      600,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
  });

  test('上游排第一，其餘倉庫按首字母排', () {
    final names = [
      for (final repo in kCreditRepos) repo.path.split('/').last.toLowerCase(),
    ];
    expect(kCreditRepos.first.path, 'zzyoxml/md3Music');
    expect(names.skip(1), orderedEquals(names.skip(1).toList()..sort()));
  });

  test('每個頭像都已打包', () async {
    for (final person in kCreditRepos.expand((repo) => repo.people)) {
      final data = await rootBundle.load(person.avatar);
      expect(data.lengthInBytes, greaterThan(0), reason: person.login);
    }
  });

  test('鳴謝名單與 README 的致谢、贡献者一致', () {
    final readme = File('README.md').readAsStringSync();
    final linked =
        RegExp(r'https://github\.com/([\w.-]+(?:/[\w.-]+)?)')
            .allMatches(
              readme.substring(
                readme.indexOf('## 🤝'),
                readme.indexOf('## 📄'),
              ),
            )
            .map((m) => m[1]!)
            .toSet();
    final repos = kCreditRepos.map((repo) => repo.path).toSet();
    final people = kCreditRepos
        .expand((repo) => repo.people)
        .map((person) => person.login)
        .toSet();
    // 上游倉庫在 README 開頭說明，不在致谢段落。
    expect(
      repos.difference({'zzyoxml/md3Music'}),
      linked.where((path) => path.contains('/')).toSet(),
    );
    expect(people, containsAll(linked.where((path) => !path.contains('/'))));
  });
}
