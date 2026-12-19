import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nihongo_evolution/core/services/tts_service.dart';
import 'package:nihongo_evolution/core/utils/kana_romaji.dart';
import 'package:nihongo_evolution/features/home/home_page.dart';
import 'package:nihongo_evolution/features/vocab/deck_list_page.dart';
import 'package:nihongo_evolution/features/vocab/srs_calculator.dart';
import 'package:nihongo_evolution/features/vocab/vocab_repository.dart';
import 'vocab_ai_section.dart';
import 'study_settings_dialog.dart';
import 'study_settings_service.dart';
import 'vocab_quiz_page.dart';

class VocabPage extends ConsumerStatefulWidget {
  const VocabPage({super.key});

  @override
  ConsumerState<VocabPage> createState() => _VocabPageState();
}

class _VocabPageState extends ConsumerState<VocabPage> {
  List<VocabStudyCard> _queue = [];
  List<VocabStudyCard> _sessionCards = [];
  TodayStudyStats _stats = const TodayStudyStats(
    newWordsCount: 0,
    reviewCount: 0,
  );
  int _sessionTotal = 0;
  int _sessionCompleted = 0;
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
    final currentLevel = ref.read(targetLevelProvider);
    final settings = ref.read(studySettingsProvider);
    final repo = ref.read(vocabRepositoryProvider);

    final rawCards = await repo.getTodayStudyCards(jlptLevel: currentLevel);
    final stats = await repo.getTodayStats();

    // 按今日剩余配额与单次复习数量筛选本轮队列
    var remainingNew =
        (settings.dailyNewLimit - stats.newWordsCount).clamp(0, settings.dailyNewLimit);
    var remainingReview =
        (settings.dailyReviewLimit - stats.reviewCount).clamp(0, settings.dailyReviewLimit);

    final filtered = <VocabStudyCard>[];
    for (final card in rawCards) {
      if (filtered.length >= settings.sessionBatchSize) break;
      if (card.isNew) {
        if (remainingNew > 0) {
          filtered.add(card);
          remainingNew--;
        }
      } else {
        if (remainingReview > 0) {
          filtered.add(card);
          remainingReview--;
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _queue = filtered;
      _sessionCards = List<VocabStudyCard>.from(filtered);
      _stats = stats;
      _sessionTotal = filtered.length;
      _sessionCompleted = 0;
      _isRevealed = false;
      _isLoading = false;
    });
  }

  Future<void> _speak(String text, {bool slow = false}) async {
    await ref.read(ttsServiceProvider).speak(text, slow: slow);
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
    ref.invalidate(allDeckSummariesProvider);

    if (!mounted) return;
    setState(() {
      _queue.removeAt(0);
      if (rating == ReviewRating.again) {
        // 选“忘记”时放回本轮队尾，当场巩固，不计入本轮已完成
        _queue.add(
          VocabStudyCard(
            item: currentCard.item,
            progress: updatedProgress,
          ),
        );
      } else {
        _sessionCompleted++;
      }
      _stats = updatedStats;
      _isRevealed = false;
      _isSubmitting = false;
    });
  }

  void _openQuiz(VocabQuizMode mode, String currentLevel) {
    if (_sessionCards.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VocabQuizPage(
          levelLabel: currentLevel,
          cards: _sessionCards,
          initialMode: mode,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final currentLevel = ref.watch(targetLevelProvider);

    ref.listen<String>(targetLevelProvider, (previous, next) {
      if (previous != next) {
        ref.read(ttsServiceProvider).stop();
        _loadData();
      }
    });

    final sessionProgress = _sessionTotal == 0
        ? 0.0
        : (_sessionCompleted / _sessionTotal).clamp(0.0, 1.0);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Text(
              '$currentLevel 词单',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: sessionProgress,
                  minHeight: 8,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '$_sessionCompleted/$_sessionTotal',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '学习计划设置',
            onPressed: () async {
              final saved = await showStudySettingsDialog(context);
              if (saved) {
                _loadData();
              }
            },
            icon: const Icon(Icons.tune_rounded),
          ),
          IconButton(
            tooltip: '刷新队列',
            onPressed: _loadData,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            children: [
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _queue.isEmpty
                        ? _buildCompletedView(colorScheme, currentLevel)
                        : _buildDictionaryCard(_queue.first, colorScheme),
              ),
              const SizedBox(height: 14),
              if (!_isLoading && _queue.isNotEmpty)
                _buildActionArea(colorScheme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDictionaryCard(VocabStudyCard card, ColorScheme colorScheme) {
    final item = card.item;
    final romaji = KanaRomaji.toRomaji(item.reading);

    return Card(
      elevation: 0,
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 顶部：单词 + 声调角标 + 等级/新旧状态标签
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: RichText(
                    text: TextSpan(
                      style: Theme.of(context)
                          .textTheme
                          .displaySmall
                          ?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: colorScheme.primary,
                          ),
                      children: [
                        TextSpan(text: item.word),
                        if (item.pitchAccent != null &&
                            item.pitchAccent!.isNotEmpty)
                          WidgetSpan(
                            alignment: PlaceholderAlignment.top,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: Text(
                                item.pitchAccent!,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _MiniBadge(
                  label: card.isNew ? '新词' : '复习',
                  background: colorScheme.secondaryContainer,
                  foreground: colorScheme.onSecondaryContainer,
                ),
              ],
            ),
            const SizedBox(height: 8),

            // 假名 + 罗马音（翻卡后显示，避免提前剧透读音）
            if (_isRevealed) ...[
              Text(
                romaji.isEmpty
                    ? item.reading
                    : '${item.reading} · $romaji',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      letterSpacing: 0.4,
                    ),
              ),
              const SizedBox(height: 14),
            ] else ...[
              Text(
                '先尝试回忆读音与含义，也可先听发音',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 14),
            ],

            // 双语速发音胶囊按钮（正常发音 / 慢速跟读）
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _AudioPillButton(
                  icon: Icons.volume_up_rounded,
                  label: '发音',
                  onTap: () => _speak(item.word, slow: false),
                ),
                _AudioPillButton(
                  icon: Icons.slow_motion_video_rounded,
                  label: '慢速',
                  onTap: () => _speak(item.word, slow: true),
                ),
              ],
            ),

            if (!_isRevealed) ...[
              const SizedBox(height: 40),
              InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: _revealCard,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    vertical: 36,
                    horizontal: 16,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: Column(
                    children: [
                      Icon(
                        Icons.touch_app_rounded,
                        size: 32,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '点击此处或下方按钮查看完整词条',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
            ] else ...[
              const SizedBox(height: 20),
              const Divider(height: 1),
              const SizedBox(height: 18),

              // 释义区：词性 + 中文 + 日文释义（如有）
              _MeaningRow(
                tag: item.partOfSpeech != null && item.partOfSpeech!.isNotEmpty
                    ? item.partOfSpeech!
                    : '中文',
                content: item.meaning,
                isPrimary: true,
              ),
              if (item.meaningJp != null && item.meaningJp!.isNotEmpty) ...[
                const SizedBox(height: 12),
                _MeaningRow(
                  tag: '日文',
                  content: item.meaningJp!,
                ),
              ],

            const SizedBox(height: 26),
            VocabAiSection(
                vocabId: item.id,
                word: item.word,
                reading: item.reading,
                meaning: item.meaning,
                partOfSpeech: item.partOfSpeech,
                initialExampleJp: item.exampleJp,
                initialExampleCn: item.exampleCn,
                initialMemoryTip: item.memoryTip,
              ),
              const SizedBox(height: 20),

              // 参考例句区
              _SectionTitle(
                title: '参考例句',
                trailing: item.exampleJp != null && item.exampleJp!.isNotEmpty
                    ? IconButton(
                        tooltip: '朗读例句',
                        onPressed: () => _speak(item.exampleJp!),
                        icon: Icon(
                          Icons.volume_up_rounded,
                          color: colorScheme.primary,
                        ),
                      )
                    : null,
              ),
              const SizedBox(height: 10),
              if (item.exampleJp != null && item.exampleJp!.isNotEmpty) ...[
                Text(
                  item.exampleJp!,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        height: 1.5,
                      ),
                ),
                if (item.exampleCn != null && item.exampleCn!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _MiniBadge(
                        label: item.jlptLevel,
                        background: colorScheme.primaryContainer,
                        foreground: colorScheme.onPrimaryContainer,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          item.exampleCn!,
                          style:
                              Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                    height: 1.4,
                                  ),
                        ),
                      ),
                    ],
                  ),
                ],
              ] else ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '该词条暂未收录例句（下一步将支持批量补全与 AI 生成）。',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
              ],

              // 记忆技巧区（有数据时自动展示）
              if (item.memoryTip != null && item.memoryTip!.isNotEmpty) ...[
                const SizedBox(height: 24),
                const _SectionTitle(title: '记忆技巧'),
                const SizedBox(height: 10),
                Text(
                  item.memoryTip!,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        height: 1.5,
                      ),
                ),
              ],
            ],
          ],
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
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: const Text(
            '显示答案',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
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

  Widget _buildCompletedView(ColorScheme colorScheme, String currentLevel) {
    final settings = ref.watch(studySettingsProvider);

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
            '$currentLevel 本轮词卡已全部完成！',
            style: Theme.of(context).textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            '今日新学 ${_stats.newWordsCount}/${settings.dailyNewLimit} 词 · 复习 ${_stats.reviewCount}/${settings.dailyReviewLimit} 次',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 24),
          if (_sessionCards.isNotEmpty) ...[
            Wrap(
              spacing: 12,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () =>
                      _openQuiz(VocabQuizMode.spelling, currentLevel),
                  icon: const Icon(Icons.edit_rounded),
                  label: const Text('开始拼写'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () =>
                      _openQuiz(VocabQuizMode.dictation, currentLevel),
                  icon: const Icon(Icons.hearing_rounded),
                  label: const Text('开始听写'),
                ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          FilledButton.icon(
            onPressed: _loadData,
            icon: const Icon(Icons.refresh_rounded),
            label: Text('再来一组 ${settings.sessionBatchSize} 词'),
          ),
        ],
      ),
    );
  }
}

class _AudioPillButton extends StatelessWidget {
  const _AudioPillButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: colorScheme.onSurface,
        backgroundColor: colorScheme.surfaceContainerLow,
        side: BorderSide(color: colorScheme.outlineVariant),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        shape: const StadiumBorder(),
      ),
    );
  }
}

class _MeaningRow extends StatelessWidget {
  const _MeaningRow({
    required this.tag,
    required this.content,
    this.isPrimary = false,
  });

  final String tag;
  final String content;
  final bool isPrimary;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            tag,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colorScheme.onPrimaryContainer,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            content,
            style: isPrimary
                ? Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    )
                : Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.5),
          ),
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.title,
    this.trailing,
  });

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Container(
          padding: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: colorScheme.primary,
                width: 2.5,
              ),
            ),
          ),
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: foreground,
        ),
      ),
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