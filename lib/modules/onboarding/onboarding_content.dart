import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/build_flags.dart';
import '../../core/platform_capabilities.dart';

/// SharedPreferences 持久化 key：标记用户是否已完成引导。
const String kOnboardingCompletedKey = 'onboarding_completed';

/// 引导页类型：决定标题下方展示什么（插画 / 手势列表 / 取色 / 样式卡片）。
enum OnboardingPageKind {
  discover,
  play,
  gestures,
  batch,
  rewind,
  musicHaptics,
  backup,
  highlights,
  themeColor,
  playerStyle,
  ready,
}

/// 引导页单页内容。
class OnboardingPageData {
  final OnboardingPageKind kind;
  final String title;
  final String description;

  const OnboardingPageData({
    required this.kind,
    required this.title,
    required this.description,
  });
}

/// 引导内容：先教找歌与播放，再教手势与整理，最后选外观。
///
/// 文案里的入口名必须与应用内一致（「启动台」、设置分组名等），改名时同步这里。
final List<OnboardingPageData> onboardingPages = [
  const OnboardingPageData(
    kind: OnboardingPageKind.discover,
    title: '找到想听的歌',
    description: '「发现」有每日推荐和新歌，也能直接搜索。听歌识曲、私人 FM 等更多功能都在「启动台」。',
  ),
  const OnboardingPageData(
    kind: OnboardingPageKind.play,
    title: '点歌播放，点播放条展开',
    description: '点一首歌就开始播放，再点底部的播放条打开播放页。点哪句歌词，就从哪句开始听。',
  ),
  // 电视用遥控器操作，这些触屏手势不适用
  if (!isTvDevice)
    const OnboardingPageData(
      kind: OnboardingPageKind.gestures,
      title: '播放页的快捷手势',
      description: '不用打开菜单，在播放页直接操作。',
    ),
  const OnboardingPageData(
    kind: OnboardingPageKind.batch,
    title: '一次整理多首歌',
    description: '长按自建歌单里的歌，就能多选并一起移除。',
  ),
  const OnboardingPageData(
    kind: OnboardingPageKind.rewind,
    title: '听歌回顾',
    description: '登录后，在「我的」点「回顾」，重温最近七天和每一年常听的歌，还能分享成图片。',
  ),
  if (supportsHaptics && !isTvDevice)
    const OnboardingPageData(
      kind: OnboardingPageKind.musicHaptics,
      title: '音乐节奏震动',
      description: '让设备随着鼓点一起震动。默认关闭，可在「设置 → 震动反馈」里开启，并调节强度和手感。',
    ),
  const OnboardingPageData(
    kind: OnboardingPageKind.backup,
    title: '备份与删除',
    description: '备份在「设置 → 关于」，删除在「设置 → 本地服务与数据」。',
  ),
  const OnboardingPageData(
    kind: OnboardingPageKind.highlights,
    title: '还有这些特色功能',
    description: '需要开启的功能，在设置里搜索名称就能找到。',
  ),
  const OnboardingPageData(
    kind: OnboardingPageKind.themeColor,
    title: '选一个主题色',
    description: '点一下立即生效，之后可在设置里更改。',
  ),
  const OnboardingPageData(
    kind: OnboardingPageKind.playerStyle,
    title: '选择播放页样式',
    description: '挑一个喜欢的，之后可在设置里更改。',
  ),
  const OnboardingPageData(
    kind: OnboardingPageKind.ready,
    title: '准备好了',
    description: '在「我的」登录酷狗账号，就能同步歌单和收藏。想重看教程，可到「设置 → 关于」。',
  ),
];

// ─────────────────────────────────────────────────────────────────────
// 插画组件
// ─────────────────────────────────────────────────────────────────────

/// 引导页插画：根据 [kind] 和 [animation]（0→1 活跃度）绘制。
///
/// 所有颜色取自 [ColorScheme]，确保浅色/深色/OLED/动态色模式下均正确显示。
/// 插画只是装饰，读屏跳过。
class OnboardingIllustration extends StatelessWidget {
  final OnboardingPageKind kind;
  final Animation<double> animation;

  const OnboardingIllustration({
    super.key,
    required this.kind,
    required this.animation,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox(
          width: 260,
          height: 260,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, _) {
              final progress = animation.value;
              return switch (kind) {
                OnboardingPageKind.discover => _DiscoverIllustration(
                  colorScheme: colorScheme,
                  progress: progress,
                ),
                OnboardingPageKind.play => _PlayLyricsIllustration(
                  colorScheme: colorScheme,
                  progress: progress,
                ),
                OnboardingPageKind.batch => _BatchSelectIllustration(
                  colorScheme: colorScheme,
                  progress: progress,
                ),
                OnboardingPageKind.rewind => _RewindIllustration(
                  colorScheme: colorScheme,
                  progress: progress,
                ),
                OnboardingPageKind.musicHaptics => _MusicHapticsIllustration(
                  colorScheme: colorScheme,
                  progress: progress,
                ),
                OnboardingPageKind.ready => _GetStartedIllustration(
                  colorScheme: colorScheme,
                  progress: progress,
                ),
                // 其余页面使用可操作的内容，不画插画
                _ => const SizedBox.shrink(),
              };
            },
          ),
        ),
      ),
    );
  }
}

// ── 发现音乐 ──────────────────────────────────────────────────

class _DiscoverIllustration extends StatelessWidget {
  final ColorScheme colorScheme;
  final double progress;

  const _DiscoverIllustration({
    required this.colorScheme,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    // 3 层同心圆扩散，半径随 progress 增大、透明度递减
    return Stack(
      alignment: Alignment.center,
      children: [
        // 外层扩散圆环
        for (int i = 0; i < 3; i++)
          Transform.scale(
            scale: 0.6 + (progress * 0.4) + i * 0.15,
            child: Container(
              width: 180,
              height: 180,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: colorScheme.primary.withValues(
                    alpha: (0.3 - i * 0.08) * progress,
                  ),
                  width: 2,
                ),
              ),
            ),
          ),
        // 中心圆 + 图标
        Container(
          width: 120,
          height: 120,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colorScheme.primaryContainer,
          ),
          child: Icon(
            Icons.explore,
            size: 56,
            color: colorScheme.onPrimaryContainer,
          ),
        ),
        // 四周散布的小音符
        ..._buildFloatingNotes(),
      ],
    );
  }

  List<Widget> _buildFloatingNotes() {
    final angles = [0.0, math.pi / 2, math.pi, 3 * math.pi / 2];
    final radius = 110.0;
    return angles.asMap().entries.map((entry) {
      final i = entry.key;
      final angle = entry.value + i * 0.3;
      final dx = math.cos(angle) * radius;
      final dy = math.sin(angle) * radius;
      final delay = i * 0.15;
      final itemProgress = ((progress - delay) / (1 - delay)).clamp(0.0, 1.0);
      return Positioned(
        left: 130 + dx - 14,
        top: 130 + dy - 14,
        child: Opacity(
          opacity: itemProgress,
          child: Transform.scale(
            scale: 0.5 + itemProgress * 0.5,
            child: Icon(
              Icons.music_note,
              size: 24,
              color: colorScheme.tertiary,
            ),
          ),
        ),
      );
    }).toList();
  }
}

// ── 听歌回顾 ──────────────────────────────────────────────────────────

/// 回顾故事页示意：顶部分段进度、大封面，下方是常听排行。
class _RewindIllustration extends StatelessWidget {
  final ColorScheme colorScheme;
  final double progress;

  const _RewindIllustration({
    required this.colorScheme,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        // 后面两张卡片随进度展开，表示有好几页
        for (final side in const [-1, 1])
          Transform.translate(
            offset: Offset(side * 52 * progress, 6),
            child: Transform.rotate(
              angle: side * 0.12 * progress,
              child: _card(colorScheme.secondaryContainer),
            ),
          ),
        _card(colorScheme.primaryContainer, child: _buildStory()),
      ],
    );
  }

  Widget _card(Color color, {Widget? child}) => Container(
    width: 140,
    height: 216,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: colorScheme.surface, width: 2),
    ),
    child: child,
  );

  Widget _bar(double? width, double height, Color color) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(height / 2),
    ),
  );

  Widget _buildStory() {
    final ink = colorScheme.onPrimaryContainer;
    return Column(
      children: [
        Row(
          children: [
            for (var i = 0; i < 4; i++) ...[
              if (i > 0) const SizedBox(width: 4),
              Expanded(
                child: _bar(null, 3, ink.withValues(alpha: i < 2 ? 1 : 0.3)),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        Container(
          width: 76,
          height: 76,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colorScheme.primary,
          ),
          child: Icon(
            Icons.auto_awesome,
            size: 36,
            color: colorScheme.onPrimary,
          ),
        ),
        const Spacer(),
        for (final (index, width) in const [78.0, 58.0, 40.0].indexed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 16,
                  child: Text(
                    '${index + 1}',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      color: ink,
                    ),
                  ),
                ),
                _bar(
                  width * progress,
                  8,
                  index == 0 ? colorScheme.primary : ink.withValues(alpha: 0.5),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

// ── 音乐节奏震动 ──────────────────────────────────────────────────────

/// 手机随鼓点震动示意：机身里是节拍柱，两侧是震动波纹。
class _MusicHapticsIllustration extends StatelessWidget {
  final ColorScheme colorScheme;
  final double progress;

  const _MusicHapticsIllustration({
    required this.colorScheme,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    const beats = [36.0, 72.0, 48.0, 92.0, 56.0];
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _wave(56, 0.4),
        const SizedBox(width: 10),
        _wave(96, 1),
        const SizedBox(width: 14),
        Container(
          width: 120,
          height: 212,
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: colorScheme.primary, width: 3),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final (index, height) in beats.indexed)
                Container(
                  width: 10,
                  height: 10 + (height - 10) * progress,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    // 最高的一拍是鼓点
                    color: index == 3
                        ? colorScheme.primary
                        : colorScheme.onPrimaryContainer.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        _wave(96, 1),
        const SizedBox(width: 10),
        _wave(56, 0.4),
      ],
    );
  }

  Widget _wave(double height, double alpha) => Container(
    width: 6,
    height: height * progress,
    decoration: BoxDecoration(
      color: colorScheme.primary.withValues(alpha: alpha),
      borderRadius: BorderRadius.circular(3),
    ),
  );
}

// ── 播放与歌词 ────────────────────────────────────────────────

class _PlayLyricsIllustration extends StatelessWidget {
  final ColorScheme colorScheme;
  final double progress;

  const _PlayLyricsIllustration({
    required this.colorScheme,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    final slideUp = (1 - progress) * 20;
    return Stack(
      alignment: Alignment.center,
      children: [
        // 上方：全屏播放器 mockup（半透明卡片 + 3 行歌词）
        Transform.translate(
          offset: Offset(0, -50 - slideUp),
          child: Opacity(
            opacity: progress,
            child: Container(
              width: 180,
              height: 100,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _buildLyricLine('上一句歌词', false),
                  const SizedBox(height: 6),
                  _buildLyricLine('当前歌词高亮', true),
                  const SizedBox(height: 6),
                  _buildLyricLine('下一句歌词', false),
                ],
              ),
            ),
          ),
        ),
        // 中间：向上箭头
        Opacity(
          opacity: progress,
          child: Icon(
            Icons.keyboard_arrow_up,
            size: 32,
            color: colorScheme.primary,
          ),
        ),
        // 下方：迷你播放条 mockup
        Transform.translate(
          offset: Offset(0, 70 + slideUp),
          child: Opacity(
            opacity: progress,
            child: Container(
              width: 200,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: colorScheme.primary,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(
                      Icons.music_note,
                      size: 20,
                      color: colorScheme.onPrimary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 8,
                          width: 80,
                          decoration: BoxDecoration(
                            color: colorScheme.onSurfaceVariant,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          height: 3,
                          decoration: BoxDecoration(
                            color: colorScheme.primary,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.play_arrow, size: 24, color: colorScheme.onSurface),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLyricLine(String text, bool isHighlighted) {
    return Container(
      height: 10,
      width: isHighlighted ? 120 : 80,
      decoration: BoxDecoration(
        color: isHighlighted
            ? colorScheme.primary
            : colorScheme.onSecondaryContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(5),
      ),
    );
  }
}

// ── 批量整理 ─────────────────────────────────────────────

class _BatchSelectIllustration extends StatelessWidget {
  final ColorScheme colorScheme;
  final double progress;

  const _BatchSelectIllustration({
    required this.colorScheme,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        // 列表 mockup
        Opacity(
          opacity: progress,
          child: Container(
            width: 200,
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 第1行：未选中
                _buildListItem(
                  colorScheme: colorScheme,
                  isSelected: false,
                  isDimmed: false,
                ),
                const Divider(height: 1),
                // 第2行：选中（高亮）
                _buildListItem(
                  colorScheme: colorScheme,
                  isSelected: true,
                  isDimmed: false,
                ),
                const Divider(height: 1),
                // 第3行：未选中
                _buildListItem(
                  colorScheme: colorScheme,
                  isSelected: false,
                  isDimmed: false,
                ),
              ],
            ),
          ),
        ),
        // 手指触摸指示（长按手势）
        Positioned(
          right: 30,
          top: 108,
          child: Transform.scale(
            scale: 0.3 + progress * 0.7,
            child: Opacity(
              opacity: progress,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colorScheme.primary.withValues(alpha: 0.2),
                  border: Border.all(
                    color: colorScheme.primary,
                    width: 2,
                  ),
                ),
                child: Icon(
                  Icons.touch_app,
                  size: 22,
                  color: colorScheme.primary,
                ),
              ),
            ),
          ),
        ),
        // 底部删除按钮提示
        Positioned(
          bottom: 10,
          child: Transform.scale(
            scale: 0.5 + progress * 0.5,
            child: Opacity(
              opacity: progress,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.delete_outline,
                      size: 18,
                      color: colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '移除 (1)',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onErrorContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildListItem({
    required ColorScheme colorScheme,
    required bool isSelected,
    required bool isDimmed,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          // 复选框
          isSelected
              ? Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colorScheme.primary,
                  ),
                  child: Icon(
                    Icons.check,
                    size: 14,
                    color: colorScheme.onPrimary,
                  ),
                )
              : Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: colorScheme.outline,
                      width: 2,
                    ),
                  ),
                ),
          const SizedBox(width: 10),
          // 封面缩略
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: isSelected
                  ? colorScheme.primaryContainer
                  : colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              Icons.music_note,
              size: 16,
              color: isSelected
                  ? colorScheme.onPrimaryContainer
                  : colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 10),
          // 歌曲名占位条
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 7,
                  width: 70,
                  decoration: BoxDecoration(
                    color: isSelected
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 3),
                Container(
                  height: 4,
                  width: 45,
                  decoration: BoxDecoration(
                    color: colorScheme.onSurfaceVariant
                        .withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── 开始使用 ─────────────────────────────────────────────────

class _GetStartedIllustration extends StatelessWidget {
  final ColorScheme colorScheme;
  final double progress;

  const _GetStartedIllustration({
    required this.colorScheme,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        // 渐变圆背景
        Transform.scale(
          scale: 0.5 + progress * 0.5,
          child: Container(
            width: 140,
            height: 140,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  colorScheme.primaryContainer,
                  colorScheme.secondaryContainer,
                ],
              ),
            ),
          ),
        ),
        // 火箭图标
        Transform.translate(
          offset: Offset(0, -10 + (1 - progress) * 15),
          child: Icon(
            Icons.rocket_launch,
            size: 64,
            color: colorScheme.onPrimaryContainer,
          ),
        ),
        // 散布的星星
        ..._buildStars(),
      ],
    );
  }

  List<Widget> _buildStars() {
    final positions = [
      const Offset(50, 40),
      const Offset(200, 50),
      const Offset(40, 180),
      const Offset(210, 170),
      const Offset(130, 20),
      const Offset(120, 220),
    ];
    return positions.asMap().entries.map((entry) {
      final i = entry.key;
      final pos = entry.value;
      final delay = i * 0.1;
      final itemProgress = ((progress - delay) / (1 - delay)).clamp(0.0, 1.0);
      return Positioned(
        left: pos.dx,
        top: pos.dy,
        child: Opacity(
          opacity: itemProgress,
          child: Transform.scale(
            scale: 0.3 + itemProgress * 0.7,
            child: Icon(
              Icons.star,
              size: 16,
              color: colorScheme.tertiary,
            ),
          ),
        ),
      );
    }).toList();
  }
}
