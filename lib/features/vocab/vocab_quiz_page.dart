import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nihongo_evolution/core/services/tts_service.dart';
import 'package:nihongo_evolution/core/utils/kana_romaji.dart';
import 'package:nihongo_evolution/features/vocab/vocab_repository.dart';

enum VocabQuizMode {
  spelling('拼写练习'),
  dictation('听写练习');

  final String label;
  const VocabQuizMode(this.label);
}

class VocabQuizPage extends ConsumerStatefulWidget {
  final String levelLabel;
  final List<VocabStudyCard> cards;
  final VocabQuizMode initialMode;

  const VocabQuizPage({
    super.key,
    required this.levelLabel,
    required this.cards,
    this.initialMode = VocabQuizMode.spelling,
  });

  @override
  ConsumerState<VocabQuizPage> createState() => _VocabQuizPageState();
}

class _VocabQuizPageState extends ConsumerState<VocabQuizPage> {
  late VocabQuizMode _mode;
  late List<VocabStudyCard> _questions;
  final TextEditingController _answerCtrl = TextEditingController();

  int _index = 0;
  int _correctCount = 0;
  bool? _lastCorrect;
  bool _isFinished = false;
  final List<({VocabStudyCard card, String userAnswer, bool isCorrect})>
      _records = [];

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _resetQuiz();
  }

  @override
  void dispose() {
    _answerCtrl.dispose();
    ref.read(ttsServiceProvider).stop();
    super.dispose();
  }

  void _resetQuiz() {
    final list = List<VocabStudyCard>.from(widget.cards)..shuffle();
    setState(() {
      _questions = list;
      _index = 0;
      _correctCount = 0;
      _lastCorrect = null;
      _isFinished = list.isEmpty;
      _records.clear();
      _answerCtrl.clear();
    });

    if (_mode == VocabQuizMode.dictation && list.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _speakCurrent(slow: false);
      });
    }
  }

  VocabStudyCard get _current => _questions[_index];

  Future<void> _speakCurrent({bool slow = false}) async {
    if (_isFinished || _questions.isEmpty) return;
    await ref.read(ttsServiceProvider).speak(_current.item.word, slow: slow);
  }

  String _normalize(String input) {
    return input
        .trim()
        .replaceAll(' ', '')
        .replaceAll(' ', '')
        .toLowerCase();
  }

  void _submitAnswer() {
    if (_isFinished || _questions.isEmpty || _lastCorrect != null) return;

    final item = _current.item;
    final raw = _answerCtrl.text.trim();
    final norm = _normalize(raw);
    final wordNorm = _normalize(item.word);
    final readingNorm = _normalize(item.reading);
    final romajiNorm = _normalize(KanaRomaji.toRomaji(item.reading));

    final isCorrect = norm.isNotEmpty &&
        (norm == wordNorm ||
            norm == readingNorm ||
            (romajiNorm.isNotEmpty && norm == romajiNorm));

    setState(() {
      _lastCorrect = isCorrect;
      if (isCorrect) _correctCount++;
      _records.add((card: _current, userAnswer: raw, isCorrect: isCorrect));
    });
  }

  void _nextQuestion() {
    if (_index + 1 >= _questions.length) {
      setState(() => _isFinished = true);
      return;
    }

    setState(() {
      _index++;
      _lastCorrect = null;
      _answerCtrl.clear();
    });

    if (_mode == VocabQuizMode.dictation) {
      _speakCurrent(slow: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.levelLabel} · ${_mode.label}'),
        actions: [
          SegmentedButton<VocabQuizMode>(
            segments: const [
              ButtonSegment(
                value: VocabQuizMode.spelling,
                label: Text('拼写'),
              ),
              ButtonSegment(
                value: VocabQuizMode.dictation,
                label: Text('听写'),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: (next) {
              setState(() => _mode = next.first);
              _resetQuiz();
            },
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: _isFinished
              ? _buildSummary(colorScheme)
              : _buildQuestionCard(colorScheme),
        ),
      ),
    );
  }

  Widget _buildQuestionCard(ColorScheme colorScheme) {
    final item = _current.item;
    final romaji = KanaRomaji.toRomaji(item.reading);
    final progress = (_index + 1) / _questions.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
              '${_index + 1}/${_questions.length}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
        const SizedBox(height: 18),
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
                  if (_mode == VocabQuizMode.spelling) ...[
                    Text(
                      item.partOfSpeech?.isNotEmpty == true
                          ? item.partOfSpeech!
                          : '看释义写日语',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      item.meaning,
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ] else ...[
                    Text(
                      '听发音写日语',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 10,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: () => _speakCurrent(slow: false),
                          icon: const Icon(Icons.volume_up_rounded),
                          label: const Text('播放发音'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _speakCurrent(slow: true),
                          icon: const Icon(Icons.slow_motion_video_rounded),
                          label: const Text('慢速重听'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 24),
                  TextField(
                    controller: _answerCtrl,
                    enabled: _lastCorrect == null,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submitAnswer(),
                    decoration: InputDecoration(
                      labelText: '输入汉字、假名或罗马音',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  if (_lastCorrect != null) ...[
                    const SizedBox(height: 18),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _lastCorrect!
                            ? Colors.green.withValues(alpha: 0.12)
                            : Colors.red.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _lastCorrect! ? '回答正确！' : '还差一点，标准答案：',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: _lastCorrect!
                                  ? Colors.green.shade700
                                  : Colors.red.shade700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            romaji.isEmpty
                                ? '${item.word}（${item.reading}）'
                                : '${item.word}（${item.reading} · $romaji）',
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 4),
                          Text(item.meaning),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 52,
          child: FilledButton(
            onPressed: _lastCorrect == null ? _submitAnswer : _nextQuestion,
            child: Text(
              _lastCorrect == null
                  ? '提交答案'
                  : (_index + 1 >= _questions.length ? '查看成绩' : '下一题'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSummary(ColorScheme colorScheme) {
    final total = _questions.length;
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
                  '准确率 $accuracy%',
                  style: Theme.of(context)
                      .textTheme
                      .headlineMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text('答对 $_correctCount / $total 词'),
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
              final item = r.card.item;
              return ListTile(
                leading: Icon(
                  r.isCorrect ? Icons.check_circle : Icons.cancel,
                  color: r.isCorrect ? Colors.green : Colors.red,
                ),
                title: Text('${item.word}（${item.reading}）'),
                subtitle: Text(
                  r.isCorrect
                      ? item.meaning
                      : '你的作答：${r.userAnswer.isEmpty ? "未填写" : r.userAnswer} · ${item.meaning}',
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
                child: const Text('返回词单'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: _resetQuiz,
                child: const Text('再来一轮'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}