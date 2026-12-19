import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nihongo_evolution/features/vocab/deck_list_page.dart';
import 'package:nihongo_evolution/features/vocab/vocab_repository.dart';

/// 首页仪表盘数据模型（绑定当前锁定的目标词书）
class HomeDashboardData {
  const HomeDashboardData({
    required this.deck,
    required this.todayStats,
  });

  final VocabDeckSummary deck;
  final TodayStudyStats todayStats;

  int get todayTotalCount =>
      todayStats.newWordsCount + todayStats.reviewCount;
}

/// 首页数据 Provider（切换词单或提交背词后自动刷新）
final homeDashboardProvider = FutureProvider<HomeDashboardData>((ref) async {
  final currentLevel = ref.watch(targetLevelProvider);
  final repo = ref.watch(vocabRepositoryProvider);
  final deck = await repo.getDeckSummary(currentLevel);
  final stats = await repo.getTodayStats();

  return HomeDashboardData(
    deck: deck,
    todayStats: stats,
  );
});

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  Future<void> _openDeckSwitcher(BuildContext context, WidgetRef ref) async {
    ref.invalidate(allDeckSummariesProvider);
    await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const DeckListPage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dashboardAsync = ref.watch(homeDashboardProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('今日进化'),
        actions: [
          IconButton(
            tooltip: '刷新数据',
            onPressed: () => ref.invalidate(homeDashboardProvider),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: dashboardAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Text('加载失败：$error'),
        ),
        data: (data) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildLockedDeckCard(context, ref, data, colorScheme),
                const SizedBox(height: 16),
                _buildTodayBreakdownRow(context, data, colorScheme),
                const SizedBox(height: 20),
                Text(
                  '快捷入口',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                const SizedBox(height: 10),
                _buildQuickEntryCard(
                  context,
                  icon: Icons.library_books_rounded,
                  title: '在学词单',
                  subtitle: '查看 N5–N1 全部考纲词书与学习进度',
                  onTap: () => _openDeckSwitcher(context, ref),
                ),
                const SizedBox(height: 10),
                _buildQuickEntryCard(
                  context,
                  icon: Icons.menu_book_rounded,
                  title: '精读与跟读',
                  subtitle: '文章精读、假名标注与影子跟读（阶段三）',
                  onTap: () => context.go('/reading'),
                ),
                const SizedBox(height: 10),
                _buildQuickEntryCard(
                  context,
                  icon: Icons.assignment_rounded,
                  title: 'JLPT 真题模考',
                  subtitle: 'N5–N1 模拟测试与错题归档',
                  onTap: () => context.go('/exam'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLockedDeckCard(
    BuildContext context,
    WidgetRef ref,
    HomeDashboardData data,
    ColorScheme colorScheme,
  ) {
    final deck = data.deck;

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            // 上半区：词书封面 + 名称进度 + 切换入口
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 50,
                  height: 62,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.menu_book_rounded,
                        size: 20,
                        color: colorScheme.onPrimaryContainer,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        deck.level,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              deck.title,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton(
                            onPressed: () => _openDeckSwitcher(context, ref),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('切换'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Text(
                            '${deck.learnedCount}',
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            ' / ${deck.totalCount}',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(color: colorScheme.onSurfaceVariant),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: LinearProgressIndicator(
                              value: deck.progress,
                              minHeight: 7,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Divider(height: 1),
            const SizedBox(height: 16),
            // 下半区：等待复习 / 今日学习 + 开始背词主按钮
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      _DeckCounter(
                        value: '${deck.dueReviewCount}',
                        label: '等待复习',
                      ),
                      const SizedBox(width: 28),
                      _DeckCounter(
                        value: '${data.todayTotalCount}',
                        label: '今日学习',
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: () => context.go('/vocab'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 14,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  child: const Text(
                    '开始背词',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTodayBreakdownRow(
    BuildContext context,
    HomeDashboardData data,
    ColorScheme colorScheme,
  ) {
    return Row(
      children: [
        Expanded(
          child: _MetricTile(
            label: '词书进度',
            value: '${data.deck.percent}%',
            colorScheme: colorScheme,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _MetricTile(
            label: '今日新学',
            value: '${data.todayStats.newWordsCount}',
            colorScheme: colorScheme,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _MetricTile(
            label: '今日复习',
            value: '${data.todayStats.reviewCount}',
            colorScheme: colorScheme,
          ),
        ),
      ],
    );
  }

  Widget _buildQuickEntryCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: ListTile(
        leading: Icon(icon, color: colorScheme.primary),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onTap,
      ),
    );
  }
}

class _DeckCounter extends StatelessWidget {
  const _DeckCounter({
    required this.value,
    required this.label,
  });

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
        ),
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.colorScheme,
  });

  final String label;
  final String value;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.primary,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}