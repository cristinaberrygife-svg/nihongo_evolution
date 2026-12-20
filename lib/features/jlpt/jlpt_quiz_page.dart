import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nihongo_evolution/core/services/tts_service.dart';
import 'package:nihongo_evolution/features/vocab/ai_config_service.dart';

import 'jlpt_ai_service.dart';
import 'jlpt_repository.dart';

class JlptQuizPage extends ConsumerStatefulWidget {
  final String title;
  final List<JlptQuestion> questions;

  const JlptQuizPage({super.key, required this.title, required this.questions});

  @override
  ConsumerState<JlptQuizPage> createState() => _JlptQuizPageState();
}

class _JlptQuizPageState extends ConsumerState<JlptQuizPage> {
  int _index = 0;
  int? _selectedOption;
  int _correctCount = 0;
  bool _isFinished = false;
  bool _showAudioScript = false;

  JlptAiExplanation? _aiExplanation;
  bool _isAiLoading = false;
  String? _aiError;

  final List<({JlptQuestion question, int selected, bool isCorrect})> _records =
      [];

  @override
  void initState() {
    super.initState();
    _isFinished = widget.questions.isEmpty;
    if (!_isFinished && _current.category == JlptCategory.listening) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _playListening(slow: false);
      });
    }
  }

  @override
  void dispose() {
    ref.read(ttsServiceProvider).stop();
    super.dispose();
  }

  JlptQuestion get _current => widget.questions[_index];

  Future<void> _playListening({bool slow = false}) async {
    final script = _current.audioScript;
    if (script == null || script.isEmpty) return;
    await ref.read(ttsServiceProvider).speak(script, slow: slow);
  }

  Future<void> _selectOption(int optionIndex) async {
    if (_selectedOption != null) return;
    final q = _current;
    final isCorrect = optionIndex == q.correctIndex;

    await ref
        .read(jlptProgressProvider.notifier)
        .recordAnswer(questionId: q.id, isCorrect: isCorrect);

    if (!mounted) return;
    setState(() {
      _selectedOption = optionIndex;
      _aiExplanation = null;
      _aiError = null;
      if (isCorrect) _correctCount++;
      _records.add((question: q, selected: optionIndex, isCorrect: isCorrect));
    });
  }

  Future<void> _requestAiExplanation() async {
    final selected = _selectedOption;
    if (selected == null || _isAiLoading) return;

    final config = ref.read(aiConfigProvider);
    if (!config.isConfigured) {
      setState(() {
        _aiError = '尚未配置 AI 接口，请先到底部「AI」页右上角填入 API Key';
      });
      return;
    }

    final targetQuestion = _current;
    setState(() {
      _isAiLoading = true;
      _aiError = null;
    });

    try {
      final result = await ref
          .read(jlptAiServiceProvider)
          .explainQuestion(
            config: config,
            question: targetQuestion,
            selectedIndex: selected,
          );
      if (!mounted || _current.id != targetQuestion.id) return;
      setState(() {
        _aiExplanation = result;
        _isAiLoading = false;
      });
    } catch (e) {
      if (!mounted || _current.id != targetQuestion.id) return;
      setState(() {
        _aiError = e.toString();
        _isAiLoading = false;
      });
    }
  }

  void _nextQuestion() {
    ref.read(ttsServiceProvider).stop();
    if (_index + 1 >= widget.questions.length) {
      setState(() => _isFinished = true);
      return;
    }

    setState(() {
      _index++;
      _selectedOption = null;
      _showAudioScript = false;
      _aiExplanation = null;
      _isAiLoading = false;
      _aiError = null;
    });

    if (_current.category == JlptCategory.listening) {
      _playListening(slow: false);
    }
  }

  void _restart() {
    ref.read(ttsServiceProvider).stop();
    setState(() {
      _index = 0;
      _selectedOption = null;
      _correctCount = 0;
      _isFinished = widget.questions.isEmpty;
      _showAudioScript = false;
      _aiExplanation = null;
      _isAiLoading = false;
      _aiError = null;
      _records.clear();
    });

    if (!_isFinished && _current.category == JlptCategory.listening) {
      _playListening(slow: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: _isFinished
              ? _buildSummary(colorScheme)
              : _buildQuestionView(colorScheme),
        ),
      ),
    );
  }

  Widget _buildQuestionView(ColorScheme colorScheme) {
    final q = _current;
    final total = widget.questions.length;
    final progress = (_index + 1) / total;
    final hasAnswered = _selectedOption != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 顶部进度条 + 真题时间/题型标签
        Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: progress, minHeight: 8),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              '${_index + 1}/$total',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 级别 / 真题时间 / 板块标签
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _TagChip(
                      label: q.level,
                      bg: colorScheme.primaryContainer,
                      fg: colorScheme.onPrimaryContainer,
                    ),
                    _TagChip(
                      label: q.examSession,
                      bg: colorScheme.secondaryContainer,
                      fg: colorScheme.onSecondaryContainer,
                    ),
                    _TagChip(
                      label: q.category.label,
                      bg: colorScheme.surfaceContainerHighest,
                      fg: colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // 阅读短文区
                if (q.passage != null && q.passage!.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: colorScheme.outlineVariant),
                    ),
                    child: Text(
                      q.passage!,
                      style: const TextStyle(fontSize: 15, height: 1.65),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // 听力播音区
                if (q.category == JlptCategory.listening &&
                    q.audioScript != null &&
                    q.audioScript!.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: colorScheme.outlineVariant),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: () => _playListening(slow: false),
                              icon: const Icon(Icons.volume_up_rounded),
                              label: const Text('播放听力'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _playListening(slow: true),
                              icon: const Icon(Icons.slow_motion_video_rounded),
                              label: const Text('慢速播放'),
                            ),
                            if (hasAnswered)
                              TextButton(
                                onPressed: () => setState(
                                  () => _showAudioScript = !_showAudioScript,
                                ),
                                child: Text(_showAudioScript ? '隐藏原文' : '查看原文'),
                              ),
                          ],
                        ),
                        if (_showAudioScript) ...[
                          const SizedBox(height: 10),
                          const Divider(height: 1),
                          const SizedBox(height: 10),
                          Text(
                            q.audioScript!,
                            style: const TextStyle(fontSize: 14, height: 1.6),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // 题干
                Text(
                  q.prompt,
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.bold, height: 1.45),
                ),
                const SizedBox(height: 16),

                // 选项列表
                ...List.generate(q.options.length, (i) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _buildOptionTile(q, i, colorScheme),
                  );
                }),

                // 作答后的深度解析卡片
                if (hasAnswered) ...[
                  const SizedBox(height: 8),
                  _buildExplanationCard(q, colorScheme),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ),
        if (hasAnswered) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: _nextQuestion,
              child: Text(_index + 1 >= total ? '查看本轮成绩' : '下一题'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildOptionTile(
    JlptQuestion q,
    int optionIndex,
    ColorScheme colorScheme,
  ) {
    final hasAnswered = _selectedOption != null;
    final isSelected = _selectedOption == optionIndex;
    final isCorrectOption = optionIndex == q.correctIndex;

    Color borderColor = colorScheme.outlineVariant;
    Color bgColor = colorScheme.surface;
    IconData? trailingIcon;
    Color? trailingColor;

    if (hasAnswered) {
      if (isCorrectOption) {
        borderColor = Colors.green.shade600;
        bgColor = Colors.green.withValues(alpha: 0.10);
        trailingIcon = Icons.check_circle_rounded;
        trailingColor = Colors.green.shade700;
      } else if (isSelected) {
        borderColor = Colors.red.shade600;
        bgColor = Colors.red.withValues(alpha: 0.10);
        trailingIcon = Icons.cancel_rounded;
        trailingColor = Colors.red.shade700;
      }
    }

    final letter = String.fromCharCode(65 + optionIndex); // A, B, C, D

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: hasAnswered ? null : () => _selectOption(optionIndex),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor, width: 1.2),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: colorScheme.surfaceContainerHighest,
              child: Text(
                letter,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                q.options[optionIndex],
                style: const TextStyle(fontSize: 15, height: 1.35),
              ),
            ),
            if (trailingIcon != null)
              Icon(trailingIcon, color: trailingColor, size: 22),
          ],
        ),
      ),
    );
  }

  Widget _buildExplanationCard(JlptQuestion q, ColorScheme colorScheme) {
    final isCorrect = _selectedOption == q.correctIndex;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isCorrect ? Colors.green.shade400 : Colors.red.shade300,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isCorrect ? Icons.check_circle_rounded : Icons.error_rounded,
                color: isCorrect ? Colors.green.shade700 : Colors.red.shade700,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                isCorrect ? '回答正确！' : '回答错误（已自动收入错题本）',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: isCorrect
                      ? Colors.green.shade700
                      : Colors.red.shade700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            q.explanation,
            style: const TextStyle(fontSize: 14, height: 1.55),
          ),
          if (q.grammarPoint != null && q.grammarPoint!.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            _DetailRow(label: '核心考点', content: q.grammarPoint!),
          ],
          if (q.connection != null && q.connection!.isNotEmpty)
            _DetailRow(label: '接续方法', content: q.connection!),
          if (q.usage != null && q.usage!.isNotEmpty)
            _DetailRow(label: '正确用途', content: q.usage!),
          if (q.similarComparison != null && q.similarComparison!.isNotEmpty)
            _DetailRow(label: '易混辨析', content: q.similarComparison!),
          if (q.exampleSentence != null && q.exampleSentence!.isNotEmpty)
            _DetailRow(label: '典型例句', content: q.exampleSentence!),
          const SizedBox(height: 10),
          const Divider(height: 1),
          const SizedBox(height: 12),
          _buildAiExplanationSection(isCorrect, colorScheme),
        ],
      ),
    );
  }

  Widget _buildAiExplanationSection(bool isCorrect, ColorScheme colorScheme) {
    if (_aiExplanation == null && !_isAiLoading) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_aiError != null) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _aiError!,
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
          FilledButton.tonalIcon(
            onPressed: _requestAiExplanation,
            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
            label: Text(isCorrect ? 'AI 深度拓展与逐项排错' : 'AI 错题精讲（逐项排错）'),
          ),
        ],
      );
    }

    if (_isAiLoading) {
      return Row(
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Text(
            'AI 正在拆解考点与干扰项…',
            style: TextStyle(
              fontSize: 13.5,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    }

    final ai = _aiExplanation!;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.auto_awesome_rounded,
                size: 18,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                'AI 深度精讲',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (!isCorrect && ai.mistakeReason.isNotEmpty)
            _DetailRow(label: '错因诊断', content: ai.mistakeReason),
          if (ai.summary.isNotEmpty)
            _DetailRow(label: '解题思路', content: ai.summary),
          if (ai.optionNotes.isNotEmpty) ...[
            Text(
              '逐项排错',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: 4),
            ...ai.optionNotes.map(
              (n) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  '• ${n.option}：${n.analysis}',
                  style: const TextStyle(fontSize: 13.5, height: 1.45),
                ),
              ),
            ),
            const SizedBox(height: 4),
          ],
          if (ai.memoryTip.isNotEmpty)
            _DetailRow(label: '速记避坑', content: ai.memoryTip),
          if (ai.exampleJp.isNotEmpty) ...[
            Text(
              '举一反三',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ai.exampleJp,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          height: 1.45,
                        ),
                      ),
                      if (ai.exampleCn.isNotEmpty)
                        Text(
                          ai.exampleCn,
                          style: TextStyle(
                            fontSize: 13,
                            color: colorScheme.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '朗读例句',
                  onPressed: () =>
                      ref.read(ttsServiceProvider).speak(ai.exampleJp),
                  icon: Icon(
                    Icons.volume_up_rounded,
                    size: 20,
                    color: colorScheme.primary,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSummary(ColorScheme colorScheme) {
    final total = widget.questions.length;
    final accuracy = total == 0 ? 0 : ((_correctCount / total) * 100).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          elevation: 0,
          color: colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Text(
                  '正确率 $accuracy%',
                  style: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text('答对 $_correctCount / $total 题'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.separated(
            itemCount: _records.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final r = _records[i];
              return ListTile(
                leading: Icon(
                  r.isCorrect ? Icons.check_circle : Icons.cancel,
                  color: r.isCorrect ? Colors.green : Colors.red,
                ),
                title: Text(
                  r.question.prompt,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${r.question.examSession} · ${r.question.category.label} · 正确答案：${r.question.options[r.question.correctIndex]}',
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('返回题库'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: _restart,
                child: const Text('再刷一遍'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _TagChip extends StatelessWidget {
  final String label;
  final Color bg;
  final Color fg;

  const _TagChip({required this.label, required this.bg, required this.fg});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String content;

  const _DetailRow({required this.label, required this.content});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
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
          Text(content, style: const TextStyle(fontSize: 13.5, height: 1.5)),
        ],
      ),
    );
  }
}
