import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kupod_musicdisk/core/glass/appearance_tier.dart';
import 'package:kupod_musicdisk/core/glass/glass_mode.dart';
import 'package:kupod_musicdisk/core/layout/bottom_chrome_frost.dart';
import 'package:kupod_musicdisk/data/repositories/settings_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    kLiquidGlassEnabled.value = false;
    kBottomChromeBlurEnabled.value = false;
  });

  tearDown(() {
    kLiquidGlassEnabled.value = false;
    kBottomChromeBlurEnabled.value = false;
  });

  test('三档由旧两键推导：经典 / 模糊 / 液态玻璃', () {
    expect(
      resolveAppearanceTier(
        liquidGlassEnabled: false,
        chromeBlurEnabled: false,
      ),
      AppearanceTier.classic,
    );
    expect(
      resolveAppearanceTier(
        liquidGlassEnabled: false,
        chromeBlurEnabled: true,
      ),
      AppearanceTier.blur,
    );
    expect(
      resolveAppearanceTier(
        liquidGlassEnabled: true,
        chromeBlurEnabled: false,
      ),
      AppearanceTier.liquidGlass,
    );
    expect(
      resolveAppearanceTier(
        liquidGlassEnabled: true,
        chromeBlurEnabled: true,
      ),
      AppearanceTier.liquidGlass,
    );
  });

  test('切到模糊：只开毛玻璃，玻璃保持关闭', () async {
    final repo = SettingsRepository();
    await applyAppearanceTier(AppearanceTier.blur, repo);

    expect(kLiquidGlassEnabled.value, isFalse);
    expect(kBottomChromeBlurEnabled.value, isTrue);
    expect(await repo.getLiquidGlassEnabled(), isFalse);
    expect(await repo.getBottomChromeBlurEnabled(), isTrue);
  });

  test('模糊 → 液态玻璃：两个旧键都置真', () async {
    final repo = SettingsRepository();
    await applyAppearanceTier(AppearanceTier.blur, repo);
    await applyAppearanceTier(AppearanceTier.liquidGlass, repo);

    expect(kLiquidGlassEnabled.value, isTrue);
    expect(kBottomChromeBlurEnabled.value, isTrue);
    expect(await repo.getLiquidGlassEnabled(), isTrue);
    expect(await repo.getBottomChromeBlurEnabled(), isTrue);
  });

  test('液态玻璃 → 经典：关玻璃也关模糊', () async {
    final repo = SettingsRepository();
    await applyAppearanceTier(AppearanceTier.liquidGlass, repo);

    await applyAppearanceTier(AppearanceTier.classic, repo);
    expect(kLiquidGlassEnabled.value, isFalse);
    expect(kBottomChromeBlurEnabled.value, isFalse);
    expect(await repo.getLiquidGlassEnabled(), isFalse);
    expect(await repo.getBottomChromeBlurEnabled(), isFalse);
  });

  test('液态玻璃 → 经典：两个开关同步改完，存档前不会停在「模糊」', () async {
    final repo = SettingsRepository();
    await applyAppearanceTier(AppearanceTier.liquidGlass, repo);
    final saving = applyAppearanceTier(AppearanceTier.classic, repo);
    expect(kLiquidGlassEnabled.value, isFalse);
    expect(kBottomChromeBlurEnabled.value, isFalse);
    await saving;
  });
}
