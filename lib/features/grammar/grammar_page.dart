import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nihongo_evolution/core/services/tts_service.dart';
import 'package:nihongo_evolution/features/vocab/vocab_repository.dart';
import 'package:nihongo_evolution/widgets/interactive_example_text.dart';

import 'grammar_cheatsheet_page.dart';
import 'grammar_model.dart';
import 'grammar_repository.dart';

class GrammarPage extends ConsumerStatefulWidget {
  const GrammarPage({super.key});

  @override
  ConsumerState<GrammarPage> createState() => _GrammarPageState();
}

class _GrammarPageState extends ConsumerState<GrammarPage> {
  List<GrammarItem> _allItems = [];
  List<GrammarItem> _queue = [];
  Set<int> _masteredIds = {};
  bool _isLoading = true;
  bool _isRevealed = false;
  bool _isListView = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final level = ref.read(targetLevelProvider);
    final repo = ref.read(grammarRepositoryProvider);

    final items = await repo.loadByLevel(level);
    final mastered = await repo.getMasteredIds(level);
    final pending = items.where((e) => !mastered.contains(e.id)).toList();

    if (!mounted) return;
    setState(() {
      _allItems = items;
      _masteredIds = mastered;
      _queue = pending;
      _isRevealed = false;
      _isLoading = false;
    });
  }

  Future<void> _speak(String text) async {
    await ref.read(ttsServiceProvider).speak(text);
  }

  Future<void> _markCurrent({required bool mastered}) async {
    if (_queue.isEmpty) return;
    final level = ref.read(targetLevelProvider);
    final repo = ref.read(grammarRepositoryProvider);
    final current = _queue.first;

    await ref.read(ttsServiceProvider).stop();

    if (mastered) {
      await repo.setMastered(level, current.id, true);
      if (!mounted) return;
      setState(() {
        _masteredIds.add(current.id);
        _queue.removeAt(0);
        _isRevealed = false;
      });
    } else {
      setState(() {
        _queue.removeAt(0);
        _queue.add(current);
        _isRevealed = false;
      });
    }
  }

  Future<void> _toggleMasteredInList(GrammarItem item) async {
    final level = ref.read(targetLevelProvider);
    final repo = ref.read(grammarRepositoryProvider);
    final next = !_masteredIds.contains(item.id);
    await repo.setMastered(level, item.id, next);
    if (!mounted) return;
    setState(() {
      if (next) {
        _masteredIds.add(item.id);
        _queue.removeWhere((e) => e.id == item.id);
      } else {
        _masteredIds.remove(item.id);
        if (!_queue.any((e) => e.id == item.id)) {
          _queue.add(item);
        }
      }
    });
  }

  Future<void> _resetProgress() async {
    final level = ref.read(targetLevelProvider);
    await ref.read(grammarRepositoryProvider).resetLevelProgress(level);
    await _loadData();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final level = ref.watch(targetLevelProvider);

    ref.listen<String>(targetLevelProvider, (previous, next) {
      if (previous != next) {
        ref.read(ttsServiceProvider).stop();
        _loadData();
      }
    });

    final total = _allItems.length;
    final done = _masteredIds.length.clamp(0, total);
    final progress = total == 0 ? 0.0 : (done / total).clamp(0.0, 1.0);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Text(
              '$level 语法',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: progress, minHeight: 8),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '$done/$total',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '语法速查专题（特殊一类动词 / 呼应副词 / 易混辨析）',
            onPressed: () {
              ref.read(ttsServiceProvider).stop();
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const GrammarCheatsheetPage(),
                ),
              );
            },
            icon: const Icon(Icons.menu_book_rounded),
          ),
          IconButton(
            tooltip: _isListView ? '切换到卡片模式' : '切换到列表速查',
            onPressed: () => setState(() => _isListView = !_isListView),
            icon: Icon(
              _isListView ? Icons.style_outlined : Icons.format_list_bulleted,
            ),
          ),
          IconButton(
            tooltip: '刷新',
            onPressed: _loadData,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _allItems.isEmpty
            ? Center(
                child: Text(
                  '未找到 $level 语法数据文件\n（请确认 grammar_${level.toLowerCase()}.json 已生成）',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                ),
              )
            : _isListView
            ? _buildListView(colorScheme)
            : _buildCardStudyView(colorScheme, level),
      ),
    );
  }

  Widget _buildCardStudyView(ColorScheme colorScheme, String level) {
    if (_queue.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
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
                '$level 语法已全部掌握！',
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              FilledButton.tonalIcon(
                onPressed: () => setState(() => _isListView = true),
                icon: const Icon(Icons.format_list_bulleted),
                label: const Text('列表复习'),
              ),
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: _resetProgress,
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('重置本级进度重背'),
              ),
            ],
          ),
        ),
      );
    }

    final item = _queue.first;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        children: [
          Expanded(
            child: Card(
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
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            item.pattern,
                            style: Theme.of(context).textTheme.headlineMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: colorScheme.primary,
                                ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            item.level,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (!_isRevealed) ...[
                      const SizedBox(height: 36),
                      InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => setState(() => _isRevealed = true),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            vertical: 40,
                            horizontal: 16,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: colorScheme.outlineVariant,
                            ),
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
                                '先回忆接续方式与意思，再点击查看解析',
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ] else ...[
                      _GrammarInfoBlock(
                        label: '意思',
                        content: item.meaning,
                        highlight: true,
                      ),
                      if (item.connection.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        _GrammarInfoBlock(
                          label: '接续',
                          content: item.connection,
                        ),
                      ],
                      if (item.nuance.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        _GrammarInfoBlock(label: '辨析', content: item.nuance),
                      ],
                      if (item.exampleJp.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        const Divider(height: 1),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Text(
                              '例句',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            const Spacer(),
                            IconButton(
                              tooltip: '朗读例句',
                              onPressed: () => _speak(item.exampleJp),
                              icon: Icon(
                                Icons.volume_up_rounded,
                                color: colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                        InteractiveExampleText(
                          fallbackText: item.exampleJp,
                          tokens: item.exampleTokens,
                          fontSize: 16,
                          onSpeak: _speak,
                        ),
                        if (item.exampleCn.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            item.exampleCn,
                            style: TextStyle(
                              fontSize: 14,
                              color: colorScheme.onSurfaceVariant,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ],
                      if (item.memoryTip.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerHighest
                                .withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '记忆技巧：${item.memoryTip}',
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.onSurfaceVariant,
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (!_isRevealed)
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                onPressed: () => setState(() => _isRevealed = true),
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text(
                  '显示解析',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.orange.shade700,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => _markCurrent(mastered: false),
                    child: const Text(
                      '再看一遍',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.green.shade600,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => _markCurrent(mastered: true),
                    child: const Text(
                      '已掌握',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildListView(ColorScheme colorScheme) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      itemCount: _allItems.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final item = _allItems[index];
        final isMastered = _masteredIds.contains(item.id);

        return Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            title: Text(
              item.pattern,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: colorScheme.primary,
              ),
            ),
            subtitle: Text(
              item.meaning,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              tooltip: isMastered ? '取消已掌握' : '标记已掌握',
              icon: Icon(
                isMastered
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: isMastered ? Colors.green.shade600 : null,
              ),
              onPressed: () => _toggleMasteredInList(item),
            ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (item.connection.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('接续：${item.connection}'),
                ),
              if (item.nuance.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '辨析：${item.nuance}',
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  ),
                ),
              if (item.exampleJp.isNotEmpty) ...[
                const SizedBox(height: 4),
                InteractiveExampleText(
                  fallbackText: item.exampleJp,
                  tokens: item.exampleTokens,
                  fontSize: 15,
                  onSpeak: _speak,
                ),
                if (item.exampleCn.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      item.exampleCn,
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _GrammarInfoBlock extends StatelessWidget {
  const _GrammarInfoBlock({
    required this.label,
    required this.content,
    this.highlight = false,
  });

  final String label;
  final String content;
  final bool highlight;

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
            label,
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
            style: highlight
                ? Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600, height: 1.4)
                : Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.5),
          ),
        ),
      ],
    );
  }
}
