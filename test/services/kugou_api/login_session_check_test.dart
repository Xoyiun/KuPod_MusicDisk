import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_api_client.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_endpoints.dart';
import 'package:kupod_musicdisk/services/kugou_api/login_session_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test_helpers/fake_secure_storage.dart';

const _expired = {'status': 0, 'error_code': 20018, 'data': null};
const _profile = {
  'status': 1,
  'error_code': 0,
  'data': {'nickname': '用户'},
};
const _renewed = {
  'status': 1,
  'error_code': 0,
  'data': {'token': 'new', 'userid': 7, 'vip_token': 'vip-new'},
};

/// 按 token 决定响应的假服务端。
class _Server implements HttpClientAdapter {
  final Set<String> validTokens = {};
  Map<String, dynamic> renewal = _expired;
  bool offline = false;
  Completer<void>? renewalGate;
  final List<String> paths = [];

  int count(String path) => paths.where((p) => p == path).length;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    paths.add(path);
    if (offline) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );
    }
    final auth = options.headers['Authorization'] as String? ?? '';
    final token = RegExp('token=([^;]*)').firstMatch(auth)?.group(1);
    final valid = validTokens.contains(token);
    if (path == KugouEndpoints.loginToken) {
      expect(options.uri.query, isNot(contains('token=')));
      await renewalGate?.future;
      return _json(renewal);
    }
    if (path == KugouEndpoints.userDetail) {
      return _json(valid ? _profile : _expired);
    }
    if (path == KugouEndpoints.songUrl && valid) {
      return _json({
        'status': 1,
        'data': {'url': 'http://song/$token', 'quality': '128'},
      });
    }
    if (path == KugouEndpoints.searchSuggest) {
      // 与登录态无关的业务失败
      return _json({'status': 0, 'error_code': 31863});
    }
    return _json(_expired);
  }

  ResponseBody _json(Map<String, dynamic> body) => ResponseBody.fromString(
    jsonEncode(body),
    body['status'] == 1 ? 200 : 502,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final client = KugouApiClient();
  late _Server server;
  late HttpClientAdapter originalAdapter;
  late String originalBaseUrl;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    installFakeSecureStorage();
    KugouApiClient.markServerReady();
    await client.clearCookies();
    server = _Server();
    originalAdapter = client.dio.httpClientAdapter;
    originalBaseUrl = KugouEndpoints.baseUrl;
    client.dio.httpClientAdapter = server;
    client.updateBaseUrl('http://127.0.0.1:1');
    await client.setLoginCookies('old', '7', vipToken: 'vip-old');
  });

  tearDown(() async {
    await client.clearCookies();
    client.dio.httpClientAdapter = originalAdapter;
    client.updateBaseUrl(originalBaseUrl);
    client.sessionNow = DateTime.now;
    uninstallFakeSecureStorage();
  });

  test('App 连续开着：每天续期一次；断网不算，恢复后补上', () async {
    int renewals() => server.count(KugouEndpoints.loginToken);
    var now = DateTime(2030, 1, 1, 9);
    client.sessionNow = () => now;
    server
      ..validTokens.addAll({'old', 'new'})
      ..renewal = _renewed;

    await client.renewSessionOnLaunch();
    expect(renewals(), 1);
    final requests = server.paths.length;
    await client.renewSessionIfDue();
    expect(server.paths.length, requests, reason: '当天已续期，不发任何请求');

    now = DateTime(2030, 1, 2, 0, 5);
    server.offline = true;
    expect(
      await client.renewSessionIfDue(),
      LoginSessionState.unknown,
    );
    server.offline = false;
    final before = renewals();
    expect(
      await client.renewSessionIfDue(),
      LoginSessionState.renewed,
    );
    expect(renewals(), before + 1);
    await client.renewSessionIfDue();
    expect(renewals(), before + 1);
  });

  test('token 失效：自动续期、保存新凭证，不提示也不改登录时间', () async {
    server
      ..validTokens.add('new')
      ..renewal = _renewed;
    final loginTime = client.savedAccounts.single.loginTime;

    expect(await client.verifySession(), LoginSessionState.renewed);

    expect(client.token, 'new');
    expect(client.vipToken, 'vip-new');
    expect(client.sessionExpiredUserid.value, isNull);
    expect(client.savedAccounts.single.loginTime, loginTime);
    // 已落盘：重新读取存储仍是新 token
    expect(await client.switchToUser('7'), isTrue);
    expect(client.token, 'new');
  });

  test('续期被拒：标记过期并通知，同一 token 的后续失败不再检查', () async {
    expect(await client.verifySession(), LoginSessionState.expired);
    expect(client.sessionExpiredUserid.value, '7');
    expect(client.savedAccounts.single.expired, isTrue);

    final checks = server.count(KugouEndpoints.userDetail);
    await client.getSearchSuggest('x');
    expect(server.count(KugouEndpoints.userDetail), checks);

    await client.setLoginCookies('again', '7');
    expect(client.sessionExpiredUserid.value, isNull);
    expect(client.savedAccounts.single.expired, isFalse);
  });

  test('续期得到的新 token 不可用：保留旧凭证并要求重新登录', () async {
    server.renewal = _renewed;
    expect(await client.verifySession(), LoginSessionState.expired);
    expect(client.token, 'old');
  });

  test('断网不触发检查，主动检查也不下结论', () async {
    server.offline = true;
    await client.getSearchSuggest('x');
    expect(server.count(KugouEndpoints.userDetail), 0);

    expect(await client.verifySession(), LoginSessionState.unknown);
    expect(client.savedAccounts.single.expired, isFalse);
    expect(client.sessionExpiredUserid.value, isNull);
  });

  test('登录有效时，同一种业务失败只检查一次', () async {
    server.validTokens.add('old');
    await client.getSearchSuggest('a');
    expect(await client.verifySession(), LoginSessionState.valid);
    final checks = server.count(KugouEndpoints.userDetail);
    expect(checks, 1);

    await client.getSearchSuggest('b');
    await pumpEventQueue();
    expect(server.count(KugouEndpoints.userDetail), checks);
    expect(server.count(KugouEndpoints.loginToken), 0);
  });

  test('取链因 token 失效失败：续期后自动重试', () async {
    server
      ..validTokens.add('new')
      ..renewal = _renewed;
    final url = await client.getSongUrl('hash');
    expect(url?.url, 'http://song/new');
    expect(server.count(KugouEndpoints.loginToken), 1);
  });

  test('续期途中重新登录：不得用续期结果覆盖新登录', () async {
    server
      ..validTokens.addAll({'new', 'relogin'})
      ..renewal = _renewed
      ..renewalGate = Completer<void>();
    final check = client.verifySession();
    while (server.count(KugouEndpoints.loginToken) == 0) {
      await pumpEventQueue();
    }
    await client.setLoginCookies('relogin', '7');
    server.renewalGate!.complete();

    expect(await check, LoginSessionState.unknown);
    expect(client.token, 'relogin');
    expect(await client.switchToUser('7'), isTrue);
    expect(client.token, 'relogin');
  });

  test('启动续期被拒但现有 token 仍有效：保持登录', () async {
    server
      ..validTokens.add('old')
      ..renewal = {'status': 0, 'error_code': 20028};
    expect(await client.renewSessionOnLaunch(), LoginSessionState.valid);
    expect(client.token, 'old');
    expect(client.sessionExpiredUserid.value, isNull);
  });
}
