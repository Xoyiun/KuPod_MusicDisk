import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kupod_musicdisk/modules/update/github_release_client.dart';
import 'package:kupod_musicdisk/modules/update/release_info.dart';
import 'package:kupod_musicdisk/modules/update/update_page.dart';
import 'package:kupod_musicdisk/modules/update/windows_update_service.dart';
import 'package:kupod_musicdisk/providers/tab_config_provider.dart';
import 'package:kupod_musicdisk/providers/theme_provider.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart'
    hide RoundedPolygon, CornerRounding;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Client extends GithubReleaseClient {
  @override
  Future<ReleaseInfo?> fetchLatestDetails() async => ReleaseInfo.fromTag(
    tagName: 'v99.0.0',
    htmlUrl: '',
    windowsZipUrl: 'https://example.com/update.zip',
    windowsZipSize: 1000,
  );
}

class _Service extends WindowsUpdateService {
  final archive = Completer<File>();
  final install = Completer<void>();

  @override
  Future<File> download(
    ReleaseInfo release, {
    required void Function(int, int) onProgress,
    CancelToken? cancelToken,
  }) {
    onProgress(500, 1000);
    return archive.future;
  }

  @override
  Future<void> installAndExit(File archive, {required String expectedVersion}) =>
      install.future;
}

void main() {
  testWidgets('更新按鈕在下載前、下載中、下載後與安裝中的可見尺寸與位置一致', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'KuPod',
      packageName: 'test',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final service = _Service();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(create: (_) => TabConfigProvider()),
        ],
        child: MaterialApp(
          home: UpdatePage(
            initialCurrentVersion: '1.0.0',
            client: _Client(),
            windowsService: service,
            onExitForUpdate: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 量測按鈕實際繪製的 Material，不含點擊區外擴的透明留白。
    Rect visible(String label) => tester.getRect(
      find
          .ancestor(
            of: find.textContaining(label).first,
            matching: find.byType(Material),
          )
          .first,
    );

    final before = visible('下載更新');
    await tester.tap(find.textContaining('下載更新'));
    await tester.pumpAndSettle();
    final during = visible('取消（50%）');

    // 進度填充以 Ink 繪製（水波紋才不會被蓋住），且外形須與按鈕本體相同。
    ShapeBorder? fillShape() {
      final fill = find.descendant(
        of: find.byType(M3EFilledButton),
        matching: find.byType(Ink),
      );
      final button = tester.widget<Material>(
        find.ancestor(of: fill, matching: find.byType(Material)).first,
      );
      final decoration =
          tester.widget<Ink>(fill).decoration! as ShapeDecoration;
      expect(decoration.shape, button.shape);
      return decoration.shape;
    }

    final restingShape = fillShape();
    final press = await tester.startGesture(during.center);
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      fillShape();
    }
    expect(fillShape(), isNot(restingShape), reason: '按壓時圓角應變形');
    await press.cancel();
    await tester.pumpAndSettle();

    service.archive.complete(File('update.zip'));
    await tester.pumpAndSettle();
    final after = visible('立即安裝並重啟');

    await tester.tap(find.text('立即安裝並重啟'));
    await tester.pumpAndSettle();
    final installing = visible('正在啟動更新…');

    expect([during, after, installing], [before, before, before]);
    expect(before.width, 800 - 32);
    expect(before.height, 40, reason: 'M3 預設（small）按鈕高度');
  }, skip: !Platform.isWindows);
}
