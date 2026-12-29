import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/build_flags.dart';
import '../../core/glass/appearance_tier.dart';
import '../../core/glass/glass_mode.dart';
import '../../core/layout/bottom_chrome_frost.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/utils/app_haptics.dart';
import '../../data/repositories/settings_repository.dart';

/// 「外观 › 主题与质感」的「界面质感」三档选择器：经典 / 模糊 / 液态玻璃。
///
/// 狀態由液態玻璃與毛玻璃兩個開關推導（見 [resolveAppearanceTier]），樣式與同頁其他按鈕組一致。
class AppearanceTierSelector extends StatelessWidget {
  const AppearanceTierSelector({super.key, required this.repository});

  final SettingsRepository repository;

  static IconData _iconOf(AppearanceTier tier) => switch (tier) {
    AppearanceTier.classic => Icons.layers,
    AppearanceTier.blur => Icons.blur_on,
    AppearanceTier.liquidGlass => Icons.water_drop,
  };

  /// 電視不使用毛玻璃（見 `bottomChromeBlurActive`），不列出沒有作用的選項。
  static List<AppearanceTier> get _tiers => [
    for (final tier in AppearanceTier.values)
      if (!isTvDevice || tier != AppearanceTier.blur) tier,
  ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        kLiquidGlassEnabled,
        kBottomChromeBlurEnabled,
      ]),
      builder: (context, _) {
        final current = resolveAppearanceTier(
          liquidGlassEnabled: kLiquidGlassEnabled.value,
          chromeBlurEnabled: kBottomChromeBlurEnabled.value,
        );
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: M3EToggleButtonGroup(
            actions: [
              for (final option in _tiers)
                M3EToggleButtonGroupAction(
                  label: Text(option.label),
                  icon: Icon(_iconOf(option)),
                ),
            ],
            selectedIndex: _tiers.contains(current)
                ? _tiers.indexOf(current)
                : 0,
            onSelectedIndexChanged: (index) async {
              if (index == null) return;
              final next = _tiers[index];
              if (next == current) return;
              AppHaptics.lightImpact(HapticCategory.control);
              await applyAppearanceTier(next, repository);
            },
          ),
        );
      },
    );
  }
}
