import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nihongo_evolution/core/services/tts_service.dart';
import 'package:nihongo_evolution/features/home/home_page.dart';
import 'package:nihongo_evolution/features/vocab/srs_calculator.dart';
import 'package:nihongo_evolution/features/vocab/vocab_repository.dart';

class VocabPage extends ConsumerStatefulWidget {
  const VocabPage({super.key});

  @override
  ConsumerState<VocabPage> createState() => _VocabPageState();
}

class _VocabPageState extends ConsumerState<VocabPage> {
  static const List<String> _levels = ['全部', 'N5', 'N4', 'N3', 'N2', 'N1'];

  String _selectedLevel = '全部';
  List<VocabStudyCard> _queue = [];
  TodayStudyStats _stats = const TodayStudyStats(
    newWordsCount: 0,
    reviewCount: 0,
  );
  bool _isLoading = true;
  bool _isRevealed = false;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final repo = ref.read(vocabRepositoryProvider);
    final cards = await repo.getTodayStudyCards(jlptLevel: _selectedLevel);
    final stats = await repo.getTodayStats();

    if (!mounted) return;
    setState(() {
      _queue = cards;
      _stats = stats;
      _isRevealed = false;
      _isLoading = false;
    });
  }

  Future<void> _selectLevel(String level) async {
    if (_selectedLevel == level) return;
    await ref.read(ttsServiceProvider).stop();
    setState(() => _selectedLevel = level);
    await _loadData();
  }

  Future<void> _speak(String text) async {
    await ref.read(ttsServiceProvider).speak(text);
  }

  void _revealCard() {
    if (_isRevealed || _queue.isEmpty) return;
    setState(() => _isRevealed = true);
    _speak(_queue.first.item.word);
  }

  Future<void> _handleRating(ReviewRating rating) async {
    if (_queue.isEmpty || _isSubmitting) return;
    setState(() => _isSubmitting = true);

    await ref.read(ttsServiceProvider).stop();

    final currentCard = _queue.first;
    final repo = ref.read(vocabRepositoryProvider);
    final updatedProgress = await repo.submitReview(currentCard, rating);
    final updatedStats = await repo.getTodayStats();
    ref.invalidate(homeDashboardProvider);

    if (!mounted) return;
    setState(() {
      _queue.removeAt(0);
      // 选“忘记”时，把卡片排回本轮队列末尾，方便当场巩固
      if (rating == ReviewRating.again) {
        _queue.add(
          VocabStudyCard(
            item: currentCard.item,
            progress: updatedProgress,
          ),
        );
      }
      _stats = updatedStats;
      _isRevealed = false;
      _isSubmitting = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('背单词'),
        actions: [
          IconButton(
            tooltip: '刷新队列',
            onPressed: _loadData,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              _buildLevelFilter(colorScheme),
              const SizedBox(height: 12),
              _buildStatsBar(colorScheme),
              const SizedBox(height: 16),
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _queue.isEmpty
                        ? _buildCompletedView(colorScheme)
                        : _buildFlashcard(_queue.first, colorScheme),
              ),
              const SizedBox(height: 16),
              if (!_isLoading && _queue.isNotEmpty)
                _buildActionArea(colorScheme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLevelFilter(ColorScheme colorScheme) {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _levels.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final level = _levels[index];
          final isSelected = level == _selectedLevel;
          return ChoiceChip(
            label: Text(level),
            selected: isSelected,
            selectedColor: colorScheme.primaryContainer,
            onSelected: (_) => _selectLevel(level),
          );
        },
      ),
    );
  }

  Widget _buildStatsBar(ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _StatItem(label: '剩余待学', value: '${_queue.length}'),
          _StatItem(label: '今日新学', value: '${_stats.newWordsCount}'),
          _StatItem(label: '今日复习', value: '${_stats.reviewCount}'),
        ],
      ),
    );
  }

  Widget _buildFlashcard(VocabStudyCard card, ColorScheme colorScheme) {
    final item = card.item;

    return GestureDetector(
      onTap: _revealCard,
      child: Card(
        elevation: 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Chip(
                    label: Text(item.jlptLevel),
                    backgroundColor: colorScheme.primaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Chip(
                    label: Text(card.isNew ? '新词' : '复习'),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Text(
                item.word,
                style: Theme.of(context).textTheme.displayMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () => _speak(item.word),
                icon: const Icon(Icons.volume_up_rounded),
                label: const Text('朗读单词'),
              ),
              const SizedBox(height: 16),
              if (!_isRevealed)
                Text(
                  '点击卡片或下方按钮查看读音与释义',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                )
              else ...[
                Text(
                  item.reading,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        color: colorScheme.primary,
                      ),
                ),
                const SizedBox(height: 12),
                Text(
                  item.meaning,
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                if (item.exampleJp != null && item.exampleJp!.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Divider(),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          item.exampleJp!,
                          style: Theme.of(context).textTheme.bodyLarge,
                          textAlign: TextAlign.center,
                        ),
                      ),
                      IconButton(
                        tooltip: '朗读例句',
                        onPressed: () => _speak(item.exampleJp!),
                        icon: Icon(
                          Icons.volume_up_rounded,
                          color: colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                  if (item.exampleCn != null && item.exampleCn!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      item.exampleCn!,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActionArea(ColorScheme colorScheme) {
    if (!_isRevealed) {
      return SizedBox(
        width: double.infinity,
        height: 52,
        child: FilledButton(
          onPressed: _revealCard,
          child: const Text('显示答案'),
        ),
      );
    }

    return Row(
      children: [
        _RatingButton(
          label: '忘记',
          subLabel: '10分钟',
          color: Colors.red.shade600,
          onTap: _isSubmitting ? null : () => _handleRating(ReviewRating.again),
        ),
        const SizedBox(width: 8),
        _RatingButton(
          label: '模糊',
          subLabel: '缩短',
          color: Colors.orange.shade700,
          onTap: _isSubmitting ? null : () => _handleRating(ReviewRating.hard),
        ),
        const SizedBox(width: 8),
        _RatingButton(
          label: '认识',
          subLabel: '正常',
          color: Colors.green.shade600,
          onTap: _isSubmitting ? null : () => _handleRating(ReviewRating.good),
        ),
        const SizedBox(width: 8),
        _RatingButton(
          label: '秒懂',
          subLabel: '拉长',
          color: colorScheme.primary,
          onTap: _isSubmitting ? null : () => _handleRating(ReviewRating.easy),
        ),
      ],
    );
  }

  Widget _buildCompletedView(ColorScheme colorScheme) {
    final title = _selectedLevel == '全部'
        ? '今日词卡已全部完成！'
        : '$_selectedLevel 今日词卡已全部完成！';

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.check_circle_outline_rounded,
            size: 72,
            color: colorScheme.primary,
          ),
          const SizedBox(height: 16),
          Text(
            title,
            style: Theme.of(context).textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            '新学 ${_stats.newWordsCount} 词 · 复习 ${_stats.reviewCount} 次',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: _loadData,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('检查新的复习任务'),
          ),
        ],
      ),
    );
  }
}

class _StatItem extends StatelessWidget {
  const _StatItem({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _RatingButton extends StatelessWidget {
  const _RatingButton({
    required this.label,
    required this.subLabel,
    required this.color,
    required this.onTap,
  });

  final String label;
  final String subLabel;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: color,
          padding: const EdgeInsets.symmetric(vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(
              subLabel,
              style: const TextStyle(fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}