import 'dart:math' as math;

import 'package:m3e_core/m3e_core.dart'
    show M3EFloatingToolbarDefaults, M3EMotion;
import 'package:material_ui/material_ui.dart';

/// 懸浮底欄的高度（M3E floating toolbar 標準容器高）。
const double kFloatingNavHeight = M3EFloatingToolbarDefaults.containerSize;

/// 懸浮底欄與系統手勢條的間距；和懸浮播放器相同。
const double kFloatingNavBottomGap = 12;

/// 懸浮底欄佔用的高度（不含系統手勢條）。
const double kFloatingNavExtent = kFloatingNavHeight + kFloatingNavBottomGap;

/// 底欄陰影向外暈開的範圍；滑出畫面時要一併帶走。
const double kFloatingNavShadowExtent = 8;

const double _kPadding = 8;
const double _kGap = M3EFloatingToolbarDefaults.itemSpacing;
const double _kTarget = 48;
const double _kIcon = 24;
const double _kPillHeight = 40;

/// 選中項只有圖示時的膠囊寬（M3E 導航項的指示器寬）。
const double _kPillWidth = 56;
const double _kLabelledMaxWidth = 64;

/// 各項的寬度：未選中、選中，以及選中項是否放得下文字。
///
/// 容器依內容收緊，最寬到「可用寬度 − 左右各 16dp」；項目太多時先縮窄未選中項。
@visibleForTesting
({double item, double selected, bool showLabel}) floatingNavItemWidths({
  required double available,
  required int count,
  required double labelWidth,
  required NavigationDestinationLabelBehavior behavior,
}) {
  final double room =
      available -
      M3EFloatingToolbarDefaults.screenOffset * 2 -
      _kPadding * 2 -
      _kGap * (count - 1);
  final double even = room / count;
  if (behavior == NavigationDestinationLabelBehavior.alwaysShow) {
    final double width = math.min(even, _kLabelledMaxWidth);
    return (item: width, selected: width, showLabel: true);
  }
  if (behavior == NavigationDestinationLabelBehavior.onlyShowSelected &&
      count > 1) {
    // 圖示 + 4dp + 文字，左右各 16dp；放不下時內距可縮到 12dp。
    final double content = _kIcon + 4 + labelWidth;
    for (final double item in const [_kTarget, 40]) {
      final double left = room - item * (count - 1);
      if (left >= content + 24) {
        return (
          item: item,
          selected: math.min(left, content + 32),
          showLabel: true,
        );
      }
    }
  }
  final double selected = math.min(_kPillWidth, math.max(even, _kTarget));
  final double item = count > 1
      ? math.min(_kTarget, (room - selected) / (count - 1))
      : _kTarget;
  return (item: item, selected: selected, showLabel: false);
}

/// M3E 懸浮底欄。
///
/// M3E 沒有「懸浮導航列」這個元件；容器照 floating toolbar 的規格（64dp 高、
/// 全圓角、8dp 內距、4dp 項目間距、依內容收緊），項目照導航項的規格：
/// - 只顯示目前頁文字：圖示與文字橫排在同一個 40dp 膠囊裡；
/// - 不顯示文字：只有圖示，選中項是 56×40 膠囊；
/// - 全部顯示文字：直排，56×32 膠囊、文字在下方。
///
/// 滑動時整條滑出畫面，由外層負責位移。
class FloatingNavBar extends StatelessWidget {
  const FloatingNavBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<NavigationDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final behavior =
        theme.navigationBarTheme.labelBehavior ??
        NavigationDestinationLabelBehavior.alwaysShow;
    final style = theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12);
    final int count = destinations.length;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: SizedBox(
        height: kFloatingNavHeight,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final painter = TextPainter(
              text: TextSpan(
                text: destinations[selectedIndex.clamp(0, count - 1)].label,
                style: style,
              ),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            )..layout();
            final double labelWidth = painter.width.ceilToDouble();
            painter.dispose();
            final widths = floatingNavItemWidths(
              available: constraints.maxWidth,
              count: count,
              labelWidth: labelWidth,
              behavior: behavior,
            );
            return Center(
              child: Material(
                color: theme.colorScheme.surfaceContainer,
                surfaceTintColor: Colors.transparent,
                elevation: M3EFloatingToolbarDefaults.expandedElevation,
                shape: M3EFloatingToolbarDefaults.containerShape,
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _kPadding),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (int i = 0; i < count; i++) ...[
                        if (i > 0) const SizedBox(width: _kGap),
                        _NavItem(
                          destination: destinations[i],
                          selected: i == selectedIndex,
                          vertical:
                              behavior ==
                              NavigationDestinationLabelBehavior.alwaysShow,
                          showLabel: widths.showLabel,
                          width: widths.item,
                          selectedWidth: widths.selected,
                          labelStyle: style,
                          onTap: () => onSelected(i),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    required this.destination,
    required this.selected,
    required this.vertical,
    required this.showLabel,
    required this.width,
    required this.selectedWidth,
    required this.labelStyle,
    required this.onTap,
  });

  final NavigationDestination destination;
  final bool selected;
  final bool vertical;
  final bool showLabel;
  final double width;
  final double selectedWidth;
  final TextStyle labelStyle;
  final VoidCallback onTap;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem>
    with SingleTickerProviderStateMixin {
  static final _motion = M3EMotion.standardSpatialFast.toMotion();

  late final AnimationController _t = AnimationController.unbounded(
    vsync: this,
    value: widget.selected ? 1 : 0,
  );

  @override
  void didUpdateWidget(_NavItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected) return;
    final double target = widget.selected ? 1 : 0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _t.value = target;
      return;
    }
    _t
        .animateWith(
          _motion.createSimulation(
            start: _t.value,
            end: target,
            velocity: _t.velocity,
          ),
        )
        .then((_) {
          if (mounted) _t.value = widget.selected ? 1 : 0;
        });
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final Widget body = AnimatedBuilder(
      animation: _t,
      child: widget.destination.icon,
      builder: (context, icon) => widget.vertical
          ? _buildVertical(cs, icon!)
          : _buildHorizontal(cs, icon!),
    );
    return Semantics(
      container: true,
      button: true,
      selected: widget.selected,
      label: widget.destination.label,
      onTap: widget.onTap,
      child: ExcludeSemantics(
        // 長按顯示名稱；有文字時不必再提示。
        child: widget.vertical
            ? body
            : Tooltip(message: widget.destination.label, child: body),
      ),
    );
  }

  Widget _buildHorizontal(ColorScheme cs, Widget icon) {
    final double t = _t.value.clamp(0.0, 1.0);
    // 寬度不夾在 0–1，保留彈簧的回彈；兩側同時變化，整條寬度大致不動。
    final double width = math.max(
      24,
      widget.width + (widget.selectedWidth - widget.width) * _t.value,
    );
    final Color color = Color.lerp(
      cs.onSurfaceVariant,
      cs.onSecondaryContainer,
      t,
    )!;
    return _tappable(
      width: width,
      pillWidth: width,
      pillHeight: _kPillHeight,
      child: Center(
        child: _Pill(
          width: width,
          height: _kPillHeight,
          color: cs.secondaryContainer.withValues(
            alpha: cs.secondaryContainer.a * t,
          ),
          child: ClipRect(
            child: OverflowBox(
              minWidth: 0,
              maxWidth: double.infinity,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconTheme.merge(
                    data: IconThemeData(color: color, size: _kIcon),
                    child: icon,
                  ),
                  if (widget.showLabel && t > 0)
                    ClipRect(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        widthFactor: t,
                        child: Opacity(
                          opacity: t,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Text(
                              widget.destination.label,
                              maxLines: 1,
                              softWrap: false,
                              style: widget.labelStyle.copyWith(color: color),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVertical(ColorScheme cs, Widget icon) {
    final double t = _t.value.clamp(0.0, 1.0);
    final double pill = math.min(_kPillWidth, widget.width);
    return _tappable(
      width: widget.width,
      pillWidth: widget.width,
      pillHeight: kFloatingNavHeight,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: pill,
            height: 32,
            child: Center(
              child: _Pill(
                width: math.max(0, pill * (0.5 + 0.5 * _t.value)),
                height: 32,
                color: cs.secondaryContainer.withValues(
                  alpha: cs.secondaryContainer.a * t,
                ),
                child: OverflowBox(
                  minWidth: 0,
                  maxWidth: _kIcon,
                  child: IconTheme.merge(
                    data: IconThemeData(
                      color: Color.lerp(
                        cs.onSurfaceVariant,
                        cs.onSecondaryContainer,
                        t,
                      ),
                      size: _kIcon,
                    ),
                    child: icon,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            widget.destination.label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: widget.labelStyle.copyWith(
              height: 1.2,
              color: Color.lerp(cs.onSurfaceVariant, cs.secondary, t),
            ),
          ),
        ],
      ),
    );
  }

  /// 觸控範圍是整條底欄高，波紋只畫在膠囊大小。
  Widget _tappable({
    required double width,
    required double pillWidth,
    required double pillHeight,
    required Widget child,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: SizedBox(
        width: width,
        height: kFloatingNavHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            child,
            Center(
              child: SizedBox(
                width: pillWidth,
                height: pillHeight,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: widget.onTap,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.width,
    required this.height,
    required this.color,
    required this.child,
  });

  final double width;
  final double height;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: DecoratedBox(
      decoration: ShapeDecoration(color: color, shape: const StadiumBorder()),
      child: child,
    ),
  );
}
