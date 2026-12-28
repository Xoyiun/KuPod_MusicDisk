import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/services/kugou_api/login_session_policy.dart';

void main() {
  group('failureCode：只有酷狗业务失败才值得检查登录态', () {
    test('外部原因与成功响应不触发', () {
      for (final body in <dynamic>[
        null,
        '<html>502 Bad Gateway</html>',
        // 本地服务的上游传输失败
        {'status': 0, 'msg': <String, dynamic>{}},
        // 本地服务忙
        {'error': 'local_server_busy', 'retryable': true},
        {'status': 1, 'error_code': 0},
      ]) {
        expect(LoginSessionPolicy.failureCode(body), isNull, reason: '$body');
      }
    });

    test('业务错误码与 status=2 触发', () {
      expect(
        LoginSessionPolicy.failureCode({'status': 0, 'error_code': 20018}),
        '20018',
      );
      expect(LoginSessionPolicy.failureCode({'error_code': '20017'}), '20017');
      expect(LoginSessionPolicy.failureCode({'status': 2}), 'status2');
    });
  });

  group('classifyProbe', () {
    SessionProbe probe(Map<String, dynamic>? body) =>
        LoginSessionPolicy.classifyProbe(body);

    test('外部原因', () {
      expect(probe(null), SessionProbe.external);
      expect(
        probe({'status': 0, 'msg': <String, dynamic>{}}),
        SessionProbe.external,
      );
    });

    test('明确失效', () {
      for (final body in <Map<String, dynamic>>[
        {'error_code': 20017},
        {'error_code': '20018'},
        {'status': 0, 'error_code': 51002},
        {'status': 2},
        {'status': '2'},
      ]) {
        expect(probe(body), SessionProbe.invalid, reason: '$body');
      }
    });

    test('其他错误码、空资料、空昵称都只算存疑', () {
      for (final body in <Map<String, dynamic>>[
        {'status': 0, 'error_code': 20010},
        {'error_code': 20028},
        {'status': 1, 'data': <String, dynamic>{}},
        {
          'status': 1,
          'data': {'nickname': '', 'pic': 'x'},
        },
      ]) {
        expect(probe(body), SessionProbe.ambiguous, reason: '$body');
      }
    });

    test('正常资料有效', () {
      expect(
        probe({
          'status': 1,
          'error_code': 0,
          'data': {'nickname': '用户'},
        }),
        SessionProbe.valid,
      );
    });
  });

  group('classifyRenewal', () {
    SessionRenewal renewal(Map<String, dynamic>? body) =>
        LoginSessionPolicy.classifyRenewal(body, userid: '7');

    test('只接受带有效 token 且属于同一账号的响应', () {
      expect(
        renewal({
          'status': 1,
          'data': {'token': 't', 'userid': 7},
        }),
        SessionRenewal.accepted,
      );
      for (final data in [
        {'token': 't', 'userid': 8},
        {'token': '', 'userid': 7},
        {'token': 'undefined', 'userid': 7},
        {'userid': 7},
      ]) {
        expect(
          renewal({'status': 1, 'data': data}),
          SessionRenewal.external,
          reason: '$data',
        );
      }
    });

    test('区分登录态被拒、其他业务拒绝与外部原因', () {
      expect(renewal({'error_code': 20018}), SessionRenewal.rejectedAuth);
      expect(renewal({'error_code': 20028}), SessionRenewal.rejectedOther);
      expect(renewal(null), SessionRenewal.external);
    });
  });
}
