import 'package:cached_network_image/cached_network_image.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart'
    hide RoundedPolygon, CornerRounding;

import '../../core/build_flags.dart';
import '../../core/layout/page_layout.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/utils/app_haptics.dart';
import '../../widgets/scroll_aware_app_bar.dart';
import '../update/update_web_links.dart';
import 'credits_data.g.dart';

/// 鳴謝頁：按倉庫分組列出相關的人，點倉庫開倉庫、點人開個人主頁。
///
/// 名單在開發期由 `scripts/tools/gen_credits.dart` 抓好並隨包打包；
/// 頭像捲到時才從 GitHub 下載並快取，下載不到或沒有帳號就用 GitHub 的預設頭像。
class CreditsPage extends StatelessWidget {
  const CreditsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: glassBackLeading(context),
        title: const Text('鳴謝'),
      ),
      body: ContentWidth(
        maxWidth: AppLayout.readableMaxWidth,
        // 有的倉庫上百人，每段都要能延遲建構，所以用 sliver 而非整組一個子項。
        child: CustomScrollView(
          slivers: [
            const SliverPadding(padding: EdgeInsets.only(top: AppSpacing.sm)),
            for (final repo in kCreditRepos)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  0,
                  AppSpacing.lg,
                  AppSpacing.lg,
                ),
                sliver: _RepoGroup(repo),
              ),
            SliverPadding(
              padding: EdgeInsets.only(
                bottom: AppSpacing.sm + MediaQuery.paddingOf(context).bottom,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一個倉庫一組 M3E 分段卡片（sliver）：第 0 段是倉庫，其餘每段一個人，
/// 倉庫擁有者用主色底強調。
class _RepoGroup extends StatefulWidget {
  const _RepoGroup(this.repo);

  final CreditRepo repo;

  @override
  State<_RepoGroup> createState() => _RepoGroupState();
}

class _RepoGroupState extends State<_RepoGroup> {
  /// tv: 目前聚焦的段，供 OK 鍵取用。
  int _focusedIndex = 0;

  bool _isOwner(CreditPerson person) =>
      person.login?.toLowerCase() ==
      widget.repo.path.split('/').first.toLowerCase();

  String? _urlAt(int index) => index == 0
      ? 'https://github.com/${widget.repo.path}'
      : widget.repo.people[index - 1].url;

  void _open(int index) {
    final url = _urlAt(index);
    if (url == null) return;
    AppHaptics.tick(HapticCategory.listItem);
    openUpdateWebPage(url);
  }

  @override
  Widget build(BuildContext context) {
    final repo = widget.repo;
    final itemCount = repo.people.length + 1;
    // 直接用單段元件：整組清單元件只能給所有段同一個底色。
    final list = SliverList.builder(
      itemCount: itemCount,
      itemBuilder: (context, index) => M3ESegmentedItem(
        index: index,
        position: calculateSegmentedItemPosition(index, itemCount),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        outerRadius: AppRadius.xl,
        innerRadius: AppRadius.xs,
        color: index > 0 && _isOwner(repo.people[index - 1])
            ? Theme.of(context).colorScheme.primaryContainer
            : null,
        // 觸覺由 _open 按 listItem 類別發出，不讓元件重複震動。
        haptic: M3EHapticFeedback.none,
        // tv: 沒有連結的段也要能聚焦，否則遙控器過不了連續的無連結段。
        onTap: isTvDevice || _urlAt(index) != null ? _open : null,
        onFocusChange: (focused) {
          if (focused) _focusedIndex = index;
        },
        child: index == 0
            ? _repoRow(context, repo)
            : _personRow(context, repo.people[index - 1]),
      ),
    );
    if (!isTvDevice) return list;
    // tv: 分段元件只認 Enter / Space，遙控器 OK 走 ActivateIntent，需自行接上。
    return Actions(
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _open(_focusedIndex);
            return null;
          },
        ),
      },
      child: list,
    );
  }

  Widget _repoRow(BuildContext context, CreditRepo repo) {
    final colors = Theme.of(context).colorScheme;
    final parts = repo.path.split('/');
    return _row(
      context,
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: colors.primaryContainer,
          borderRadius: AppRadius.mdAll,
        ),
        child: Icon(Icons.code_rounded, color: colors.onPrimaryContainer),
      ),
      title: parts.last,
      titleStyle: Theme.of(
        context,
      ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      subtitle: repo.note,
      trailing: Icon(
        Icons.open_in_new_rounded,
        size: 18,
        color: colors.onSurfaceVariant,
      ),
    );
  }

  Widget _personRow(BuildContext context, CreditPerson person) {
    final theme = Theme.of(context);
    final ownerColor = _isOwner(person)
        ? theme.colorScheme.onPrimaryContainer
        : null;
    return _row(
      context,
      leading: ClipOval(child: _avatar(theme.colorScheme, person.avatar)),
      title: person.name,
      titleStyle: ownerColor == null
          ? theme.textTheme.bodyLarge
          : theme.textTheme.bodyLarge?.copyWith(
              color: ownerColor,
              fontWeight: FontWeight.w700,
            ),
      subtitle: person.login == null ? '非 GitHub 帳號' : '@${person.login}',
      subtitleColor: ownerColor,
    );
  }

  Widget _avatar(ColorScheme colors, String? url) {
    // 圖檔是 GitHub 預設頭像的淺色部分，其餘透明，兩色都由主題決定。
    final fallback = ColoredBox(
      color: colors.secondary,
      child: Image(
        image: const AssetImage('assets/images/credits_default_avatar.png'),
        color: colors.secondaryContainer,
        width: 40,
        height: 40,
      ),
    );
    if (url == null) return fallback;
    return CachedNetworkImage(
      imageUrl: url,
      width: 40,
      height: 40,
      fit: BoxFit.cover,
      placeholder: (_, _) => fallback,
      errorWidget: (_, _, _) => fallback,
    );
  }

  Widget _row(
    BuildContext context, {
    required Widget leading,
    required String title,
    required TextStyle? titleStyle,
    required String subtitle,
    Color? subtitleColor,
    Widget? trailing,
  }) {
    final theme = Theme.of(context);
    return Row(
      children: [
        leading,
        const SizedBox(width: AppSpacing.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: titleStyle),
              Text(
                subtitle,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: subtitleColor ?? theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: AppSpacing.sm),
          trailing,
        ],
      ],
    );
  }
}
