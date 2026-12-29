import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart' hide RoundedPolygon, CornerRounding;

import '../../core/build_flags.dart';
import '../../core/layout/page_layout.dart';
import '../../core/theme/app_dimens.dart';
import '../../core/utils/app_haptics.dart';
import '../../widgets/scroll_aware_app_bar.dart';
import '../update/update_web_links.dart';
import 'credits_data.g.dart';

/// 鳴謝頁：按倉庫分組列出相關的人，點倉庫開倉庫、點人開個人主頁。
///
/// 名字與頭像在開發期由 `scripts/tools/gen_credits.dart` 抓好並隨包打包，
/// 本頁執行時不連網。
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
        child: ListView.separated(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
          ),
          itemCount: kCreditRepos.length,
          separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.lg),
          itemBuilder: (context, index) => _RepoGroup(kCreditRepos[index]),
        ),
      ),
    );
  }
}

/// 一個倉庫一組 M3E 分段卡片：第 0 段是倉庫，其餘每段一個人。
class _RepoGroup extends StatefulWidget {
  const _RepoGroup(this.repo);

  final CreditRepo repo;

  @override
  State<_RepoGroup> createState() => _RepoGroupState();
}

class _RepoGroupState extends State<_RepoGroup> {
  /// tv: 目前聚焦的段，供 OK 鍵取用。
  int _focusedIndex = 0;

  void _open(int index) {
    AppHaptics.tick(HapticCategory.listItem);
    final repo = widget.repo;
    openUpdateWebPage(
      index == 0
          ? 'https://github.com/${repo.path}'
          : repo.people[index - 1].url,
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = widget.repo;
    final list = M3ESegmentedList(
      itemCount: repo.people.length + 1,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      outerRadius: AppRadius.xl,
      innerRadius: AppRadius.xs,
      // 觸覺由 _open 按 listItem 類別發出，不讓元件重複震動。
      haptic: M3EHapticFeedback.none,
      onTap: _open,
      onFocusChange: (index, focused) {
        if (focused) _focusedIndex = index;
      },
      itemBuilder: (context, index) => index == 0
          ? _repoRow(context, repo)
          : _personRow(context, repo.people[index - 1]),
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
    return _row(
      context,
      leading: CircleAvatar(
        backgroundColor: theme.colorScheme.surfaceContainerHighest,
        foregroundImage: AssetImage(person.avatar),
      ),
      title: person.name,
      titleStyle: theme.textTheme.bodyLarge,
      subtitle: '@${person.login}',
    );
  }

  Widget _row(
    BuildContext context, {
    required Widget leading,
    required String title,
    required TextStyle? titleStyle,
    required String subtitle,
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
                  color: theme.colorScheme.onSurfaceVariant,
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
