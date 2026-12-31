// 產生鳴謝頁的靜態名單：從 GitHub 抓公開名字與頭像網址，寫進倉庫一起打包。
// 頭像由 App 在捲到時才下載；名單要更新時，改下面的名單後重跑並提交結果：
//   dart run scripts/tools/gen_credits.dart
import 'dart:convert';
import 'dart:io';

/// 本專案與上游，依此順序固定排最前；底下的人與順序照各自的 GitHub 貢獻者名單。
const List<({String path, String note})> _projects = [
  (path: 'Xoyiun/KuPod_MusicDisk', note: '本專案 · AGPL-3.0'),
  (path: 'zzyoxml/md3Music', note: '本應用衍生自此專案 · AGPL-3.0'),
];

/// 參考的開源倉庫，與 README「致谢」同步；底下同樣列出全部貢獻者。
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

const _output = 'lib/modules/settings/credits_data.g.dart';

/// GitHub API 回傳的使用者物件；未連結帳號的提交者只有 name，沒有 login。
typedef _User = Map<String, dynamic>;

typedef _Person = ({String? login, String name, String? url, String? avatar});

Future<Object?> _get(HttpClient client, Uri uri) async {
  final response = await (await client.getUrl(uri)).close();
  final bytes = [await for (final chunk in response) ...chunk];
  if (response.statusCode != 200) {
    throw HttpException('HTTP ${response.statusCode}', uri: uri);
  }
  return jsonDecode(utf8.decode(bytes));
}

/// GitHub 貢獻者名單，順序即 GitHub 的順序（依提交數）。
/// 沒連結帳號的提交者也列入；同一人用多個帳號或 email 視為多個身分，不合併。
Future<List<_User>> _contributors(HttpClient client, String repo) async {
  final users = <_User>[];
  for (var page = 1; ; page++) {
    final body = await _get(
      client,
      Uri.https('api.github.com', '/repos/$repo/contributors', {
        'anon': '1',
        'per_page': '100',
        'page': '$page',
      }),
    );
    final batch = (body as List).cast<Map<String, dynamic>>();
    users.addAll(batch);
    if (batch.length < 100) break;
  }
  // 名單依提交數排，組織等沒有提交紀錄的擁有者不在其中，補在最後。
  final owner = repo.split('/').first;
  final listed = users.any(
    (user) => (user['login'] as String?)?.toLowerCase() == owner.toLowerCase(),
  );
  return [...users, if (!listed) await _owner(client, owner)];
}

/// 從公開頭像網址的轉址取得擁有者資料，不占用 API 次數。
Future<_User> _owner(HttpClient client, String login) async {
  final uri = Uri.https('github.com', '/$login.png');
  final response = await (await client.getUrl(uri)).close();
  await response.drain<void>();
  if (response.statusCode != 200 || response.redirects.isEmpty) {
    throw HttpException('找不到 $login 的頭像', uri: uri);
  }
  return {
    'login': login,
    'html_url': 'https://github.com/$login',
    'avatar_url': '${response.redirects.last.location}',
  };
}

Future<String?> _displayName(HttpClient client, String login) async {
  final user = await _get(
    client,
    Uri(
      scheme: 'https',
      host: 'api.github.com',
      pathSegments: ['users', login],
    ),
  );
  return (user as _User)['name'] as String?;
}

_Person _person(_User user, Map<String, String?> names) {
  final login = user['login'] as String?;
  if (login == null) {
    return (login: null, name: user['name'] as String, url: null, avatar: null);
  }
  final avatar = Uri.parse(user['avatar_url'] as String);
  final name = names[login]?.trim() ?? '';
  return (
    login: login,
    name: name.isEmpty ? login : name,
    // 機器人的主頁不在 /<login>，一律用 GitHub 給的網址。
    url: user['html_url'] as String,
    // 顯示 40dp，96 像素足夠。
    avatar:
        '${avatar.replace(queryParameters: {...avatar.queryParameters, 's': '96'})}',
  );
}

String _repoName(String path) => path.split('/').last.toLowerCase();

String _quote(String? value) {
  if (value == null) return 'null';
  final escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll(RegExp(r'\s+'), ' ');
  return "'$escaped'";
}

Future<void> main() async {
  final client = HttpClient()
    ..userAgent = 'dart'
    ..maxConnectionsPerHost = 8;
  final references = [..._references]
    ..sort((a, b) => _repoName(a.path).compareTo(_repoName(b.path)));
  // 全部抓齊才動檔案，中途失敗不會留下半套資料。
  final List<({String path, String note, List<_Person> people})> repos;
  try {
    final sources = [..._projects, ...references];
    final lists = await Future.wait([
      for (final repo in sources) _contributors(client, repo.path),
    ]);
    // 顯示名稱要逐人查詢，未登入的 GitHub API 每小時只有 60 次，
    // 所以只查本專案與上游的人，其餘用帳號名。
    final logins = {
      for (final list in lists.take(_projects.length))
        for (final user in list) ?(user['login'] as String?),
    }.toList();
    final names = Map.fromIterables(
      logins,
      await Future.wait([
        for (final login in logins) _displayName(client, login),
      ]),
    );
    repos = [
      for (final (index, repo) in sources.indexed)
        (
          path: repo.path,
          note: repo.note,
          people: [for (final user in lists[index]) _person(user, names)],
        ),
    ];
  } finally {
    client.close(force: true);
  }

  final out = StringBuffer()
    ..writeln('// GENERATED FILE — 請勿手改。')
    ..writeln('// 重新產生：dart run scripts/tools/gen_credits.dart')
    ..writeln()
    ..writeln('/// login、url、avatar 為 null 表示提交者沒有連結 GitHub 帳號。')
    ..writeln('typedef CreditPerson =')
    ..writeln(
      '    ({String? login, String name, String? url, String? avatar});',
    )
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
    for (final person in repo.people) {
      out
        ..writeln('      (')
        ..writeln('        login: ${_quote(person.login)},')
        ..writeln('        name: ${_quote(person.name)},')
        ..writeln('        url: ${_quote(person.url)},')
        ..writeln('        avatar: ${_quote(person.avatar)},')
        ..writeln('      ),');
    }
    out
      ..writeln('    ],')
      ..writeln('  ),');
  }
  out.writeln('];');
  File(_output).writeAsStringSync(out.toString());
  final entries = repos.expand((repo) => repo.people);
  stdout.writeln(
    '已寫入 ${repos.length} 個倉庫、'
    '${entries.map((person) => person.login).nonNulls.toSet().length} 個帳號、'
    '${entries.where((person) => person.login == null).length} 筆未連結帳號',
  );
}
