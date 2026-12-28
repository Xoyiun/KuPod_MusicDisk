import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../../main.dart' show appNavigatorKey;
import '../../providers/kugou_provider.dart';
import '../../modules/user/kugou_account_expired_dialog.dart';
import '../../services/kugou_api/kugou_api_client.dart';

/// 登录态维护：每日续期 + 过期提示。
///
/// - 登录是否失效由**请求失败**触发检查（见 [KugouApiClient.sessionExpiredUserid]），
///   这里只监听结论并弹窗，不做轮询检查；
/// - 定时器只负责 App 长时间不关时的每日续期，当天已续期则不发请求；
/// - 定时器不随前后台切换而停止（音乐 App 常在后台播放），但弹窗只在前台显示；
///   后台期间发现过期先记下，回前台后再补弹一次；
/// - 无网络/未知业务结果不弹窗；
/// - 不缓存 BuildContext，弹窗时实时取根 Navigator 的 context。
class LoginExpiryMonitor with WidgetsBindingObserver {
  LoginExpiryMonitor._();

  static final LoginExpiryMonitor instance = LoginExpiryMonitor._();

  static const Duration checkInterval = Duration(minutes: 10);

  Timer? _timer;
  bool _attached = false;
  bool _appForeground = true;
  bool _renewing = false;

  /// 后台检查发现问题但当时不在前台，记下 userid，回前台后补弹一次。
  String? _pendingDialogUserid;

  /// 在应用首帧后调用，启动定时续期并监听过期。重复调用幂等。
  void attach() {
    if (_attached) return;
    _attached = true;
    final state = WidgetsBinding.instance.lifecycleState;
    _appForeground = state == null || _isForegroundState(state);
    WidgetsBinding.instance.addObserver(this);
    // 从挂载时刻起算，首次在完整一个周期之后（启动时另有续期）。
    _timer?.cancel();
    _timer = Timer.periodic(checkInterval, (_) => unawaited(_renewIfDue()));
    KugouApiClient().sessionExpiredUserid.addListener(_onSessionExpired);
    // 启动早期（挂载前）就已确认失效的，在这里补提示。
    _onSessionExpired();
  }

  /// 请求失败后的检查确认当前账号需要重新登录。
  void _onSessionExpired() {
    final uid = KugouApiClient().sessionExpiredUserid.value;
    if (uid == null) {
      _pendingDialogUserid = null;
      return;
    }
    if (_appForeground) {
      unawaited(_showDialogIfCurrent(uid));
    } else {
      _pendingDialogUserid = uid;
    }
  }

  /// 应用销毁时调用，停止定时器并注销观察者。
  void detach() {
    if (!_attached) return;
    _attached = false;
    _timer?.cancel();
    _timer = null;
    WidgetsBinding.instance.removeObserver(this);
    KugouApiClient().sessionExpiredUserid.removeListener(_onSessionExpired);
    _pendingDialogUserid = null;
  }

  static bool _isForegroundState(AppLifecycleState state) =>
      state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = _isForegroundState(state);
    if (foreground == _appForeground) return;
    _appForeground = foreground;
    if (foreground) unawaited(_flushPendingDialog());
  }

  Future<void> _renewIfDue() async {
    if (!_attached || _renewing) return;
    _renewing = true;
    try {
      final ctx = appNavigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      final kugou = ctx.read<KugouProvider>();

      final uid = kugou.userid;
      if (uid == null || uid.isEmpty) return;
      final account = kugou.currentAccount;
      if (account == null || account.userid != uid) return;
      // 已标记为过期的账号：此前已提示过（或用户正在处理），不再重复检查/弹窗。
      if (account.expired) return;
      final expired = await kugou.renewSessionIfDue();
      if (!expired || !_attached) return;

      // 后台期间不弹窗，记下来回前台补弹；前台则立即复用原弹窗。
      if (_appForeground) {
        await _showDialogIfCurrent(uid);
      } else {
        _pendingDialogUserid = uid;
      }
    } finally {
      _renewing = false;
    }
  }

  Future<void> _flushPendingDialog() async {
    final uid = _pendingDialogUserid;
    if (uid == null || !_attached || !_appForeground) return;
    _pendingDialogUserid = null;
    await _showDialogIfCurrent(uid);
  }

  Future<void> _showDialogIfCurrent(String uid) async {
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    final kugou = ctx.read<KugouProvider>();
    if (kugou.userid != uid) return; // 期间已切换账号，不弹旧账号的提示
    final account = kugou.currentAccount;
    if (account == null || account.userid != uid || !account.expired) return;
    await showExpiredAccountDialog(ctx, account, kugou);
  }
}
