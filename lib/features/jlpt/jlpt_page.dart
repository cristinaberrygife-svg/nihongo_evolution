import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'jlpt_quiz_page.dart';
import 'jlpt_repository.dart';

class JlptPage extends ConsumerStatefulWidget {
  const JlptPage({super.key});

  @override
  ConsumerState<JlptPage> createState() => _JlptPageState();
}

class _JlptPageState extends ConsumerState<JlptPage> {
  String _selectedLevel = 'N5';
  String _selectedSession = '全部真题';
  bool _wrongOnlyCurrentLevel = false;

  void _openQuiz({
    required String title,
    required List<JlptQuestion> questions,
  }) {
    if (questions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前筛选条件下暂无题目')),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => JlptQuizPage(title: title, questions: questions),
      ),
    );
  }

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
                  '配置后每次启动 App 会每 24 小时自动检查更新，也可随时点击下方立即同步。',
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
            'JLPT 真题库',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          actions: [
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
              const Tab(text: '真题刷题'),
              Tab(text: wrongTotal > 0 ? '错题本 ($wrongTotal)' : '错题本'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildPracticeTab(context, bank, progress),
            _buildWrongBookTab(context, bank, progress),
          ],
        ),
      ),
    );
  }

  Widget _buildPracticeTab(
    BuildContext context,
    JlptBankState bank,
    JlptProgressState progress,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final sessions = ['全部真题', ...bank.sessionsForLevel(_selectedLevel)];
    final activeSession =
        sessions.contains(_selectedSession) ? _selectedSession : '全部真题';

    final allFiltered = bank.filter(
      level: _selectedLevel,
      examSession: activeSession,
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // 同步提示条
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

        // 1. 选择级别
        Text(
          '1. 选择考试级别',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: JlptBankNotifier.levels.map((level) {
            final selected = level == _selectedLevel;
            return ChoiceChip(
              label: Text(level),
              selected: selected,
              onSelected: (_) {
                setState(() {
                  _selectedLevel = level;
                  _selectedSession = '全部真题';
                });
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 18),

        // 2. 选择真题时间
        Text(
          '2. 选择真题时间',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: sessions.map((session) {
            final selected = session == activeSession;
            return ChoiceChip(
              label: Text(session),
              selected: selected,
              onSelected: (_) {
                setState(() => _selectedSession = session);
              },
            );
          }).toList(),
        ),
        const SizedBox(height: 20),

        // 3. 分板块刷题
        Text(
          '3. 按板块专项训练',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.65,
          children: JlptCategory.values.map((cat) {
            final catQuestions = bank.filter(
              level: _selectedLevel,
              examSession: activeSession,
              category: cat,
            );
            final mastered = catQuestions
                .where((q) => progress.masteredIds.contains(q.id))
                .length;

            return _CategoryCard(
              category: cat,
              totalCount: catQuestions.length,
              masteredCount: mastered,
              onTap: () => _openQuiz(
                title: '$_selectedLevel · $activeSession · ${cat.label}',
                questions: catQuestions,
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 20),

        // 整套综合刷题按钮
        SizedBox(
          height: 52,
          child: FilledButton.icon(
            onPressed: allFiltered.isEmpty
                ? null
                : () => _openQuiz(
                      title: '$_selectedLevel · $activeSession 综合训练',
                      questions: allFiltered,
                    ),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(
              allFiltered.isEmpty
                  ? '该条件下暂无题目'
                  : '开始综合刷题（共 ${allFiltered.length} 题）',
            ),
          ),
        ),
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

    final wrongQuestions = bank.questions.where((q) {
      if (!wrongMap.containsKey(q.id)) return false;
      if (_wrongOnlyCurrentLevel && q.level != _selectedLevel) return false;
      return true;
    }).toList()
      ..sort((a, b) {
        final countA = wrongMap[a.id] ?? 0;
        final countB = wrongMap[b.id] ?? 0;
        return countB.compareTo(countA);
      });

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
                '刷题时做错的语法、词汇、阅读和听力会自动收录到这里，方便反复拆解。',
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
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              FilterChip(
                label: Text('仅看 $_selectedLevel'),
                selected: _wrongOnlyCurrentLevel,
                onSelected: (v) => setState(() => _wrongOnlyCurrentLevel = v),
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: wrongQuestions.isEmpty
                    ? null
                    : () => _openQuiz(
                          title: '错题本重刷（${wrongQuestions.length}题）',
                          questions: wrongQuestions,
                        ),
                icon: const Icon(Icons.replay_rounded, size: 18),
                label: Text('重刷 (${wrongQuestions.length})'),
              ),
            ],
          ),
        ),
        Expanded(
          child: wrongQuestions.isEmpty
              ? Center(
                  child: Text(
                    '$_selectedLevel 暂无错题，试试关闭上方筛选查看其他级别。',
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
                  Text(
                    category.label,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              Text(
                hasQuestions ? '已掌握 $masteredCount / $totalCount 题' : '暂无题目',
                style: TextStyle(
                  fontSize: 12.5,
                  color: colorScheme.onSurfaceVariant,
                ),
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
    final correctAnswer = question.options[question.correctIndex];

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