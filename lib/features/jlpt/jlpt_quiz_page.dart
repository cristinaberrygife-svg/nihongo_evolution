import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nihongo_evolution/core/services/tts_service.dart';
import 'package:nihongo_evolution/features/vocab/ai_config_service.dart';

import 'jlpt_ai_service.dart';
import 'jlpt_audio_player.dart';
import 'jlpt_repository.dart';

enum JlptQuizMode { paper, section, wrongBook }

class JlptQuizPage extends ConsumerStatefulWidget {
  final String title;
  final List<JlptQuestion> questions;
  final String? lockedLevel;
  final String? lockedPaperId;
  final JlptCategory? lockedCategory;
  final JlptQuizMode mode;
  final bool isExamMode;
  final int? examDurationMinutes;

  const JlptQuizPage({
    super.key,
    required this.title,
    required this.questions,
    this.lockedLevel,
    this.lockedPaperId,
    this.lockedCategory,
    this.mode = JlptQuizMode.section,
    this.isExamMode = false,
    this.examDurationMinutes,
  });

  @override
  ConsumerState<JlptQuizPage> createState() => _JlptQuizPageState();
}

class _JlptQuizPageState extends ConsumerState<JlptQuizPage>
    with WidgetsBindingObserver {
  late final List<JlptQuestion> _questions;
  late final List<JlptCategory> _paperSections;
  late final Future<void> Function() _stopTts;

  final Map<String, int> _draftAnswers = {};
  final Set<String> _revealedIds = {};

  int _index = 0;
  bool _isFinished = false;
  bool _isReviewing = false;
  bool _showAudioScript = false;

  int _correctCount = 0;
  int _answeredCount = 0;

  // 音频会话令牌：每次切题、停播、退出、切后台都会递增，防止迟到的音频串台
  int _audioSessionToken = 0;
  bool _isPlayingAudio = false;
  bool _playingSlow = false;

  Timer? _examTimer;
  int _remainingSeconds = 0;

  JlptAiExplanation? _aiExplanation;
  bool _isAiLoading = false;
  String? _aiError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    final tts = ref.read(ttsServiceProvider);
    _stopTts = tts.stop;

    _questions = _filterLockedQuestions();
    final secSet = <JlptCategory>{};
    for (final q in _questions) {
      secSet.add(q.category);
    }
    _paperSections = secSet.toList()
      ..sort((a, b) => a.examOrder.compareTo(b.examOrder));

    _isFinished = _questions.isEmpty;
    if (!_isFinished && widget.isExamMode) {
      _startExamTimer();
    }
  }

  List<JlptQuestion> _filterLockedQuestions() {
    final filtered = widget.questions.where((q) {
      if (widget.lockedLevel != null && q.level != widget.lockedLevel) {
        return false;
      }
      if (widget.lockedPaperId != null &&
          widget.lockedPaperId!.isNotEmpty &&
          q.paperId != widget.lockedPaperId) {
        return false;
      }
      if (widget.lockedCategory != null &&
          q.category != widget.lockedCategory) {
        return false;
      }
      return q.options.isNotEmpty;
    }).toList();

    if (widget.mode == JlptQuizMode.paper) {
      filtered.sort((a, b) {
        final byCat = a.category.examOrder.compareTo(b.category.examOrder);
        if (byCat != 0) return byCat;
        return a.id.compareTo(b.id);
      });
    }
    return filtered;
  }

  void _startExamTimer() {
    _examTimer?.cancel();
    final minutes = widget.examDurationMinutes ?? 20;
    _remainingSeconds = minutes * 60;
    _examTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _isFinished) {
        timer.cancel();
        return;
      }
      if (_remainingSeconds <= 1) {
        timer.cancel();
        setState(() => _remainingSeconds = 0);
        _submitExam(auto: true);
      } else {
        setState(() => _remainingSeconds--);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _stopAllAudio();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _examTimer?.cancel();
    _audioSessionToken++;
    stopJlptUrlAudio();
    stopLiveTtsTurn();
    unawaited(_stopTts());
    super.dispose();
  }

  JlptQuestion get _current => _questions[_index];

  bool _canPlayQuestion(JlptQuestion q) {
    if (!mounted) return false;
    if (_isFinished && !_isReviewing) return false;
    if (widget.lockedLevel != null && q.level != widget.lockedLevel) {
      return false;
    }
    if (widget.lockedPaperId != null &&
        widget.lockedPaperId!.isNotEmpty &&
        q.paperId != widget.lockedPaperId) {
      return false;
    }
    if (widget.lockedCategory != null && q.category != widget.lockedCategory) {
      return false;
    }
    return true;
  }

  void _stopAllAudio({bool updateState = true}) {
    _audioSessionToken++;
    stopJlptUrlAudio();
    stopLiveTtsTurn();
    unawaited(_stopTts());
    if (updateState && mounted && (_isPlayingAudio || _playingSlow)) {
      setState(() {
        _isPlayingAudio = false;
        _playingSlow = false;
      });
    }
  }

  Future<void> _playListening({required bool slow}) async {
    final q = _current;
    if (!_canPlayQuestion(q)) return;

    _stopAllAudio(updateState: false);
    final token = _audioSessionToken;

    final url = q.audioUrl?.trim();
    final script = q.audioScript?.trim();
    if ((url == null || url.isEmpty) && (script == null || script.isEmpty)) {
      return;
    }

    setState(() {
      _isPlayingAudio = true;
      _playingSlow = slow;
    });

    // 1. 若题目已绑定整段音频 audioUrl，优先直接播放（离线缓存 + 慢速不变调）
    if (url != null && url.isNotEmpty) {
      final handled = await playJlptUrlAudio(
        url: url,
        playbackRate: slow ? 0.8 : 1.0,
        onEnded: () {
          if (mounted && token == _audioSessionToken) {
            setState(() {
              _isPlayingAudio = false;
              _playingSlow = false;
            });
          }
        },
      );
      if (!mounted || token != _audioSessionToken) return;
      if (handled) {
        setState(() {
          _isPlayingAudio = false;
          _playingSlow = false;
        });
        return;
      }
    }

    // 2. 无固定 MP3 时，若在线神经语音可用且存在 audioTurns，按男女角色逐句带停顿播音
    final turns = q.audioTurns;
    var turnsHandled = false;
    if (turns != null &&
        turns.isNotEmpty &&
        canPlayLiveTtsTurn(text: turns.first.text, role: turns.first.role)) {
      var completedAll = true;
      for (var i = 0; i < turns.length; i++) {
        if (!mounted || token != _audioSessionToken) return;
        final turn = turns[i];
        if (i > 0) {
          final pauseMs = turn.role == 'narrator' ? 950 : 480;
          await Future.delayed(Duration(milliseconds: pauseMs));
          if (!mounted || token != _audioSessionToken) return;
        }
        final ok = await playLiveTtsTurn(
          text: turn.text,
          role: turn.role,
          playbackRate: slow ? 0.8 : 1.0,
        );
        if (!mounted || token != _audioSessionToken) return;
        if (!ok) {
          if (i == 0) completedAll = false;
          break;
        }
      }
      turnsHandled = completedAll;
    }

    // 3. 回退到现有静态/在线 TTS 或手机本地语音
    if (!turnsHandled &&
        script != null &&
        script.isNotEmpty &&
        token == _audioSessionToken) {
      await ref.read(ttsServiceProvider).speak(script, slow: slow);
    }

    if (mounted && token == _audioSessionToken) {
      setState(() {
        _isPlayingAudio = false;
        _playingSlow = false;
      });
    }
  }

  Future<void> _playExampleSentence(String text) async {
    _stopAllAudio();
    final token = _audioSessionToken;
    if (!mounted || token != _audioSessionToken) return;
    await ref.read(ttsServiceProvider).speak(text);
  }

  bool _isQuestionRevealed(JlptQuestion q) {
    if (_isReviewing) return true;
    if (widget.isExamMode) return false;
    return _revealedIds.contains(q.id);
  }

  Future<void> _selectOption(int optionIndex) async {
    if (_isReviewing || _isFinished) return;
    final q = _current;

    if (widget.isExamMode) {
      setState(() {
        _draftAnswers[q.id] = optionIndex;
      });
      return;
    }

    if (_revealedIds.contains(q.id)) return;
    final isCorrect = optionIndex == q.correctIndex;
    setState(() {
      _draftAnswers[q.id] = optionIndex;
      _revealedIds.add(q.id);
      _aiExplanation = null;
      _aiError = null;
    });

    await ref
        .read(jlptProgressProvider.notifier)
        .recordAnswer(questionId: q.id, isCorrect: isCorrect);
  }

  void _goToIndex(int nextIndex) {
    if (nextIndex < 0 || nextIndex >= _questions.length) return;
    if (nextIndex == _index) return;

    _stopAllAudio(updateState: false);
    setState(() {
      _index = nextIndex;
      _isPlayingAudio = false;
      _playingSlow = false;
      _showAudioScript = false;
      _aiExplanation = null;
      _aiError = null;
      _isAiLoading = false;
    });
  }

  void _jumpToSection(JlptCategory cat) {
    final target = _questions.indexWhere((q) => q.category == cat);
    if (target != -1) {
      _goToIndex(target);
    }
  }

  Future<void> _submitExam({bool auto = false}) async {
    if (_isFinished) return;

    final unanswered = _questions
        .where((q) => !_draftAnswers.containsKey(q.id))
        .length;

    if (!auto && widget.isExamMode && unanswered > 0) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('确认交卷？'),
          content: Text('当前还有 $unanswered 题未作答，交卷后将停止计时并展示成绩与解析。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('继续作答'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('确认交卷'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
    }

    _stopAllAudio(updateState: false);
    _examTimer?.cancel();

    var correct = 0;
    var answered = 0;
    final batch = <String, bool>{};
    for (final q in _questions) {
      final sel = _draftAnswers[q.id];
      if (sel != null) {
        answered++;
        final ok = sel == q.correctIndex;
        if (ok) correct++;
        if (widget.isExamMode) {
          batch[q.id] = ok;
        }
      }
    }

    if (batch.isNotEmpty) {
      await ref.read(jlptProgressProvider.notifier).recordBatchAnswers(batch);
    }

    if (widget.mode == JlptQuizMode.paper &&
        widget.lockedLevel != null &&
        widget.lockedPaperId != null &&
        widget.lockedPaperId!.isNotEmpty) {
      await ref
          .read(jlptProgressProvider.notifier)
          .recordPaperResult(
            JlptPaperResult(
              paperId: widget.lockedPaperId!,
              level: widget.lockedLevel!,
              correctCount: correct,
              answeredCount: answered,
              totalCount: _questions.length,
              submittedAtMs: DateTime.now().millisecondsSinceEpoch,
            ),
          );
    }

    if (!mounted) return;
    setState(() {
      _correctCount = correct;
      _answeredCount = answered;
      _isFinished = true;
      _isReviewing = false;
      _isPlayingAudio = false;
      _playingSlow = false;
    });

    if (auto) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('模考时间已到，已自动交卷')),
      );
    }
  }

  void _enterReviewAt(int index) {
    _stopAllAudio(updateState: false);
    setState(() {
      _isReviewing = true;
      _index = index.clamp(0, _questions.length - 1);
      _showAudioScript = false;
      _aiExplanation = null;
      _aiError = null;
      _isAiLoading = false;
    });
  }

  void _backToSummary() {
    _stopAllAudio(updateState: false);
    setState(() {
      _isReviewing = false;
      _isPlayingAudio = false;
      _playingSlow = false;
    });
  }

  void _restart() {
    _stopAllAudio(updateState: false);
    setState(() {
      _draftAnswers.clear();
      _revealedIds.clear();
      _index = 0;
      _correctCount = 0;
      _answeredCount = 0;
      _isFinished = _questions.isEmpty;
      _isReviewing = false;
      _showAudioScript = false;
      _isPlayingAudio = false;
      _playingSlow = false;
      _aiExplanation = null;
      _aiError = null;
      _isAiLoading = false;
    });
    if (!_isFinished && widget.isExamMode) {
      _startExamTimer();
    }
  }

  Future<void> _requestAiExplanation() async {
    if (_isAiLoading) return;
    final targetQuestion = _current;
    final selected = _draftAnswers[targetQuestion.id] ?? targetQuestion.correctIndex;

    final config = ref.read(aiConfigProvider);
    if (!config.isConfigured) {
      setState(() {
        _aiError = '尚未配置 AI 接口，请先到底部「AI」页右上角填入 API Key';
      });
      return;
    }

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

  Future<void> _confirmAndExit() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('退出当前作答？'),
        content: Text(
          widget.isExamMode
              ? '退出后将停止当前听力与倒计时，尚未交卷的作答进度不会保存。'
              : '退出后将停止当前听力并返回上一页。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('继续'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认退出'),
          ),
        ],
      ),
    );
    if (confirm == true && mounted) {
      _stopAllAudio(updateState: false);
      Navigator.of(context).pop();
    }
  }

  void _openAnswerSheet() {
    final colorScheme = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final groups = widget.mode == JlptQuizMode.paper
            ? _paperSections
            : [null];

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      '本卷答题卡（${widget.lockedLevel ?? ''}）',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '已答 ${_draftAnswers.length}/${_questions.length}',
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: groups.map((cat) {
                        final indices = <int>[];
                        for (var i = 0; i < _questions.length; i++) {
                          if (cat == null || _questions[i].category == cat) {
                            indices.add(i);
                          }
                        }
                        if (indices.isEmpty) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (cat != null) ...[
                                Text(
                                  cat.label,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: colorScheme.primary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                              ],
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: indices.map((i) {
                                  final q = _questions[i];
                                  final sel = _draftAnswers[q.id];
                                  final revealed = _isQuestionRevealed(q);
                                  final isCurrent = i == _index;

                                  Color bg = colorScheme.surfaceContainerHighest;
                                  Color fg = colorScheme.onSurfaceVariant;
                                  if (revealed) {
                                    if (sel == null) {
                                      bg = colorScheme.surfaceContainerHighest;
                                    } else if (sel == q.correctIndex) {
                                      bg = Colors.green.withValues(alpha: 0.18);
                                      fg = Colors.green.shade800;
                                    } else {
                                      bg = Colors.red.withValues(alpha: 0.18);
                                      fg = Colors.red.shade800;
                                    }
                                  } else if (sel != null) {
                                    bg = colorScheme.primaryContainer;
                                    fg = colorScheme.onPrimaryContainer;
                                  }

                                  return InkWell(
                                    borderRadius: BorderRadius.circular(20),
                                    onTap: () {
                                      Navigator.of(sheetContext).pop();
                                      _goToIndex(i);
                                    },
                                    child: Container(
                                      width: 40,
                                      height: 40,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: bg,
                                        shape: BoxShape.circle,
                                        border: isCurrent
                                            ? Border.all(
                                                color: colorScheme.primary,
                                                width: 2.2,
                                              )
                                            : null,
                                      ),
                                      child: Text(
                                        '${i + 1}',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: fg,
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
                if (!_isFinished && widget.isExamMode) ...[
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.of(sheetContext).pop();
                      _submitExam();
                    },
                    icon: const Icon(Icons.assignment_turned_in_rounded),
                    label: const Text('交卷评分'),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  String _formatTimer(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final shouldInterceptBack =
        _isReviewing || (!_isFinished && (_draftAnswers.isNotEmpty || _isPlayingAudio));

    return PopScope(
      canPop: !shouldInterceptBack,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _stopAllAudio(updateState: false);
          return;
        }
        if (_isReviewing) {
          _backToSummary();
          return;
        }
        _confirmAndExit();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _isReviewing ? '${widget.title} · 复盘' : widget.title,
            style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
          ),
          actions: [
            if (!_isFinished && widget.isExamMode)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: _remainingSeconds < 120
                          ? Colors.red.withValues(alpha: 0.14)
                          : colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _formatTimer(_remainingSeconds),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: _remainingSeconds < 120
                            ? Colors.red.shade700
                            : colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                ),
              ),
            if (!_isFinished || _isReviewing)
              IconButton(
                tooltip: '答题卡',
                onPressed: _openAnswerSheet,
                icon: const Icon(Icons.grid_view_rounded),
              ),
          ],
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: _questions.isEmpty
                ? const Center(child: Text('当前锁定条件下暂无可用题目'))
                : (_isFinished && !_isReviewing)
                    ? _buildSummary(colorScheme)
                    : _buildQuestionView(colorScheme),
          ),
        ),
      ),
    );
  }

  Widget _buildQuestionView(ColorScheme colorScheme) {
    final q = _current;
    final total = _questions.length;
    final progress = (_index + 1) / total;
    final revealed = _isQuestionRevealed(q);
    final selected = _draftAnswers[q.id];
    final hasListeningAudio =
        q.category == JlptCategory.listening &&
        ((q.audioUrl != null && q.audioUrl!.isNotEmpty) ||
            (q.audioScript != null && q.audioScript!.trim().isNotEmpty));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 整卷模式下展示本套试卷内部板块条（仅限当前锁定的这套卷）
        if (widget.mode == JlptQuizMode.paper && _paperSections.length > 1) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _paperSections.map((cat) {
                final active = q.category == cat;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(cat.label),
                    selected: active,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _jumpToSection(cat),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 8),
        ],

        // 顶部进度条
        Row(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: progress, minHeight: 7),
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
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _TagChip(
                      label: widget.lockedLevel != null
                          ? '锁定 ${q.level}'
                          : q.level,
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
                    if (widget.isExamMode && !_isReviewing)
                      _TagChip(
                        label: '模考中',
                        bg: Colors.orange.withValues(alpha: 0.16),
                        fg: Colors.orange.shade900,
                      ),
                  ],
                ),
                const SizedBox(height: 14),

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

                if (hasListeningAudio) ...[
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
                        Row(
                          children: [
                            Icon(
                              Icons.headphones_rounded,
                              size: 18,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _isPlayingAudio
                                    ? '正在播放 ${q.level} 听力${_playingSlow ? '（慢速 0.8x）' : ''}…'
                                    : '${q.level} 听力音频（点击播放，切题自动停止）',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: _isPlayingAudio
                                      ? colorScheme.primary
                                      : colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: () => _playListening(slow: false),
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: Text(_isPlayingAudio ? '重播' : '播放听力'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _playListening(slow: true),
                              icon: const Icon(Icons.slow_motion_video_rounded),
                              label: const Text('慢速 0.8x'),
                            ),
                            if (_isPlayingAudio)
                              OutlinedButton.icon(
                                onPressed: _stopAllAudio,
                                icon: const Icon(Icons.stop_rounded),
                                label: const Text('停止'),
                              ),
                            if (revealed &&
                                q.audioScript != null &&
                                q.audioScript!.trim().isNotEmpty)
                              TextButton(
                                onPressed: () => setState(
                                  () => _showAudioScript = !_showAudioScript,
                                ),
                                child: Text(_showAudioScript ? '隐藏原文' : '查看原文'),
                              ),
                          ],
                        ),
                        if (_showAudioScript &&
                            q.audioScript != null &&
                            q.audioScript!.trim().isNotEmpty) ...[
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

                Text(
                  q.prompt,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 16),

                ...List.generate(q.options.length, (i) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _buildOptionTile(
                      q,
                      i,
                      colorScheme,
                      selected: selected,
                      revealed: revealed,
                    ),
                  );
                }),

                if (revealed) ...[
                  const SizedBox(height: 8),
                  _buildExplanationCard(q, selected, colorScheme),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 10),
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: _index > 0 ? () => _goToIndex(_index - 1) : null,
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: const Text('上一题'),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _isReviewing
                  ? FilledButton(
                      onPressed: _index + 1 < total
                          ? () => _goToIndex(_index + 1)
                          : _backToSummary,
                      child: Text(_index + 1 < total ? '下一题复盘' : '返回成绩单'),
                    )
                  : widget.isExamMode
                      ? FilledButton(
                          onPressed: _index + 1 < total
                              ? () => _goToIndex(_index + 1)
                              : () => _submitExam(),
                          child: Text(_index + 1 < total ? '下一题' : '交卷评分'),
                        )
                      : FilledButton(
                          onPressed: revealed
                              ? (_index + 1 < total
                                    ? () => _goToIndex(_index + 1)
                                    : () => _submitExam(auto: false))
                              : null,
                          child: Text(
                            _index + 1 < total ? '下一题' : '查看本轮成绩',
                          ),
                        ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildOptionTile(
    JlptQuestion q,
    int optionIndex,
    ColorScheme colorScheme, {
    required int? selected,
    required bool revealed,
  }) {
    final isSelected = selected == optionIndex;
    final isCorrectOption = optionIndex == q.correctIndex;

    Color borderColor = colorScheme.outlineVariant;
    Color bgColor = colorScheme.surface;
    IconData? trailingIcon;
    Color? trailingColor;

    if (revealed) {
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
    } else if (isSelected) {
      borderColor = colorScheme.primary;
      bgColor = colorScheme.primaryContainer.withValues(alpha: 0.35);
    }

    final letter = String.fromCharCode(65 + optionIndex);

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: revealed ? null : () => _selectOption(optionIndex),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: borderColor,
            width: isSelected ? 1.8 : 1.2,
          ),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: isSelected && !revealed
                  ? colorScheme.primary
                  : colorScheme.surfaceContainerHighest,
              child: Text(
                letter,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: isSelected && !revealed
                      ? colorScheme.onPrimary
                      : colorScheme.onSurfaceVariant,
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

  Widget _buildExplanationCard(
    JlptQuestion q,
    int? selected,
    ColorScheme colorScheme,
  ) {
    final isUnanswered = selected == null;
    final isCorrect = !isUnanswered && selected == q.correctIndex;
    final correctLetter = String.fromCharCode(65 + q.correctIndex);

    final statusColor = isCorrect
        ? Colors.green.shade700
        : (isUnanswered ? colorScheme.onSurfaceVariant : Colors.red.shade700);
    final statusIcon = isCorrect
        ? Icons.check_circle_rounded
        : (isUnanswered ? Icons.help_outline_rounded : Icons.error_rounded);
    final statusText = isCorrect
        ? '回答正确！'
        : (isUnanswered
              ? '本题未作答（正确答案：$correctLetter）'
              : '回答错误（已自动收入错题本，正解：$correctLetter）');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isCorrect
              ? Colors.green.shade400
              : (isUnanswered
                    ? colorScheme.outlineVariant
                    : Colors.red.shade300),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(statusIcon, color: statusColor, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  statusText,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: statusColor,
                  ),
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
                  onPressed: () => _playExampleSentence(ai.exampleJp),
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
    final total = _questions.length;
    final accuracy = total == 0 ? 0 : ((_correctCount / total) * 100).round();
    final unanswered = total - _answeredCount;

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
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  unanswered > 0
                      ? '答对 $_correctCount / $total 题（未作答 $unanswered 题）'
                      : '答对 $_correctCount / $total 题',
                ),
                const SizedBox(height: 6),
                Text(
                  '点击下方任意题目可进入复盘、重听音频与查看 AI 精讲',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.separated(
            itemCount: _questions.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final q = _questions[i];
              final sel = _draftAnswers[q.id];
              final isCorrect = sel != null && sel == q.correctIndex;
              final icon = sel == null
                  ? Icons.help_outline
                  : (isCorrect ? Icons.check_circle : Icons.cancel);
              final color = sel == null
                  ? colorScheme.onSurfaceVariant
                  : (isCorrect ? Colors.green : Colors.red);

              return ListTile(
                leading: Icon(icon, color: color),
                title: Text(
                  '${i + 1}. ${q.prompt}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${q.category.label} · 正确答案：${q.options[q.correctIndex]}',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _enterReviewAt(i),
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
                child: const Text('返回专区'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: _restart,
                child: const Text('再做一遍'),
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