import 'dart:ui' show lerpDouble;

import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart'
    hide RoundedPolygon, CornerRounding;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/build_flags.dart';
import '../../core/glass/glass_mode.dart';
import '../../core/layout/page_layout.dart';
import '../../core/layout/responsive_layout.dart';
import '../../core/platform_capabilities.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/motion_constants.dart';
import '../../core/utils/app_haptics.dart';
import '../../main.dart' show requestPermissions;
import '../../providers/theme_provider.dart';
import 'first_run_widgets.dart';
import 'onboarding_content.dart';
import '../player/car_mode_panel.dart';

/// 首次启动引导页。
///
/// [isReview] 为 true 时表示从设置页进入（完成后 pop 返回），
/// 为 false 时表示首次启动（完成后 pushNamedAndRemoveUntil 进入主应用）。
class OnboardingPage extends StatefulWidget {
  final bool isReview;

  const OnboardingPage({super.key, this.isReview = false});

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage>
    with CarModePanelSuppressor<OnboardingPage> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  /// 播放页样式选择：false = 酷播音碟（默认），true = Apple Music。
  /// 从当前设置起步，重看教程直接按「完成」不会改掉已选的样式。
  late bool _useAmStylePlayer;

  @override
  void initState() {
    super.initState();
    // 本页不显示车机模式常驻播放器面板
    suppressCarModePanel();
    _useAmStylePlayer = context.read<ThemeProvider>().useAmStylePlayer;
  }

  @override
  void dispose() {
    _pageController.dispose();
    releaseCarModePanel();
    super.dispose();
  }

  void _onPageChanged(int index) {
    setState(() => _currentPage = index);
  }

  /// 第 [index] 页的活跃度（0→1），直接取自翻页位置。
  ///
  /// 不用独立计时的进场动画：那样会在滑到一半换页时把已经露出的内容重置成
  /// 透明再重播，标题看起来会跳一下。
  double _pageActiveness(int index) {
    final hasPage = _pageController.hasClients &&
        _pageController.position.hasContentDimensions;
    final page = hasPage
        ? _pageController.page ?? _currentPage.toDouble()
        : _currentPage.toDouble();
    return (1.0 - (page - index).abs()).clamp(0.0, 1.0);
  }

  void _nextPage() {
    if (_currentPage < onboardingPages.length - 1) {
      _pageController.nextPage(
        duration: M3ExpressiveMotion.emphasisDuration,
        curve: M3ExpressiveMotion.emphasizedEasing,
      );
    }
  }

  void _skip() {
    _pageController.animateToPage(
      onboardingPages.length - 1,
      duration: M3ExpressiveMotion.emphasisDuration,
      curve: M3ExpressiveMotion.emphasizedEasing,
    );
  }

  Future<void> _completeOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kOnboardingCompletedKey, true);
    // 首启流程到此走完，才轮到请求通知权限（不 await：系统授权窗不能挡住跳转）
    // ignore: discarded_futures
    requestPermissions();

    // 将播放器风格选择应用到 ThemeProvider
    if (mounted) {
      final themeProvider = context.read<ThemeProvider>();
      await themeProvider.setUseAmStylePlayer(_useAmStylePlayer);
    }

    if (!mounted) return;
    if (widget.isReview) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;

    return PopScope(
      canPop: widget.isReview,
      onPopInvokedWithResult: (didPop, result) {
        // 首次启动模式：拦截返回键，不退出应用
      },
      child: Scaffold(
        // 底色跟随主题：壁纸模式下与安全提示 / 用户协议页一样透出壁纸
        body: SafeArea(
          child: Column(
            children: [
              _buildTopBar(colorScheme),
              Expanded(child: _buildPageView(isLandscape: isLandscape)),
              _buildBottomControls(colorScheme),
            ],
          ),
        ),
      ),
    );
  }

  // ── 顶部栏 ────────────────────────────────────────────────────────────

  Widget _buildTopBar(ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.lg),
            child: Text(
              '酷播音碟',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          // 最后一页只隐藏、不移除：否则顶栏变矮，标题与整页内容会跳动
          Visibility.maintain(
            visible: _currentPage < onboardingPages.length - 1,
            child: M3ETextButton(
              onPressed: _currentPage < onboardingPages.length - 1
                  ? _skip
                  : null,
              child: const Text('跳过'),
            ),
          ),
        ],
      ),
    );
  }

  // ── 页面内容 ──────────────────────────────────────────────────────────

  Widget _buildPageView({required bool isLandscape}) {
    return PageView.builder(
      controller: _pageController,
      itemCount: onboardingPages.length,
      onPageChanged: _onPageChanged,
      itemBuilder: (context, index) => AnimatedBuilder(
        animation: _pageController,
        builder: (context, _) => _buildPage(
          onboardingPages[index],
          AlwaysStoppedAnimation<double>(
            M3ExpressiveMotion.expressiveEasing.transform(
              _pageActiveness(index),
            ),
          ),
          isLandscape: isLandscape,
        ),
      ),
    );
  }

  /// 每页同一套版式：竖屏文字在上、内容在下；横屏文字在左、内容在右。
  /// 标题位置各页固定，翻页时不会忽高忽低。
  Widget _buildPage(
    OnboardingPageData page,
    Animation<double> animation, {
    required bool isLandscape,
  }) {
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: isLandscape
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        _buildTitle(page.title, animation, isCenter: !isLandscape),
        const Gap(AppSpacing.md),
        _buildDescription(page.description, animation, isCenter: !isLandscape),
      ],
    );
    final content = _buildContent(page.kind, animation);
    final Widget fittedContent;
    if (_isLargeScreen) {
      // 平板 / 桌面：内容按比例放大，撑起画面而不是缩在中间
      fittedContent = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 440),
          child: SizedBox.expand(child: FittedBox(child: content)),
        ),
      );
    } else if (page.kind case OnboardingPageKind.gestures ||
        OnboardingPageKind.highlights ||
        OnboardingPageKind.backup) {
      // 清单放不下时滚动；插画、色块与卡片则整体缩小，不会被切掉
      fittedContent = _scrollable(content);
    } else {
      fittedContent = Center(
        child: FittedBox(fit: BoxFit.scaleDown, child: content),
      );
    }

    if (isLandscape) {
      return Center(
        child: ConstrainedBox(
          // 超宽屏下左右两栏不会越离越远
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxxl),
            child: Row(
              children: [
                Expanded(
                  child: _scrollable(text, alignment: Alignment.centerLeft),
                ),
                Gap(_isLargeScreen ? AppSpacing.xxxl : AppSpacing.xxl),
                Expanded(child: fittedContent),
              ],
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            // 平板竖屏把标题往下放，与内容靠近
            Gap(
              _isLargeScreen ? constraints.maxHeight * 0.12 : AppSpacing.xl,
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppLayout.readableMaxWidth,
              ),
              child: text,
            ),
            const Gap(AppSpacing.lg),
            Expanded(child: fittedContent),
          ],
        ),
      ),
    );
  }

  /// 平板 / 桌面等长短边都宽裕的屏幕；横屏手机不算。
  bool get _isLargeScreen =>
      MediaQuery.sizeOf(context).shortestSide >= compactBreakpoint;

  /// 放得下时居中，小屏或大字体放不下时可滚动。
  Widget _scrollable(Widget child, {Alignment alignment = Alignment.center}) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: constraints.maxHeight,
            minWidth: constraints.maxWidth,
          ),
          child: Align(alignment: alignment, child: child),
        ),
      ),
    );
  }

  Widget _buildContent(OnboardingPageKind kind, Animation<double> animation) {
    final content = switch (kind) {
      OnboardingPageKind.gestures => _buildInfoList(_gestures),
      OnboardingPageKind.highlights => _buildInfoList(_highlights),
      OnboardingPageKind.backup => _buildInfoList(_backup),
      OnboardingPageKind.themeColor => _buildColorGrid(),
      OnboardingPageKind.playerStyle => _buildStyleCards(),
      _ => OnboardingIllustration(kind: kind, animation: animation),
    };
    return FadeTransition(opacity: animation, child: content);
  }

  // ── 播放页手势与特色功能 ──────────────────────────────────────────────

  static const _gestures = [
    (Icons.swipe, '左右滑动封面', '切换上一首、下一首'),
    (Icons.album, '长按封面', '进入或退出 Zen 沉浸模式'),
    (Icons.lyrics, '长按歌词按钮', '打开或关闭桌面歌词'),
    (Icons.translate, '长按翻译按钮', '切换翻译和罗马音'),
    (Icons.volume_up, '长按音质标签', '调节应用内音量'),
    (Icons.favorite, '长按红心', '查看 AI 推荐的歌曲'),
  ];

  /// 只列当前设备用得到的功能；名称与设置项一致，用户才搜得到。
  static final _highlights = [
    // 电视没有触屏长按
    if (!isTvDevice) (Icons.format_quote, '长按歌词', '选取并复制喜欢的句子'),
    (Icons.block, '拉黑歌曲和歌手', '在播放页菜单里，拉黑后不再推荐'),
    if (supportsPlaybackTransition)
      (Icons.graphic_eq, '自动混音', '先开「歌曲淡入淡出」，再按节拍衔接'),
    if (kLiquidGlassSupported) (Icons.water_drop, '液态玻璃', '换上通透的界面质感'),
  ];

  static const _backup = [
    (Icons.auto_stories, '酷狗官方年报', '查看占用空间，不需要的可逐年删除'),
    (Icons.upload_file, '导出设置与回顾', '自选要备份的内容，存成一个文件'),
    (Icons.settings_backup_restore, '导入设置与回顾', '换设备或重装后，从备份文件还原'),
    (Icons.delete_outline, '清除缓存', '清掉缓存数据，腾出存储空间'),
  ];

  /// 图标 + 标题 + 说明的 M3 分组清单。
  Widget _buildInfoList(List<(IconData, String, String)> items) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (index, (icon, title, subtitle)) in items.indexed)
            Padding(
              padding: EdgeInsets.only(top: index == 0 ? 0 : AppSpacing.xxs),
              // M3 分组清单：组首尾大圆角，组内小圆角
              child: Material(
                color: colorScheme.surfaceContainer,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(
                    index == 0 ? AppRadius.lg : AppRadius.xs,
                  ),
                  bottom: Radius.circular(
                    index == items.length - 1 ? AppRadius.lg : AppRadius.xs,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.sm,
                  ),
                  child: MergeSemantics(
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 20,
                          backgroundColor: colorScheme.secondaryContainer,
                          foregroundColor: colorScheme.onSecondaryContainer,
                          child: Icon(icon, size: 20),
                        ),
                        const Gap(AppSpacing.lg),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title, style: theme.textTheme.titleSmall),
                              Text(
                                subtitle,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ── 主题色 ────────────────────────────────────────────────────────────

  Future<void> _pickColor(Color color) async {
    AppHaptics.lightImpact(HapticCategory.control);
    final themeProvider = context.read<ThemeProvider>();
    // 系统 / 封面 / 壁纸取色优先于手选颜色，不关掉的话点了没有反应
    await themeProvider.setUseDynamicColor(false);
    await themeProvider.setUseCoverSeedColor(false);
    await themeProvider.setUseBackgroundMonet(false);
    await themeProvider.setManualSeedColor(color);
  }

  Widget _buildColorGrid() {
    // 与 AppTheme.presetSeedColors 同序，供读屏使用
    const names = ['蓝色', '紫色', '青绿色', '绿色', '黄色', '橙色', '红色', '粉色'];
    final colorScheme = Theme.of(context).colorScheme;
    final current = context.watch<ThemeProvider>().effectiveSeedColor;

    return ConstrainedBox(
      // 每行 4 个
      constraints: const BoxConstraints(maxWidth: 4 * 56 + 3 * AppSpacing.lg),
      child: Wrap(
        spacing: AppSpacing.lg,
        runSpacing: AppSpacing.lg,
        children: [
          for (final (index, color) in AppTheme.presetSeedColors.indexed)
            Semantics(
              button: true,
              selected: color == current,
              label: names[index],
              child: Material(
                color: color,
                shape: CircleBorder(
                  side: BorderSide(
                    color: color == current
                        ? colorScheme.onSurface
                        : colorScheme.outlineVariant,
                    width: color == current ? 3 : 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _pickColor(color),
                  child: SizedBox.square(
                    dimension: 56,
                    child: color == current
                        ? const Icon(Icons.check, color: Colors.white)
                        : null,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ── 播放页样式 ────────────────────────────────────────────────────────

  Widget _buildStyleCards() {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: _buildStyleCard(
            title: '酷播音碟',
            subtitle: 'Material 3 风格',
            isSelected: !_useAmStylePlayer,
            onTap: () => setState(() => _useAmStylePlayer = false),
            preview: _Md3StylePreview(colorScheme: colorScheme),
          ),
        ),
        const Gap(AppSpacing.lg),
        Flexible(
          child: _buildStyleCard(
            title: 'Apple Music',
            subtitle: '模糊封面背景',
            isSelected: _useAmStylePlayer,
            onTap: () => setState(() => _useAmStylePlayer = true),
            preview: _AmStylePreview(colorScheme: colorScheme),
          ),
        ),
      ],
    );
  }

  Widget _buildStyleCard({
    required String title,
    required String subtitle,
    required bool isSelected,
    required VoidCallback onTap,
    required Widget preview,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Semantics(
      button: true,
      selected: isSelected,
      child: Material(
        color: isSelected
            ? colorScheme.secondaryContainer
            : colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.lgAll,
          side: BorderSide(
            color: isSelected ? colorScheme.primary : colorScheme.outlineVariant,
            width: isSelected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 160),
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: AppRadius.smAll,
                  child: SizedBox(
                    height: 180,
                    width: double.infinity,
                    child: preview,
                  ),
                ),
                const Gap(AppSpacing.md),
                Text(
                  title,
                  style: theme.textTheme.titleSmall,
                  textAlign: TextAlign.center,
                ),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                const Gap(AppSpacing.sm),
                // 两张卡都占位，切换选择时高度不变
                Icon(
                  isSelected
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  size: 20,
                  color: isSelected ? colorScheme.primary : colorScheme.outline,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTitle(
    String title,
    Animation<double> animation, {
    required bool isCenter,
  }) {
    return FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: Offset(0, isCenter ? 0.3 : 0.0),
          end: Offset.zero,
        ).animate(animation),
        child: Text(
          title,
          style: (_isLargeScreen
                  ? Theme.of(context).textTheme.headlineLarge
                  : Theme.of(context).textTheme.headlineSmall)
              ?.copyWith(
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurface,
              ),
          textAlign: isCenter ? TextAlign.center : TextAlign.start,
        ),
      ),
    );
  }

  Widget _buildDescription(
    String description,
    Animation<double> animation, {
    required bool isCenter,
  }) {
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: animation,
        curve: const Interval(0.2, 1.0),
      ),
      child: Text(
        description,
        style: (_isLargeScreen
                ? Theme.of(context).textTheme.titleLarge
                : Theme.of(context).textTheme.bodyLarge)
            ?.copyWith(
              fontWeight: FontWeight.w400,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
        textAlign: isCenter ? TextAlign.center : TextAlign.start,
      ),
    );
  }

  // ── 底部控制区 ────────────────────────────────────────────────────────

  Widget _buildBottomControls(ColorScheme colorScheme) {
    final isLastPage = _currentPage == onboardingPages.length - 1;
    // 宽度与边距同安全提示 / 用户协议页的底部按钮，翻到引导页时按钮不跳位
    return ContentWidth(
      maxWidth: AppLayout.readableMaxWidth,
      absoluteMax: kFirstRunMaxWidth,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xl,
          vertical: AppSpacing.lg,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            _buildPageIndicator(colorScheme),
            const Gap(AppSpacing.xxl),
            FirstRunPrimaryButton(
              label: isLastPage
                  ? (widget.isReview ? '完成' : '开始使用')
                  : '下一步',
              onPressed: isLastPage ? _completeOnboarding : _nextPage,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPageIndicator(ColorScheme colorScheme) {
    return AnimatedBuilder(
      animation: _pageController,
      builder: (context, _) {
        double page = _pageController.hasClients
            ? _pageController.page ?? 0.0
            : _currentPage.toDouble();
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(onboardingPages.length, (index) {
            final distance = (page - index).abs();
            final isActive = distance < 0.5;
            final activeness = (1.0 - distance.clamp(0.0, 1.0)).clamp(0.0, 1.0);

            return AnimatedContainer(
              duration: M3ExpressiveMotion.defaultDuration,
              curve: M3ExpressiveMotion.expressiveEasing,
              margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              width: isActive ? lerpDouble(8, 24, activeness)! : 8,
              height: 8,
              decoration: BoxDecoration(
                color: isActive
                    ? Color.lerp(
                        colorScheme.outline,
                        colorScheme.primary,
                        activeness,
                      )
                    : colorScheme.outlineVariant,
                borderRadius: AppRadius.xsAll,
              ),
            );
          }),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────
// 播放器风格预览组件
// ─────────────────────────────────────────────────────────────────────

/// MD3Music 风格播放器预览：简洁的 Material 3 卡片布局。
class _Md3StylePreview extends StatelessWidget {
  final ColorScheme colorScheme;

  const _Md3StylePreview({required this.colorScheme});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: colorScheme.surface,
      child: Column(
        children: [
          // 顶栏
          Container(
            height: 32,
            color: colorScheme.surfaceContainer,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                Icon(Icons.keyboard_arrow_down,
                    size: 16, color: colorScheme.onSurfaceVariant),
                const Spacer(),
                Icon(Icons.more_horiz,
                    size: 14, color: colorScheme.onSurfaceVariant),
              ],
            ),
          ),
          // 封面
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                children: [
                  // 专辑封面
                  Expanded(
                    flex: 3,
                    child: Container(
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: AppRadius.smAll,
                      ),
                      child: Center(
                        child: Icon(
                          Icons.music_note,
                          size: 36,
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  // 歌曲名
                  Container(
                    height: 6,
                    width: 60,
                    decoration: BoxDecoration(
                      color: colorScheme.onSurface,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(height: 3),
                  // 歌手名
                  Container(
                    height: 4,
                    width: 40,
                    decoration: BoxDecoration(
                      color: colorScheme.onSurfaceVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 6),
                  // 进度条
                  Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: colorScheme.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 6),
                  // 控件
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      Icon(Icons.skip_previous,
                          size: 18, color: colorScheme.onSurface),
                      Icon(Icons.play_arrow,
                          size: 22, color: colorScheme.primary),
                      Icon(Icons.skip_next,
                          size: 18, color: colorScheme.onSurface),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Apple Music 风格播放器预览：模糊封面背景 + 逐字歌词。
class _AmStylePreview extends StatelessWidget {
  final ColorScheme colorScheme;

  const _AmStylePreview({required this.colorScheme});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            colorScheme.primary.withValues(alpha: 0.6),
            colorScheme.surface,
          ],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            // 顶栏
            Row(
              children: [
                Icon(Icons.keyboard_arrow_down,
                    size: 16, color: colorScheme.onSurface),
                const Spacer(),
                Icon(Icons.more_horiz,
                    size: 14, color: colorScheme.onSurface),
              ],
            ),
            const Gap(AppSpacing.sm),
            // 逐字歌词区域
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // 上一句歌词（暗淡）
                  _buildLyricBar(50, colorScheme.onSurface, 0.2),
                  const SizedBox(height: 6),
                  // 当前歌词（高亮，较长）
                  _buildLyricBar(80, colorScheme.primary, 1.0),
                  const SizedBox(height: 6),
                  // 下一句歌词（暗淡）
                  _buildLyricBar(45, colorScheme.onSurface, 0.2),
                  const SizedBox(height: 6),
                  // 下下句歌词（更暗）
                  _buildLyricBar(35, colorScheme.onSurface, 0.1),
                ],
              ),
            ),
            const Gap(AppSpacing.sm),
            // 底部封面 + 控件
            Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withValues(alpha: 0.7),
                    borderRadius: AppRadius.xsAll,
                  ),
                  child: Icon(
                    Icons.music_note,
                    size: 14,
                    color: colorScheme.onPrimary,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        height: 5,
                        width: 45,
                        decoration: BoxDecoration(
                          color: colorScheme.onSurface,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      const Gap(AppSpacing.xxs),
                      Container(
                        height: 3,
                        width: 30,
                        decoration: BoxDecoration(
                          color: colorScheme.onSurfaceVariant,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.play_arrow,
                    size: 18, color: colorScheme.onSurface),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLyricBar(double width, Color color, double opacity) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        height: 7,
        width: width,
        decoration: BoxDecoration(
          color: color.withValues(alpha: opacity),
          borderRadius: AppRadius.xsAll,
        ),
      ),
    );
  }
}
