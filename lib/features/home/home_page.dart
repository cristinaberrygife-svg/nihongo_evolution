import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nihongo_evolution/features/vocab/vocab_repository.dart';

/// 首页仪表盘数据模型
class HomeDashboardData {
  const HomeDashboardData({
    required this.remainingCount,
    required this.newWordsCount,
    required this.reviewCount,
    this.dailyGoal = 10,
  });

  final int remainingCount;
  final int newWordsCount;
  final int reviewCount;
  final int dailyGoal;

  int get completedCount => newWordsCount + reviewCount;

  double get progress => (completedCount / dailyGoal).clamp(0.0, 1.0);
}

/// 首页数据 Provider（背词提交后会自动刷新）
final homeDashboardProvider = FutureProvider<HomeDashboardData>((ref) async {
  final repo = ref.watch(vocabRepositoryProvider);
  final cards = await repo.getTodayStudyCards();
  final stats = await repo.getTodayStats();

  return HomeDashboardData(
    remainingCount: cards.length,
    newWordsCount: stats.newWordsCount,
    reviewCount: stats.reviewCount,
  );
});

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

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
                _buildHeroCard(context, data, colorScheme),
                const SizedBox(height: 16),
                _buildStatsRow(context, data, colorScheme),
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

  Widget _buildHeroCard(
    BuildContext context,
    HomeDashboardData data,
    ColorScheme colorScheme,
  ) {
    final isAllDone = data.remainingCount == 0;

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '每日学习目标',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                Text(
                  '${data.completedCount} / ${data.dailyGoal} 次',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: data.progress,
              minHeight: 10,
              borderRadius: BorderRadius.circular(8),
            ),
            const SizedBox(height: 12),
            Text(
              isAllDone
                  ? '今日待学词卡已全部清空，保持节奏！'
                  : '当前还有 ${data.remainingCount} 张词卡等待学习或复习。',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton.icon(
                onPressed: () => context.go('/vocab'),
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(isAllDone ? '进入背词页复盘' : '开始今日背词'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatsRow(
    BuildContext context,
    HomeDashboardData data,
    ColorScheme colorScheme,
  ) {
    return Row(
      children: [
        Expanded(
          child: _MetricTile(
            label: '待学词卡',
            value: '${data.remainingCount}',
            colorScheme: colorScheme,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _MetricTile(
            label: '今日新学',
            value: '${data.newWordsCount}',
            colorScheme: colorScheme,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _MetricTile(
            label: '今日复习',
            value: '${data.reviewCount}',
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