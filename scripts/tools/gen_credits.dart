// 產生鳴謝頁的靜態資料：從 GitHub 抓公開名字與頭像，寫進倉庫一起打包。
// App 執行時不連網；名單或頭像要更新時，改下面的名單後重跑並提交結果：
//   dart run scripts/tools/gen_credits.dart
import 'dart:convert';
import 'dart:io';

/// 上游倉庫，固定排第一；底下的人與順序照 GitHub 的貢獻者名單。
const _upstream = (path: 'zzyoxml/md3Music', note: '本應用衍生自此專案 · AGPL-3.0');

/// 參考的開源倉庫，與 README「致谢」同步；底下只列擁有者。
/// 這裡的順序不影響頁面，產生時會按倉庫名首字母排。
const List<({String path, String note})> _references = [
  (path: 'hoowhoami/EchoMusic', note: 'UI 設計與架構參考'),
  (path: 'MakcRe/KuGouMusicApi', note: 'API 代理服務'),
  (path: 'amll-dev/applemusic-like-lyrics', note: 'Apple Music 風格逐字歌詞渲染參考'),
  (path: 'tomakino/lyricon', note: '桌面歌詞 Provider'),
  (path: 'HChenX/SuperLyric', note: '系統級即時歌詞'),
  (path: 'limczhh/LyricInfo', note: '藍牙歌詞推送參考'),
  (path: 'Replica0110/Lyrico', note: '本地音樂標籤編輯協作'),
  (path: 'Andrea-lyz/ColorOS-Live-Lyrics-Bridge', note: 'ColorOS 息屏歌詞橋接'),
  (path: 'liz963/AM-Lyrics-for-Flyme', note: 'Flyme 狀態列歌詞機制驗證'),
  (path: 'linjunyou04/FlymeLyricBridge', note: 'Flyme 狀態列歌詞機制驗證'),
  (path: 'Mudit200408/m3e_core', note: 'MD3E UI 核心庫'),
  (path: 'fabric-apps/m3_expressive', note: 'MD3E 補充元件'),
  (path: 'chen08209/prism_ui', note: '液態玻璃 UI 元件庫'),
  (path: 'jordond/MaterialKolor', note: 'Material Design 3 動態配色'),
  (path: 'tiny-http/tiny-http', note: 'Rust HTTP 伺服器'),
  (path: 'algesten/ureq', note: 'Rust HTTP 用戶端'),
  (path: 'Ma145/decent-player', note: 'USB 獨占音訊輸出'),
  (path: 'Shiqi-SQ/infplayer', note: 'AutoMix 無縫過渡參考'),
  (path: 'fabio-sim/Depth-Anything-ONNX', note: '深度估計模型匯出與推理參考'),
  (path: 'wwd0103/ShengChao', note: '3D 景深封面實作參考'),
  (path: 'Picsart-AI-Research/MI-GAN', note: '3D 景深封面補全模型'),
  (path: 'baishu136/myune_music_android', note: '歌詞字內漸變與流動背景參考'),
  (path: 'Nevodev/Pear-Wall', note: '梨形網格流光背景 · Apache-2.0'),
  (path: 'WXRIW/Lyricify-Backgrounds', note: '梨形網格預設控制點 · Apache-2.0'),
  (path: 'Yos-X/FlamingoSank', note: '系統播控中心喚起參考 · GPL-3.0'),
  (path: 'Moriafly/media-kit', note: '小米妙播可用性探測參考'),
  (path: 'mardous/BoomingMusic', note: '播控面板啟動回退參考'),
  (path: 'rukamori/ArchiveTune', note: '播控面板啟動回退參考'),
];

const _avatarDir = 'assets/images/credits';
const _output = 'lib/modules/settings/credits_data.g.dart';

typedef _Person = ({
  String login,
  String name,
  String url,
  String file,
  List<int> bytes,
});

Future<(List<int>, ContentType?)> _get(HttpClient client, Uri uri) async {
  final response = await (await client.getUrl(uri)).close();
  final bytes = [await for (final chunk in response) ...chunk];
  if (response.statusCode != 200) {
    throw HttpException('HTTP ${response.statusCode}', uri: uri);
  }
  return (bytes, response.headers.contentType);
}

Future<_Person> _fetch(HttpClient client, String login) async {
  final (body, _) = await _get(
    client,
    Uri(
      scheme: 'https',
      host: 'api.github.com',
      pathSegments: ['users', login],
    ),
  );
  final user = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
  final avatar = Uri.parse(user['avatar_url'] as String);
  final (bytes, type) = await _get(
    client,
    avatar.replace(queryParameters: {...avatar.queryParameters, 's': '128'}),
  );
  final extension = switch (type?.subType) {
    'png' => 'png',
    'jpeg' => 'jpg',
    'gif' => 'gif',
    'webp' => 'webp',
    final other => throw FormatException('$login 的頭像格式不支援：$other'),
  };
  final canonical = user['login'] as String;
  final name = (user['name'] as String?)?.trim() ?? '';
  return (
    login: canonical,
    name: name.isEmpty ? canonical : name,
    // 機器人的主頁不在 /<login>，一律用 GitHub 給的網址。
    url: user['html_url'] as String,
    file:
        '${canonical.toLowerCase().replaceAll(RegExp(r'[^a-z0-9-]'), '_')}'
        '.$extension',
    bytes: bytes,
  );
}

/// GitHub 貢獻者名單，順序即 GitHub 的順序（依提交數）。
Future<List<String>> _contributors(HttpClient client, String repo) async {
  final (body, _) = await _get(
    client,
    Uri.https('api.github.com', '/repos/$repo/contributors', {
      'per_page': '100',
    }),
  );
  return [
    for (final user in jsonDecode(utf8.decode(body)) as List)
      (user as Map<String, dynamic>)['login'] as String,
  ];
}

String _repoName(String path) => path.split('/').last.toLowerCase();

String _quote(String value) {
  final escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll(RegExp(r'\s+'), ' ');
  return "'$escaped'";
}

Future<void> main() async {
  final client = HttpClient()..userAgent = 'dart';
  final references = [..._references]
    ..sort((a, b) => _repoName(a.path).compareTo(_repoName(b.path)));
  // 全部抓齊才動檔案，中途失敗不會留下半套資料。
  final List<({String path, String note, List<String> people})> repos;
  final Map<String, _Person> people;
  try {
    repos = [
      (
        path: _upstream.path,
        note: _upstream.note,
        people: await _contributors(client, _upstream.path),
      ),
      for (final repo in references)
        (
          path: repo.path,
          note: repo.note,
          people: [repo.path.split('/').first],
        ),
    ];
    final logins = {for (final repo in repos) ...repo.people}.toList();
    final fetched = await Future.wait([
      for (final login in logins) _fetch(client, login),
    ]);
    people = Map.fromIterables(logins, fetched);
  } finally {
    client.close(force: true);
  }

  final directory = Directory(_avatarDir)..createSync(recursive: true);
  final keep = {for (final person in people.values) person.file};
  for (final file in directory.listSync().whereType<File>()) {
    if (!keep.contains(file.uri.pathSegments.last)) file.deleteSync();
  }
  final out = StringBuffer()
    ..writeln('// GENERATED FILE — 請勿手改。')
    ..writeln('// 重新產生：dart run scripts/tools/gen_credits.dart')
    ..writeln()
    ..writeln('typedef CreditPerson =')
    ..writeln('    ({String login, String name, String url, String avatar});')
    ..writeln('typedef CreditRepo =')
    ..writeln('    ({String path, String note, List<CreditPerson> people});')
    ..writeln()
    ..writeln('const List<CreditRepo> kCreditRepos = [');
  for (final repo in repos) {
    out
      ..writeln('  (')
      ..writeln('    path: ${_quote(repo.path)},')
      ..writeln('    note: ${_quote(repo.note)},')
      ..writeln('    people: [');
    for (final login in repo.people) {
      final person = people[login]!;
      File('$_avatarDir/${person.file}').writeAsBytesSync(person.bytes);
      out
        ..writeln('      (')
        ..writeln('        login: ${_quote(person.login)},')
        ..writeln('        name: ${_quote(person.name)},')
        ..writeln('        url: ${_quote(person.url)},')
        ..writeln("        avatar: '$_avatarDir/${person.file}',")
        ..writeln('      ),');
    }
    out
      ..writeln('    ],')
      ..writeln('  ),');
  }
  out.writeln('];');
  File(_output).writeAsStringSync(out.toString());
  stdout.writeln('已寫入 ${repos.length} 個倉庫、${keep.length} 個人');
}
