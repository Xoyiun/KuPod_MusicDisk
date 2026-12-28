/// 一次登录态检查的最终结论。
enum LoginSessionState {
  /// 当前 token 有效，失败另有原因。
  valid,

  /// 原 token 已失效或临近失效，已换成新 token。
  renewed,

  /// 确定失效且续期被拒，需要重新登录。
  expired,

  /// 外部原因（网络/本地服务）或证据不足，不下结论。
  unknown,
}

/// `/user/detail` 探测结果。
enum SessionProbe { valid, invalid, ambiguous, external }

/// `/login/token` 续期响应分类。
enum SessionRenewal { accepted, rejectedAuth, rejectedOther, external }

/// 登录态相关响应的纯判定逻辑。
///
/// 原则：没有酷狗业务结论（断网、超时、本地服务忙、上游传输失败）一律算外部原因。
class LoginSessionPolicy {
  const LoginSessionPolicy._();

  /// 明确指向登录态失效的错误码。20010 在酷狗多数接口是「参数错误」，不能算。
  static const Set<int> _authCodes = {20017, 20018, 51002};

  static int? _asInt(dynamic value) => switch (value) {
    final num n => n.toInt(),
    final String s => int.tryParse(s.trim()),
    _ => null,
  };

  static bool _saysInvalid(Map<dynamic, dynamic> body) =>
      _authCodes.contains(_asInt(body['error_code'])) ||
      _asInt(body['status']) == 2;

  /// 失败响应是否带有酷狗的业务结论，值得检查一次登录态。
  /// 返回失败标识；null 表示请求成功或属于外部原因。
  static String? failureCode(dynamic body) {
    if (body is! Map) return null;
    final code = _asInt(body['error_code']);
    if (code != null && code != 0) return '$code';
    if (_asInt(body['status']) == 2) return 'status2';
    return null;
  }

  static SessionProbe classifyProbe(Map<String, dynamic>? body) {
    if (body == null) return SessionProbe.external;
    if (_saysInvalid(body)) return SessionProbe.invalid;
    if (failureCode(body) != null) return SessionProbe.ambiguous;
    if (_asInt(body['status']) != 1) return SessionProbe.external;
    final data = body['data'];
    if (data is! Map || data.isEmpty) return SessionProbe.ambiguous;
    // 「成功」但昵称为空：正常账号不会如此，不能据此认定 token 有效。
    if (data.containsKey('nickname') &&
        (data['nickname']?.toString().trim() ?? '').isEmpty) {
      return SessionProbe.ambiguous;
    }
    return SessionProbe.valid;
  }

  static SessionRenewal classifyRenewal(
    Map<String, dynamic>? body, {
    required String userid,
  }) {
    if (body == null) return SessionRenewal.external;
    if (_saysInvalid(body)) return SessionRenewal.rejectedAuth;
    if (failureCode(body) != null) return SessionRenewal.rejectedOther;
    if (_asInt(body['status']) != 1) return SessionRenewal.external;
    final data = body['data'];
    if (data is! Map) return SessionRenewal.external;
    final token = data['token'];
    if (token is! String || token.isEmpty || token == 'undefined') {
      return SessionRenewal.external;
    }
    if (data['userid']?.toString() != userid) return SessionRenewal.external;
    return SessionRenewal.accepted;
  }
}
