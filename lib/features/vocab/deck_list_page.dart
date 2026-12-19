import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nihongo_evolution/features/vocab/vocab_repository.dart';

/// 全部 N5–N1 词书进度列表 Provider
final allDeckSummariesProvider = FutureProvider<List<VocabDeckSummary>>((
  ref,
) async {
  final repo = ref.watch(vocabRepositoryProvider);
  return repo.getAllDeckSummaries();
});

class DeckListPage extends ConsumerWidget {
  const DeckListPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final currentLevel = ref.watch(targetLevelProvider);
    final decksAsync = ref.watch(allDeckSummariesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('切换词单'),
        actions: [
          IconButton(
            tooltip: '刷新进度',
            onPressed: () => ref.invalidate(allDeckSummariesProvider),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: decksAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('加载词单失败：$error')),
        data: (decks) => SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '共 ${decks.length} 本 JLPT 考纲词单',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                    ),
                    Text(
                      '当前固定：$currentLevel',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: decks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final deck = decks[index];
                    final isCurrent = deck.level == currentLevel;
                    return _DeckCard(
                      deck: deck,
                      isCurrent: isCurrent,
                      onSelect: () {
                        ref
                            .read(targetLevelProvider.notifier)
                            .setLevel(deck.level);
                        Navigator.of(context).pop(deck.level);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeckCard extends StatelessWidget {
  const _DeckCard({
    required this.deck,
    required this.isCurrent,
    required this.onSelect,
  });

  final VocabDeckSummary deck;
  final bool isCurrent;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isCurrent ? colorScheme.primary : colorScheme.outlineVariant,
          width: isCurrent ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onSelect,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              _buildCover(colorScheme),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      deck.title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${deck.learnedCount} / ${deck.totalCount} 词',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                        ),
                        Text(
                          '${deck.percent}%',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: deck.progress,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              isCurrent
                  ? FilledButton(
                      onPressed: onSelect,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: const Text('在学'),
                    )
                  : FilledButton.tonal(
                      onPressed: onSelect,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: const Text('学习'),
                    ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCover(ColorScheme colorScheme) {
    return Container(
      width: 52,
      height: 68,
      decoration: BoxDecoration(
        color: isCurrent
            ? colorScheme.primary
            : colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.menu_book_rounded,
            size: 20,
            color: isCurrent
                ? colorScheme.onPrimary
                : colorScheme.onPrimaryContainer,
          ),
          const SizedBox(height: 4),
          Text(
            deck.level,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13,
              color: isCurrent
                  ? colorScheme.onPrimary
                  : colorScheme.onPrimaryContainer,
            ),
          ),
        ],
      ),
    );
  }
}