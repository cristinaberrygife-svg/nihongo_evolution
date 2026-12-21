import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'jlpt_import_sheet.dart';
import 'jlpt_quiz_page.dart';
import 'jlpt_repository.dart';

class JlptPage extends ConsumerStatefulWidget {
  const JlptPage({super.key});

  @override
  ConsumerState<JlptPage> createState() => _JlptPageState();
}

class _JlptPageState extends ConsumerState<JlptPage> {
  String _wrongLevel = 'N5';

  Future<void> _showSyncDialog(JlptBankState bank) async {
    final urlCtrl = TextEditingController(text: bank.remoteUrl);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('题库自动更新设置'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前版本：${bank.version}（共 ${bank.questions.length} 题）',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (bank.lastSyncedAt != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    '上次同步：${bank.lastSyncedAt!.toLocal().toString().substring(0, 16)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 14),
                TextField(
                  controller: urlCtrl,
                  decoration: const InputDecoration(
                    labelText: '远程题库 JSON 地址',
                    hintText: 'https://.../jlpt_bank.json',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '配置后每次启动 App 会每 24 小时自动检查更新，也可随时点击保存并同步。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final url = urlCtrl.text.trim();
                Navigator.of(dialogContext).pop();
                await ref.read(jlptBankProvider.notifier).setRemoteUrl(url);
                if (url.isNotEmpty) {
                  await ref
                      .read(jlptBankProvider.notifier)
                      .syncFromRemote(overrideUrl: url);
                }
              },
              child: const Text('保存并同步'),
            ),
          ],
        );
      },
    );
    urlCtrl.dispose();
  }

  void _openLevelWorkspace(String level) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => JlptLevelPage(level: level),
      ),
    );
  }

  void _openWrongBookQuiz(String level, List<JlptQuestion> questions) {
    final locked = questions.where((q) => q.level == level).toList();
    if (locked.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$level 暂无错题')),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => JlptQuizPage(
          title: '$level · 错题重刷',
          questions: locked,
          lockedLevel: level,
          mode: JlptQuizMode.wrongBook,
          isExamMode: false,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bank = ref.watch(jlptBankProvider);
    final progress = ref.watch(jlptProgressProvider);
    final wrongTotal = progress.wrongCounts.length;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            '日语备考模考',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          actions: [
            IconButton(
              tooltip: '手机导入试卷（Gemini）',
              onPressed: () => showJlptImportSheet(context),
              icon: const Icon(Icons.note_add_rounded),
            ),
            IconButton(
              tooltip: '题库自动更新设置',
              onPressed: bank.isSyncing ? null : () => _showSyncDialog(bank),
              icon: bank.isSyncing
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_sync_rounded),
            ),
          ],
          bottom: TabBar(
            tabs: [
              const Tab(text: '级别考场'),
              Tab(text: wrongTotal > 0 ? '错题本 ($wrongTotal)' : '错题本'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildLevelEntryTab(context, bank, progress),
            _buildWrongBookTab(context, bank, progress),
          ],
        ),
      ),
    );
  }

  Widget _buildLevelEntryTab(
    BuildContext context,
    JlptBankState bank,
    JlptProgressState progress,
  ) {
    final colorScheme = Theme.of(context).colorScheme;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (bank.syncMessage != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: colorScheme.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    bank.syncMessage!,
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        Container(
          padding: const EdgeInsets.all(14),
          margin: const EdgeInsets.only(bottom: 16),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Row(
            children: [
              Icon(Icons.lock_rounded, size: 20, color: colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '请先选定一个考试级别进入独立专区。进入后仅显示该级别的模拟整卷与专项板块，避免题目与听力串台。',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        ...JlptBankNotifier.levels.map((level) {
          final papers = bank.papersForLevel(level);
          final levelQuestions = bank.questions
              .where((q) => q.level == level)
              .toList();
          final total = levelQuestions.length;
          final mastered = levelQuestions
              .where((q) => progress.masteredIds.contains(q.id))
              .length;
          final wrong = levelQuestions
              .where((q) => progress.wrongCounts.containsKey(q.id))
              .length;
          final ratio = total == 0 ? 0.0 : (mastered / total).clamp(0.0, 1.0);

          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Card(
              elevation: 0,
              color: colorScheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => _openLevelWorkspace(level),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              level,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                                color: colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$level 备考专区',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  total == 0
                                      ? '题库加载中或暂无题目'
                                      : '${papers.length} 套模拟卷 · 共 $total 题',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (wrong > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                color: Colors.red.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '错 $wrong',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.red.shade700,
                                ),
                              ),
                            ),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: ratio,
                                minHeight: 6,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '已掌握 $mastered/$total',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildWrongBookTab(
    BuildContext context,
    JlptBankState bank,
    JlptProgressState progress,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final wrongMap = progress.wrongCounts;

    final wrongCountByLevel = <String, int>{
      for (final lv in JlptBankNotifier.levels) lv: 0,
    };
    for (final q in bank.questions) {
      if (wrongMap.containsKey(q.id)) {
        wrongCountByLevel[q.level] = (wrongCountByLevel[q.level] ?? 0) + 1;
      }
    }

    final wrongQuestions = bank.questions
        .where((q) => q.level == _wrongLevel && wrongMap.containsKey(q.id))
        .toList()
      ..sort(
        (a, b) => (wrongMap[b.id] ?? 0).compareTo(wrongMap[a.id] ?? 0),
      );

    if (wrongMap.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.verified_outlined,
                size: 64,
                color: colorScheme.primary,
              ),
              const SizedBox(height: 12),
              Text(
                '错题本空空如也',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '做题时答错的题目会自动按级别收录到这里，重刷时一次只刷一个级别。',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: JlptBankNotifier.levels.map((lv) {
                  final cnt = wrongCountByLevel[lv] ?? 0;
                  return ChoiceChip(
                    label: Text(cnt > 0 ? '$lv ($cnt)' : lv),
                    selected: lv == _wrongLevel,
                    onSelected: (_) => setState(() => _wrongLevel = lv),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  onPressed: wrongQuestions.isEmpty
                      ? null
                      : () => _openWrongBookQuiz(_wrongLevel, wrongQuestions),
                  icon: const Icon(Icons.replay_rounded, size: 18),
                  label: Text('重刷 $_wrongLevel 错题 (${wrongQuestions.length})'),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: wrongQuestions.isEmpty
              ? Center(
                  child: Text(
                    '$_wrongLevel 暂无错题，请点选其他级别查看。',
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  itemCount: wrongQuestions.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final q = wrongQuestions[index];
                    final wrongTimes = wrongMap[q.id] ?? 1;
                    return _WrongQuestionCard(
                      question: q,
                      wrongTimes: wrongTimes,
                      onRemove: () => ref
                          .read(jlptProgressProvider.notifier)
                          .removeWrong(q.id),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// 单个级别专属考场页：硬锁定到 widget.level，不允许直接切往其他级别
class JlptLevelPage extends ConsumerStatefulWidget {
  final String level;

  const JlptLevelPage({super.key, required this.level});

  @override
  ConsumerState<JlptLevelPage> createState() => _JlptLevelPageState();
}

class _JlptLevelPageState extends ConsumerState<JlptLevelPage> {
  int _modeIndex = 0; // 0 = 模拟整卷, 1 = 专项板块
  String? _selectedSectionPaperId; // null 表示当前级别全部套卷

  void _openPaper(JlptPaperInfo paper, {required bool isExamMode}) {
    final questions = ref
        .read(jlptBankProvider)
        .questionsForPaper(level: widget.level, paperId: paper.paperId);
    if (questions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('该套试卷暂无题目')),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => JlptQuizPage(
          title: '${widget.level} · ${paper.title}',
          questions: questions,
          lockedLevel: widget.level,
          lockedPaperId: paper.paperId,
          mode: JlptQuizMode.paper,
          isExamMode: isExamMode,
          examDurationMinutes: paper.recommendedMinutes,
        ),
      ),
    );
  }

  void _openSection(JlptCategory category, String scopeTitle) {
    final questions = ref
        .read(jlptBankProvider)
        .questionsForLevelSection(
          level: widget.level,
          category: category,
          paperId: _selectedSectionPaperId,
        );
    if (questions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${widget.level}「${category.label}」暂无题目')),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => JlptQuizPage(
          title: '${widget.level} · $scopeTitle · ${category.label}',
          questions: questions,
          lockedLevel: widget.level,
          lockedPaperId: _selectedSectionPaperId,
          lockedCategory: category,
          mode: JlptQuizMode.section,
          isExamMode: false,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bank = ref.watch(jlptBankProvider);
    final progress = ref.watch(jlptProgressProvider);
    final colorScheme = Theme.of(context).colorScheme;

    final papers = bank.papersForLevel(widget.level);
    final validPaperIds = papers.map((e) => e.paperId).toSet();
    if (_selectedSectionPaperId != null &&
        !validPaperIds.contains(_selectedSectionPaperId)) {
      _selectedSectionPaperId = null;
    }

    final levelQuestions = bank.questions
        .where((q) => q.level == widget.level)
        .toList();
    final masteredTotal = levelQuestions
        .where((q) => progress.masteredIds.contains(q.id))
        .length;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.level} 备考专区',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: '导入 ${widget.level} 新试卷',
            onPressed: () => showJlptImportSheet(context, initialLevel: widget.level),
            icon: const Icon(Icons.note_add_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 顶部锁定状态提示条
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(Icons.lock_rounded, size: 18, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '已锁定 ${widget.level} · ${papers.length} 套试卷 · ${levelQuestions.length} 题（已掌握 $masteredTotal）',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 二选一模式：模拟整卷 / 专项板块
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(
                value: 0,
                icon: Icon(Icons.assignment_outlined, size: 18),
                label: Text('模拟整卷'),
              ),
              ButtonSegment(
                value: 1,
                icon: Icon(Icons.dashboard_outlined, size: 18),
                label: Text('专项板块'),
              ),
            ],
            selected: {_modeIndex},
            onSelectionChanged: (sel) => setState(() => _modeIndex = sel.first),
          ),
          const SizedBox(height: 18),

          if (_modeIndex == 0)
            _buildPapersView(context, papers, progress)
          else
            _buildSectionsView(context, bank, papers, progress),
        ],
      ),
    );
  }

  Widget _buildPapersView(
    BuildContext context,
    List<JlptPaperInfo> papers,
    JlptProgressState progress,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    if (papers.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: Text(
            '${widget.level} 暂未录入模拟卷',
            style: TextStyle(color: colorScheme.onSurfaceVariant),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: papers.map((paper) {
        final result = progress.paperResults[paper.paperId];
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Card(
            elevation: 0,
            color: colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${widget.level} · ${paper.title}',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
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
                          '共 ${paper.totalCount} 题 · 约 ${paper.recommendedMinutes} 分钟',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSecondaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: JlptCategory.values.map((cat) {
                      final count = paper.countsByCategory[cat] ?? 0;
                      if (count == 0) return const SizedBox.shrink();
                      return Text(
                        '${cat.label} $count',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      );
                    }).toList(),
                  ),
                  if (result != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      '上次模考：答对 ${result.correctCount}/${result.totalCount}（${result.accuracyPercent}%）',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => _openPaper(paper, isExamMode: true),
                          icon: const Icon(Icons.timer_outlined, size: 18),
                          label: const Text('开始模考'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: () => _openPaper(paper, isExamMode: false),
                        icon: const Icon(Icons.edit_note_rounded, size: 18),
                        label: const Text('逐题精练'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildSectionsView(
    BuildContext context,
    JlptBankState bank,
    List<JlptPaperInfo> papers,
    JlptProgressState progress,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final scopeTitle = _selectedSectionPaperId == null
        ? '本级全部'
        : papers
              .firstWhere(
                (p) => p.paperId == _selectedSectionPaperId,
                orElse: () => papers.first,
              )
              .title;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (papers.length > 1) ...[
          Text(
            '限定题卷范围（仅 ${widget.level}）',
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('本级全部'),
                selected: _selectedSectionPaperId == null,
                onSelected: (_) =>
                    setState(() => _selectedSectionPaperId = null),
              ),
              ...papers.map((p) {
                return ChoiceChip(
                  label: Text(p.title),
                  selected: _selectedSectionPaperId == p.paperId,
                  onSelected: (_) =>
                      setState(() => _selectedSectionPaperId = p.paperId),
                );
              }),
            ],
          ),
          const SizedBox(height: 16),
        ],
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.45,
          children: JlptCategory.values.map((cat) {
            final catQuestions = bank.questionsForLevelSection(
              level: widget.level,
              category: cat,
              paperId: _selectedSectionPaperId,
            );
            final mastered = catQuestions
                .where((q) => progress.masteredIds.contains(q.id))
                .length;
            return _CategoryCard(
              category: cat,
              totalCount: catQuestions.length,
              masteredCount: mastered,
              onTap: () => _openSection(cat, scopeTitle),
            );
          }).toList(),
        ),
        const SizedBox(height: 14),
        Text(
          '点击任意板块后将仅加载 ${widget.level} 该板块题目；返回本页后才能进入其他板块。',
          style: TextStyle(
            fontSize: 12.5,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _CategoryCard extends StatelessWidget {
  final JlptCategory category;
  final int totalCount;
  final int masteredCount;
  final VoidCallback onTap;

  const _CategoryCard({
    required this.category,
    required this.totalCount,
    required this.masteredCount,
    required this.onTap,
  });

  IconData get _icon {
    switch (category) {
      case JlptCategory.vocab:
        return Icons.translate_rounded;
      case JlptCategory.grammar:
        return Icons.rule_rounded;
      case JlptCategory.reading:
        return Icons.menu_book_rounded;
      case JlptCategory.listening:
        return Icons.headphones_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasQuestions = totalCount > 0;
    final ratio = hasQuestions ? (masteredCount / totalCount).clamp(0.0, 1.0) : 0.0;

    return Card(
      elevation: 0,
      color: hasQuestions
          ? colorScheme.surfaceContainerLow
          : colorScheme.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(_icon, size: 20, color: colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      category.label,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hasQuestions
                        ? '已掌握 $masteredCount / $totalCount 题'
                        : '暂无题目',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: ratio, minHeight: 5),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WrongQuestionCard extends StatelessWidget {
  final JlptQuestion question;
  final int wrongTimes;
  final VoidCallback onRemove;

  const _WrongQuestionCard({
    required this.question,
    required this.wrongTimes,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final correctAnswer = question.options.isEmpty
        ? ''
        : question.options[question.correctIndex];

    return Card(
      elevation: 0,
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        title: Text(
          question.prompt,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              Text(
                '${question.level} · ${question.examSession} · ${question.category.label}',
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              Text(
                '错 $wrongTimes 次',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.red.shade700,
                ),
              ),
            ],
          ),
        ),
        children: [
          const Divider(height: 1),
          const SizedBox(height: 10),
          _WrongDetailItem(label: '正确答案', content: correctAnswer),
          _WrongDetailItem(label: '解析', content: question.explanation),
          if (question.grammarPoint != null &&
              question.grammarPoint!.isNotEmpty)
            _WrongDetailItem(label: '核心考点', content: question.grammarPoint!),
          if (question.connection != null && question.connection!.isNotEmpty)
            _WrongDetailItem(label: '接续方法', content: question.connection!),
          if (question.usage != null && question.usage!.isNotEmpty)
            _WrongDetailItem(label: '正确用途', content: question.usage!),
          if (question.similarComparison != null &&
              question.similarComparison!.isNotEmpty)
            _WrongDetailItem(
              label: '易混辨析',
              content: question.similarComparison!,
            ),
          if (question.exampleSentence != null &&
              question.exampleSentence!.isNotEmpty)
            _WrongDetailItem(
              label: '典型例句',
              content: question.exampleSentence!,
            ),
          if (question.audioScript != null && question.audioScript!.isNotEmpty)
            _WrongDetailItem(label: '听力原文', content: question.audioScript!),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onRemove,
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('已掌握，移出错题本'),
            ),
          ),
        ],
      ),
    );
  }
}

class _WrongDetailItem extends StatelessWidget {
  final String label;
  final String content;

  const _WrongDetailItem({required this.label, required this.content});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              content,
              style: const TextStyle(fontSize: 13.5, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}