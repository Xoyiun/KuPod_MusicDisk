import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kupod_musicdisk/core/services/login_expiry_monitor.dart';
import 'package:kupod_musicdisk/data/models/kugou_account.dart';
import 'package:kupod_musicdisk/main.dart' show appNavigatorKey;
import 'package:kupod_musicdisk/providers/kugou_provider.dart';
import 'package:kupod_musicdisk/services/kugou_api/kugou_api_client.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 后台登录态检查的行为约束：
/// - 首帧 attach 后满 10 分钟才首次触发，刚打开 app 不触发（不误弹）；
/// - 只有「确定已过期」才提示，且同一账号只弹一次；
/// - 无网络/未知结果不弹窗；
/// - 当天登录过的账号不例外。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  tearDown(() => LoginExpiryMonitor.instance.detach());

  Future<void> pumpApp(WidgetTester tester, _FakeKugouProvider kugou) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<KugouProvider>.value(value: kugou),
        ],
        child: MaterialApp(
          navigatorKey: appNavigatorKey,
          home: const Scaffold(body: Text('根页面')),
        ),
      ),
    );
    await tester.pump();
  }

  void installToastMock() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('PonnamKarthik/fluttertoast'),
      (call) async => null,
    );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('PonnamKarthik/fluttertoast'),
        null,
      );
    });
  }

  testWidgets('刚打开不检查：未满 10 分钟不调用 check，也不弹窗', (tester) async {
    final kugou = _FakeKugouProvider();
    addTearDown(kugou.dispose);
    installToastMock();
    await pumpApp(tester, kugou);

    LoginExpiryMonitor.instance.attach();
    await tester.pump(const Duration(minutes: 9));
    expect(kugou.checkCalls, 0);
    expect(find.text('登录已过期'), findsNothing);

    // 满 10 分钟才触发首次检查；结束后 detach 取消周期定时器，避免 pending timer。
    await tester.pump(const Duration(minutes: 1));
    await tester.pump(Duration.zero);
    expect(kugou.checkCalls, 1);
    LoginExpiryMonitor.instance.detach();
  });

  testWidgets('确定过期才弹窗且只弹一次；无网络不弹', (tester) async {
    final kugou = _FakeKugouProvider();
    addTearDown(kugou.dispose);
    installToastMock();
    await pumpApp(tester, kugou);

    LoginExpiryMonitor.instance.attach();

    // t=10min：未知（无网络）→ 不弹窗
    kugou.expiredResult = null;
    await tester.pump(LoginExpiryMonitor.checkInterval);
    await tester.pumpAndSettle();
    expect(kugou.checkCalls, 1);
    expect(find.text('登录已过期'), findsNothing);

    // t=20min：确定过期 → 弹窗一次
    kugou.expiredResult = true;
    await tester.pump(LoginExpiryMonitor.checkInterval);
    // check() 是 async（await renewSessionIfDue），需要多 pump 几帧让弹窗落地。
    for (var i = 0; i < 5; i++) {
      await tester.pump(Duration.zero);
    }
    await tester.pumpAndSettle();
    expect(kugou.checkCalls, 2);
    expect(find.text('登录已过期'), findsOneWidget);

    // 用户暂不处理：下一个周期不再重复弹窗
    await tester.pump(LoginExpiryMonitor.checkInterval);
    await tester.pumpAndSettle();
    expect(find.text('登录已过期'), findsOneWidget);
    // 关掉弹窗，释放全局防重入标记，避免影响后续用例。
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    LoginExpiryMonitor.instance.detach();
  });

  testWidgets('当天登录过的账号同样续期，确定过期照样提示', (tester) async {
    final kugou = _FakeKugouProvider();
    addTearDown(kugou.dispose);
    installToastMock();
    kugou._accounts[0] = kugou._accounts[0].copyWith(
      loginTime: DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
    await pumpApp(tester, kugou);

    LoginExpiryMonitor.instance.attach();
    kugou.expiredResult = true;
    await tester.pump(LoginExpiryMonitor.checkInterval);
    await tester.pumpAndSettle();

    expect(kugou.checkCalls, 1);
    expect(find.text('登录已过期'), findsOneWidget);
    // 关掉弹窗，释放全局防重入标记，避免影响后续用例。
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    LoginExpiryMonitor.instance.detach();
  });

  testWidgets('请求失败后确认失效：立即提示，当天登录过也不例外；后台则回前台再弹', (tester) async {
    final kugou = _FakeKugouProvider();
    addTearDown(kugou.dispose);
    installToastMock();
    final expiredUserid = KugouApiClient().sessionExpiredUserid;
    addTearDown(() => expiredUserid.value = null);
    kugou._accounts[0] = kugou._accounts[0].copyWith(
      loginTime: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      expired: true,
    );
    await pumpApp(tester, kugou);
    LoginExpiryMonitor.instance.attach();
    final monitor = LoginExpiryMonitor.instance;

    monitor.didChangeAppLifecycleState(AppLifecycleState.paused);
    expiredUserid.value = 'u1';
    await tester.pumpAndSettle();
    expect(find.text('登录已过期'), findsNothing);

    monitor.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('登录已过期'), findsOneWidget);
    // 关掉弹窗，释放全局防重入标记，避免影响后续用例。
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    LoginExpiryMonitor.instance.detach();
  });
}

class _FakeKugouProvider extends KugouProvider {
  _FakeKugouProvider() : super(registerDeviceOnStart: false);

  final List<KugouAccount> _accounts = [
    KugouAccount(userid: 'u1', nickname: '用户一', loginTime: 1),
  ];

  bool? expiredResult;
  int checkCalls = 0;

  @override
  bool get isLoggedIn => true;

  @override
  String? get userid => 'u1';

  @override
  List<KugouAccount> get savedAccounts => _accounts;

  @override
  Future<bool> renewSessionIfDue() async {
    checkCalls++;
    if (expiredResult == true) {
      _accounts[0] = _accounts[0].copyWith(expired: true);
      notifyListeners();
    }
    return expiredResult ?? false;
  }

  @override
  Future<void> removeAccount(String userid) async {}
}
