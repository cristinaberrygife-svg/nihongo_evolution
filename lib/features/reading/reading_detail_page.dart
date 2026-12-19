import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nihongo_evolution/core/services/tts_service.dart';
import 'reading_repository.dart';

class ReadingDetailPage extends ConsumerStatefulWidget {
  final ReadingArticle article;
  final int initialSentenceIndex;

  const ReadingDetailPage({
    super.key,
    required this.article,
    this.initialSentenceIndex = 0,
  });

  @override
  ConsumerState<ReadingDetailPage> createState() => _ReadingDetailPageState();
}

class _ReadingDetailPageState extends ConsumerState<ReadingDetailPage> {
  // 0: 对话跟读  1: 听音选词练习
  int _tabIndex = 0;

  // 对话模式状态
  late int _activeSentenceIndex;
  int _activeTokenIndex = -1; // 当前正在朗读的词块下标（-1 表示未高亮单个词）
  int _activeTokenDurationMs = 360;
  int _tokenAnimNonce = 0; // 每次切词自增，确保扫光动画从 0 平滑启动
  double _paceCalibration = 1.0; // 无逐词回调时的自动语速校准倍率
  bool _isPlaying = false;
  bool _isRepeatSingle = false;
  bool _isSlow = false;
  int _shadowPauseSeconds = 2;
  bool _showKana = true;
  bool _showRomaji = true;
  bool _showChinese = true;
  final Set<String> _expandedNoteIds = {};
  int _playRunId = 0;
  late final List<GlobalKey> _sentenceKeys;

  // 练习模式状态
  int _practiceIndex = 0;
  List<int> _currentBlanks = [];
  List<int?> _filledBankIndices = [];
  List<ReadingToken> _wordBank = [];
  bool? _practiceResult; // null: 作答中, true: 全对, false: 有误
  int _practiceCorrectCount = 0;
  bool _practiceFinished = false;

  List<ReadingSentence> get _sentences => widget.article.sentences;

  @override
  void initState() {
    super.initState();
    _sentenceKeys = List.generate(_sentences.length, (_) => GlobalKey());
    if (_sentences.isEmpty) {
      _activeSentenceIndex = 0;
      _practiceFinished = true;
    } else {
      _activeSentenceIndex =
          widget.initialSentenceIndex.clamp(0, _sentences.length - 1);
      _setupPracticeSentence(0);
    }
  }

  @override
  void dispose() {
    _playRunId++;
    ref.read(ttsServiceProvider).stop();
    super.dispose();
  }

  // ==================== 音频播放与引擎事件同步动效 ====================

  void _scrollToSentence(int index) {
    if (index < 0 || index >= _sentenceKeys.length) return;
    final ctx = _sentenceKeys[index].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
        alignment: 0.28,
      );
    }
  }

  Future<void> _stopPlayback() async {
    _playRunId++;
    await ref.read(ttsServiceProvider).stop();
    if (mounted && (_isPlaying || _activeTokenIndex != -1)) {
      setState(() {
        _isPlaying = false;
        _activeTokenIndex = -1;
      });
    }
  }

  int _moraCount(String spoken) {
    final cleaned = spoken.replaceAll(RegExp(r'[。、！？「」『』・,.!?\s]'), '');
    if (cleaned.isEmpty) return 1;
    // 拗音小假名与前一假名合为一拍，不额外计拍
    final withoutSmall =
        cleaned.replaceAll(RegExp(r'[ゃゅょぁぃぅぇぉャュョァィゥェォ]'), '');
    return max(1, withoutSmall.length);
  }

  bool _isShortParticle(ReadingToken token) {
    final pure = token.text.replaceAll(RegExp(r'[。、！？「」『』・,.!?\s]'), '');
    return !token.isKey && pure.length <= 1;
  }

  int _rawTokenDurationMs(ReadingToken token) {
    final spoken = (token.kana.isNotEmpty ? token.kana : token.text).trim();
    final moras = _moraCount(spoken);
    final hasComma = spoken.contains('、') || spoken.contains(',');
    final hasPeriod =
        spoken.contains('。') || spoken.contains('！') || spoken.contains('？');

    final basePerMora = _isSlow ? 205 : 138;
    final factor = _isShortParticle(token) ? 0.84 : 1.0;
    final speechMs = (moras * basePerMora * factor).round();
    final pauseMs = hasPeriod ? 230 : (hasComma ? 140 : 0);
    return (speechMs + pauseMs).clamp(180, 2200);
  }

  int _tokenDurationMs(ReadingToken token) {
    return (_rawTokenDurationMs(token) * _paceCalibration)
        .round()
        .clamp(160, 2400);
  }

  List<int> _tokenEndOffsets(ReadingSentence sentence) {
    final ends = <int>[];
    var cursor = 0;
    for (final token in sentence.tokens) {
      cursor += token.text.length;
      ends.add(cursor);
    }
    return ends;
  }

  int _tokenIndexForCharOffset(List<int> tokenEnds, int charOffset) {
    if (tokenEnds.isEmpty) return -1;
    for (var i = 0; i < tokenEnds.length; i++) {
      if (charOffset < tokenEnds[i]) return i;
    }
    return tokenEnds.length - 1;
  }

  Future<void> _speakAndWait(ReadingSentence sentence, int runId) async {
    final tokenEnds = _tokenEndOffsets(sentence);
    final leadingTrim = sentence.jp.length - sentence.jp.trimLeft().length;
    final startCompleter = Completer<void>();
    final speechWatch = Stopwatch();
    var hasEngineProgress = false;
    var speechEnded = false;

    void triggerStart() {
      if (!startCompleter.isCompleted) {
        speechWatch.start();
        startCompleter.complete();
      }
    }

    void activateToken(int tokenIndex) {
      if (!mounted || _playRunId != runId || speechEnded) return;
      if (tokenIndex < 0 || tokenIndex >= sentence.tokens.length) return;
      if (_activeTokenIndex == tokenIndex) return;
      final waitMs = _tokenDurationMs(sentence.tokens[tokenIndex]);
      setState(() {
        _activeTokenIndex = tokenIndex;
        _activeTokenDurationMs = waitMs;
        _tokenAnimNonce++;
      });
    }

    final speakFuture = ref.read(ttsServiceProvider).speak(
          sentence.jp,
          slow: _isSlow,
          speaker: sentence.speaker,
          onStart: triggerStart,
          onProgress: (start, _) {
            triggerStart();
            hasEngineProgress = true;
            final idx =
                _tokenIndexForCharOffset(tokenEnds, start + leadingTrim);
            activateToken(idx);
          },
        );

    // 兜底扫词协程：严格等真正出声后再启动；若引擎回报了实时进度则立即退出让位
    unawaited(() async {
      await startCompleter.future.timeout(
        Duration(milliseconds: kIsWeb ? 550 : 300),
        onTimeout: triggerStart,
      );
      if (!mounted || _playRunId != runId || speechEnded || hasEngineProgress) {
        return;
      }
      for (var i = 0; i < sentence.tokens.length; i++) {
        if (!mounted ||
            _playRunId != runId ||
            speechEnded ||
            hasEngineProgress) {
          return;
        }
        activateToken(i);
        final waitMs = _tokenDurationMs(sentence.tokens[i]);
        await Future<void>.delayed(Duration(milliseconds: waitMs));
      }
    }());

    await speakFuture;
    speechEnded = true;
    speechWatch.stop();

    // 若当前声线未回报逐词位置，根据本句真实耗时自动校准后续语速
    if (!hasEngineProgress && speechWatch.elapsedMilliseconds >= 500) {
      final rawEstimatedMs = sentence.tokens
          .fold<int>(0, (sum, t) => sum + _rawTokenDurationMs(t));
      if (rawEstimatedMs > 0) {
        final ratio = speechWatch.elapsedMilliseconds / rawEstimatedMs;
        if (ratio >= 0.55 && ratio <= 1.8) {
          _paceCalibration =
              (_paceCalibration * 0.4 + ratio * 0.6).clamp(0.72, 1.38);
        }
      }
    }

    if (mounted && _playRunId == runId) {
      setState(() => _activeTokenIndex = -1);
    }
  }

  Future<void> _playSingleSentence(int index) async {
    if (index < 0 || index >= _sentences.length) return;
    _playRunId++;
    final runId = _playRunId;

    setState(() {
      _activeSentenceIndex = index;
      _activeTokenIndex = -1;
      _isPlaying = true;
    });
    _scrollToSentence(index);

    await ref
        .read(readingProgressProvider.notifier)
        .updateSentenceProgress(widget.article.id, index);

    if (_isRepeatSingle) {
      await _runPlaybackLoop(startIndex: index, runId: runId);
      return;
    }

    await _speakAndWait(_sentences[index], runId);
    if (mounted && _playRunId == runId) {
      setState(() {
        _isPlaying = false;
        _activeTokenIndex = -1;
      });
    }
  }

  Future<void> _playSingleToken(int sentenceIndex, int tokenIndex) async {
    if (sentenceIndex < 0 || sentenceIndex >= _sentences.length) return;
    final tokens = _sentences[sentenceIndex].tokens;
    if (tokenIndex < 0 || tokenIndex >= tokens.length) return;

    _playRunId++;
    final runId = _playRunId;
    final token = tokens[tokenIndex];
    final durationMs = _tokenDurationMs(token);
    var started = false;
    var finished = false;

    void highlightToken() {
      if (started || finished || !mounted || _playRunId != runId) return;
      started = true;
      setState(() {
        _activeSentenceIndex = sentenceIndex;
        _activeTokenIndex = tokenIndex;
        _activeTokenDurationMs = durationMs;
        _tokenAnimNonce++;
        _isPlaying = false;
      });
    }

    setState(() {
      _activeSentenceIndex = sentenceIndex;
      _activeTokenIndex = -1;
      _isPlaying = false;
    });

    unawaited(
      Future<void>.delayed(
        Duration(milliseconds: kIsWeb ? 350 : 200),
        highlightToken,
      ),
    );

    await ref.read(ttsServiceProvider).speak(
          token.text,
          slow: _isSlow,
          speaker: _sentences[sentenceIndex].speaker,
          onStart: highlightToken,
        );

    finished = true;
    if (mounted && _playRunId == runId) {
      setState(() => _activeTokenIndex = -1);
    }
  }

  Future<void> _toggleAutoPlay() async {
    if (_sentences.isEmpty) return;
    if (_isPlaying) {
      await _stopPlayback();
      return;
    }
    _playRunId++;
    final runId = _playRunId;
    setState(() => _isPlaying = true);
    await _runPlaybackLoop(startIndex: _activeSentenceIndex, runId: runId);
  }

  Future<void> _runPlaybackLoop({
    required int startIndex,
    required int runId,
  }) async {
    var current = startIndex;

    while (mounted && _playRunId == runId) {
      setState(() {
        _activeSentenceIndex = current;
        _activeTokenIndex = -1;
      });
      _scrollToSentence(current);
      await ref
          .read(readingProgressProvider.notifier)
          .updateSentenceProgress(widget.article.id, current);

      await _speakAndWait(_sentences[current], runId);
      if (!mounted || _playRunId != runId) return;

      // 跟读停顿时间，给用户复述模仿
      if (_shadowPauseSeconds > 0) {
        setState(() => _activeTokenIndex = -1);
        await Future<void>.delayed(Duration(seconds: _shadowPauseSeconds));
        if (!mounted || _playRunId != runId) return;
      }

      if (_isRepeatSingle) {
        continue;
      }

      if (current + 1 < _sentences.length) {
        current++;
      } else {
        await ref
            .read(readingProgressProvider.notifier)
            .recordCompletion(widget.article.id);
        if (mounted && _playRunId == runId) {
          setState(() {
            _isPlaying = false;
            _activeTokenIndex = -1;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('本篇全文跟读已完成 +1！')),
          );
        }
        return;
      }
    }
  }

  // ==================== 练习模式（听音选词填空） ====================

  void _setupPracticeSentence(int index) {
    if (index < 0 || index >= _sentences.length) {
      _practiceFinished = true;
      return;
    }

    final sentence = _sentences[index];
    final validBlanks = sentence.blankIndices
        .where((i) => i >= 0 && i < sentence.tokens.length)
        .toList();

    if (validBlanks.isEmpty) {
      for (var i = 0; i < sentence.tokens.length; i++) {
        if (sentence.tokens[i].isKey || sentence.tokens[i].text.length >= 2) {
          validBlanks.add(i);
          if (validBlanks.length >= 2) break;
        }
      }
      if (validBlanks.isEmpty && sentence.tokens.isNotEmpty) {
        validBlanks.add(0);
      }
    }
    validBlanks.sort();

    final bank = <ReadingToken>[
      for (final b in validBlanks) sentence.tokens[b],
    ];
    final usedTexts = bank.map((t) => t.text).toSet();

    final candidates = <ReadingToken>[];
    for (final s in _sentences) {
      for (final t in s.tokens) {
        final cleaned = t.text.trim();
        if (cleaned.length >= 2 && !usedTexts.contains(cleaned)) {
          usedTexts.add(cleaned);
          candidates.add(t);
        }
      }
    }
    candidates.shuffle(Random(sentence.id.hashCode));
    for (final c in candidates) {
      if (bank.length >= 6) break;
      bank.add(c);
    }
    bank.shuffle(Random(sentence.id.hashCode + index));

    _practiceIndex = index;
    _currentBlanks = validBlanks;
    _filledBankIndices = List<int?>.filled(validBlanks.length, null);
    _wordBank = bank;
    _practiceResult = null;
  }

  void _onTapWordBank(int bankIndex) {
    if (_practiceResult == true) return;
    if (_filledBankIndices.contains(bankIndex)) return;

    final emptySlot = _filledBankIndices.indexOf(null);
    if (emptySlot == -1) return;

    setState(() {
      _filledBankIndices[emptySlot] = bankIndex;
      _practiceResult = null;

      if (!_filledBankIndices.contains(null)) {
        final sentence = _sentences[_practiceIndex];
        var allMatch = true;
        for (var i = 0; i < _currentBlanks.length; i++) {
          final targetText = sentence.tokens[_currentBlanks[i]].text;
          final pickedText = _wordBank[_filledBankIndices[i]!].text;
          if (pickedText != targetText) {
            allMatch = false;
            break;
          }
        }
        _practiceResult = allMatch;
        if (allMatch) {
          _practiceCorrectCount++;
        }
      }
    });
  }

  void _onTapBlankSlot(int slotIndex) {
    if (_practiceResult == true) return;
    if (_filledBankIndices[slotIndex] == null) return;
    setState(() {
      _filledBankIndices[slotIndex] = null;
      _practiceResult = null;
    });
  }

  void _clearCurrentPractice() {
    setState(() {
      _filledBankIndices = List<int?>.filled(_currentBlanks.length, null);
      _practiceResult = null;
    });
  }

  void _nextPracticeSentence() {
    ref.read(ttsServiceProvider).stop();
    if (_practiceIndex + 1 >= _sentences.length) {
      setState(() => _practiceFinished = true);
      return;
    }
    setState(() {
      _setupPracticeSentence(_practiceIndex + 1);
    });
    _speakPracticeCurrent(slow: false);
  }

  void _restartPractice() {
    ref.read(ttsServiceProvider).stop();
    setState(() {
      _practiceCorrectCount = 0;
      _practiceFinished = false;
      _setupPracticeSentence(0);
    });
  }

  Future<void> _speakPracticeCurrent({required bool slow}) async {
    if (_sentences.isEmpty || _practiceFinished) return;
    final sentence = _sentences[_practiceIndex];
    await ref.read(ttsServiceProvider).speak(
          sentence.jp,
          slow: slow,
          speaker: sentence.speaker,
        );
  }

  // ==================== 设置底部弹窗 ====================

  Future<void> _showDisplaySettingsSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '跟读显示与节奏设置',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('显示假名注音'),
                      value: _showKana,
                      onChanged: (v) {
                        setState(() => _showKana = v);
                        setModalState(() {});
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('显示罗马音'),
                      value: _showRomaji,
                      onChanged: (v) {
                        setState(() => _showRomaji = v);
                        setModalState(() {});
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('显示中文翻译'),
                      value: _showChinese,
                      onChanged: (v) {
                        setState(() => _showChinese = v);
                        setModalState(() {});
                      },
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Expanded(child: Text('连续跟读句间停顿')),
                        Text(
                          '$_shadowPauseSeconds 秒',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    Slider(
                      value: _shadowPauseSeconds.toDouble(),
                      min: 0,
                      max: 5,
                      divisions: 5,
                      label: '$_shadowPauseSeconds 秒',
                      onChanged: (v) {
                        setState(() => _shadowPauseSeconds = v.round());
                        setModalState(() {});
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ==================== UI 构建 ====================

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final progress = ref.watch(readingProgressProvider);
    final isBookmarked =
        progress.bookmarkedArticleIds.contains(widget.article.id);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.article.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: isBookmarked ? '取消收藏' : '收藏素材',
            onPressed: () => ref
                .read(readingProgressProvider.notifier)
                .toggleBookmarkArticle(widget.article.id),
            icon: Icon(
              isBookmarked
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
              color: isBookmarked ? colorScheme.primary : null,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: _SegmentedSwitch(
              selectedIndex: _tabIndex,
              onChanged: (index) async {
                if (index == _tabIndex) return;
                await _stopPlayback();
                setState(() => _tabIndex = index);
              },
            ),
          ),
          Expanded(
            child: _tabIndex == 0
                ? _buildDialogueTab(colorScheme)
                : _buildPracticeTab(colorScheme),
          ),
        ],
      ),
    );
  }

  Widget _buildDialogueTab(ColorScheme colorScheme) {
    if (_sentences.isEmpty) {
      return const Center(child: Text('暂无句子内容'));
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Row(
            children: [
              Icon(
                Icons.touch_app_rounded,
                size: 14,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                '轻点卡片整句跟读 · 长按单词单独发音',
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            itemCount: _sentences.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              final s = _sentences[index];
              final isActive = index == _activeSentenceIndex;
              final isNoteExpanded = _expandedNoteIds.contains(s.id);
              return _SentenceDialogueCard(
                key: _sentenceKeys[index],
                sentence: s,
                isActive: isActive,
                isSentencePlaying: isActive && _isPlaying,
                activeTokenIndex: isActive ? _activeTokenIndex : -1,
                activeTokenDurationMs: _activeTokenDurationMs,
                tokenAnimNonce: _tokenAnimNonce,
                showKana: _showKana,
                showRomaji: _showRomaji,
                showChinese: _showChinese,
                isNoteExpanded: isNoteExpanded,
                onTapCard: () => _playSingleSentence(index),
                onLongPressToken: (tokenIndex) =>
                    _playSingleToken(index, tokenIndex),
                onToggleNote: s.note == null || s.note!.isEmpty
                    ? null
                    : () {
                        setState(() {
                          if (isNoteExpanded) {
                            _expandedNoteIds.remove(s.id);
                          } else {
                            _expandedNoteIds.add(s.id);
                          }
                        });
                      },
              );
            },
          ),
        ),
        _buildBottomPlayer(colorScheme),
      ],
    );
  }

  Widget _buildBottomPlayer(ColorScheme colorScheme) {
    final total = _sentences.length;
    final sliderMax = total > 1 ? (total - 1).toDouble() : 1.0;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: colorScheme.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(
                  '第 ${_activeSentenceIndex + 1} / $total 句',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                Expanded(
                  child: Slider(
                    value: _activeSentenceIndex
                        .toDouble()
                        .clamp(0.0, sliderMax),
                    min: 0,
                    max: sliderMax,
                    divisions: total > 1 ? total - 1 : 1,
                    onChanged: total <= 1
                        ? null
                        : (v) {
                            final next = v.round();
                            if (next != _activeSentenceIndex) {
                              _playSingleSentence(next);
                            }
                          },
                  ),
                ),
                Text(
                  '${widget.article.durationSeconds}秒',
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _PlayerControlButton(
                  icon: Icons.repeat_one_rounded,
                  label: _isRepeatSingle ? '循环中' : '重复',
                  isActive: _isRepeatSingle,
                  onTap: () =>
                      setState(() => _isRepeatSingle = !_isRepeatSingle),
                ),
                InkWell(
                  onTap: _toggleAutoPlay,
                  customBorder: const CircleBorder(),
                  child: Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      color: colorScheme.primary,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      _isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: colorScheme.onPrimary,
                      size: 32,
                    ),
                  ),
                ),
                _PlayerControlButton(
                  icon: Icons.speed_rounded,
                  label: _isSlow ? '0.7x' : '1x',
                  isActive: _isSlow,
                  onTap: () => setState(() {
                    _isSlow = !_isSlow;
                    _paceCalibration = 1.0;
                  }),
                ),
                _PlayerControlButton(
                  icon: Icons.tune_rounded,
                  label: '设置',
                  isActive: false,
                  onTap: _showDisplaySettingsSheet,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ==================== 练习模式 UI ====================

  Widget _buildPracticeTab(ColorScheme colorScheme) {
    if (_sentences.isEmpty) {
      return const Center(child: Text('暂无练习内容'));
    }

    if (_practiceFinished) {
      final total = _sentences.length;
      final accuracy =
          total == 0 ? 0 : ((_practiceCorrectCount / total) * 100).round();

      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.emoji_events_rounded,
                size: 72,
                color: colorScheme.primary,
              ),
              const SizedBox(height: 14),
              Text(
                '听音填空练习完成！',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 8),
              Text(
                '一次答对 $_practiceCorrectCount / $total 句（正确率 $accuracy%）',
                style: TextStyle(color: colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                children: [
                  OutlinedButton(
                    onPressed: () => setState(() => _tabIndex = 0),
                    child: const Text('回到对话跟读'),
                  ),
                  FilledButton.icon(
                    onPressed: _restartPractice,
                    icon: const Icon(Icons.replay_rounded),
                    label: const Text('再练一遍'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final sentence = _sentences[_practiceIndex];

    return Column(
      children: [
        Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Text(
                '段落进度：${_practiceIndex + 1} / ${_sentences.length}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text(
                '点击下方词块填空',
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colorScheme.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SpeakerHeader(speaker: sentence.speaker),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 6,
                    runSpacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    children: List.generate(sentence.tokens.length, (tIdx) {
                      final blankSlot = _currentBlanks.indexOf(tIdx);
                      if (blankSlot != -1) {
                        final bankIdx = _filledBankIndices[blankSlot];
                        final picked =
                            bankIdx == null ? null : _wordBank[bankIdx];

                        Color borderColor = colorScheme.primary;
                        Color bgColor = colorScheme.primaryContainer
                            .withValues(alpha: 0.25);
                        if (_practiceResult == true) {
                          borderColor = Colors.green.shade600;
                          bgColor = Colors.green.withValues(alpha: 0.12);
                        } else if (_practiceResult == false) {
                          borderColor = Colors.red.shade600;
                          bgColor = Colors.red.withValues(alpha: 0.12);
                        }

                        return InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => _onTapBlankSlot(blankSlot),
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 64),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: picked == null
                                  ? colorScheme.surfaceContainerHighest
                                  : bgColor,
                              borderRadius: BorderRadius.circular(8),
                              border: Border(
                                bottom: BorderSide(
                                  color: borderColor,
                                  width: 2,
                                ),
                              ),
                            ),
                            child: Text(
                              picked?.text ?? '   ',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                                color: picked == null
                                    ? colorScheme.onSurfaceVariant
                                    : colorScheme.onSurface,
                              ),
                            ),
                          ),
                        );
                      }

                      final token = sentence.tokens[tIdx];
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (token.kana.isNotEmpty)
                            Text(
                              token.kana,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            )
                          else
                            const SizedBox(height: 14),
                          Text(
                            token.text,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      );
                    }),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    sentence.cn,
                    style: TextStyle(
                      fontSize: 14,
                      color: colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '选择正确的单词：',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _wordBank.length,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 1.75,
                    ),
                    itemBuilder: (context, i) {
                      final token = _wordBank[i];
                      final isUsed = _filledBankIndices.contains(i);

                      return InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: isUsed ? null : () => _onTapWordBank(i),
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 150),
                          opacity: isUsed ? 0.35 : 1.0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: colorScheme.outlineVariant,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (token.kana.isNotEmpty)
                                  Text(
                                    token.kana,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                Text(
                                  token.text,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  if (_practiceResult != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _practiceResult!
                            ? Colors.green.withValues(alpha: 0.12)
                            : Colors.red.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _practiceResult!
                                ? Icons.check_circle_rounded
                                : Icons.error_rounded,
                            color: _practiceResult!
                                ? Colors.green.shade700
                                : Colors.red.shade700,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _practiceResult!
                                  ? '太棒了，完全正确！'
                                  : '顺序或选词有误，点空缺处撤回或重填试试。',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: _practiceResult!
                                    ? Colors.green.shade800
                                    : Colors.red.shade800,
                              ),
                            ),
                          ),
                          if (!_practiceResult!)
                            TextButton(
                              onPressed: _clearCurrentPractice,
                              child: const Text('重填'),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        Container(
          margin: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _speakPracticeCurrent(slow: true),
                  icon: const Icon(Icons.slow_motion_video_rounded, size: 18),
                  label: const Text('慢速听'),
                ),
                InkWell(
                  onTap: () => _speakPracticeCurrent(slow: false),
                  customBorder: const CircleBorder(),
                  child: Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      color: colorScheme.primary,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.play_arrow_rounded,
                      color: colorScheme.onPrimary,
                      size: 32,
                    ),
                  ),
                ),
                FilledButton(
                  onPressed:
                      _practiceResult == true ? _nextPracticeSentence : null,
                  child: Text(
                    _practiceIndex + 1 >= _sentences.length ? '完成' : '下一句',
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ==================== 子组件 ====================

class _SegmentedSwitch extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  const _SegmentedSwitch({
    required this.selectedIndex,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          _buildItem(context, 0, '对话'),
          _buildItem(context, 1, '练习'),
        ],
      ),
    );
  }

  Widget _buildItem(BuildContext context, int index, String label) {
    final colorScheme = Theme.of(context).colorScheme;
    final selected = selectedIndex == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => onChanged(index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? colorScheme.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 6,
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: selected ? FontWeight.bold : FontWeight.w500,
              color: selected
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _SpeakerHeader extends StatelessWidget {
  final String speaker;

  const _SpeakerHeader({required this.speaker});

  Color _avatarColor(String name) {
    const palette = [
      Color(0xFF5E4AE3),
      Color(0xFF0E9F6E),
      Color(0xFF2563EB),
      Color(0xFFEA580C),
      Color(0xFFDB2777),
    ];
    return palette[name.hashCode.abs() % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final color = _avatarColor(speaker);
    final initial = speaker.isEmpty ? '話' : speaker.substring(0, 1);
    return Row(
      children: [
        CircleAvatar(
          radius: 15,
          backgroundColor: color.withValues(alpha: 0.16),
          child: Text(
            initial,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          speaker,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _SentenceDialogueCard extends StatelessWidget {
  final ReadingSentence sentence;
  final bool isActive;
  final bool isSentencePlaying;
  final int activeTokenIndex;
  final int activeTokenDurationMs;
  final int tokenAnimNonce;
  final bool showKana;
  final bool showRomaji;
  final bool showChinese;
  final bool isNoteExpanded;
  final VoidCallback onTapCard;
  final ValueChanged<int> onLongPressToken;
  final VoidCallback? onToggleNote;

  const _SentenceDialogueCard({
    super.key,
    required this.sentence,
    required this.isActive,
    required this.isSentencePlaying,
    required this.activeTokenIndex,
    required this.activeTokenDurationMs,
    required this.tokenAnimNonce,
    required this.showKana,
    required this.showRomaji,
    required this.showChinese,
    required this.isNoteExpanded,
    required this.onTapCard,
    required this.onLongPressToken,
    required this.onToggleNote,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTapCard,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isActive
              ? colorScheme.primaryContainer.withValues(alpha: 0.24)
              : colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isActive
                ? colorScheme.primary.withValues(alpha: 0.75)
                : colorScheme.outlineVariant,
            width: isActive ? 1.3 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _SpeakerHeader(speaker: sentence.speaker),
            const SizedBox(height: 10),

            // 三行词块：柔光扫过 + 呼吸微浮，不生硬跳格
            Wrap(
              spacing: 8,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: List.generate(sentence.tokens.length, (i) {
                final token = sentence.tokens[i];
                final isSpeakingToken = isActive && activeTokenIndex == i;
                final isSpoken =
                    isSentencePlaying && activeTokenIndex > i;
                final isUnread = isSentencePlaying &&
                    activeTokenIndex >= 0 &&
                    i > activeTokenIndex;

                return _FluidReadingToken(
                  token: token,
                  sweepKey: ValueKey(
                    'sweep_${sentence.id}_${i}_$tokenAnimNonce',
                  ),
                  isSpeaking: isSpeakingToken,
                  isSpoken: isSpoken,
                  isUnread: isUnread,
                  sweepDurationMs: activeTokenDurationMs,
                  showKana: showKana,
                  showRomaji: showRomaji,
                  onLongPress: () => onLongPressToken(i),
                );
              }),
            ),

            if (showChinese || onToggleNote != null) ...[
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: showChinese
                        ? Text(
                            sentence.cn,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: colorScheme.onSurfaceVariant,
                              height: 1.45,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  if (onToggleNote != null)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: '精读语法拆解',
                      onPressed: onToggleNote,
                      icon: Icon(
                        isNoteExpanded
                            ? Icons.auto_awesome_rounded
                            : Icons.auto_awesome_outlined,
                        size: 20,
                        color: isNoteExpanded
                            ? colorScheme.primary
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ],

            if (isNoteExpanded && sentence.note != null) ...[
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  sentence.note!,
                  style: const TextStyle(fontSize: 13, height: 1.5),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FluidReadingToken extends StatelessWidget {
  final ReadingToken token;
  final Key sweepKey;
  final bool isSpeaking;
  final bool isSpoken;
  final bool isUnread;
  final int sweepDurationMs;
  final bool showKana;
  final bool showRomaji;
  final VoidCallback onLongPress;

  const _FluidReadingToken({
    required this.token,
    required this.sweepKey,
    required this.isSpeaking,
    required this.isSpoken,
    required this.isUnread,
    required this.sweepDurationMs,
    required this.showKana,
    required this.showRomaji,
    required this.onLongPress,
  });

  bool get _isShortParticle {
    final pure = token.text.replaceAll(RegExp(r'[。、！？「」『』・,.!?\s]'), '');
    return !token.isKey && pure.length <= 1;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final targetScale = isSpeaking ? (_isShortParticle ? 1.04 : 1.10) : 1.0;
    final animDuration = Duration(milliseconds: isSpeaking ? 210 : 320);

    return GestureDetector(
      onLongPress: onLongPress,
      child: AnimatedOpacity(
        opacity: isUnread ? 0.56 : 1.0,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
        child: AnimatedSlide(
          offset: isSpeaking ? const Offset(0, -0.06) : Offset.zero,
          duration: animDuration,
          curve: Curves.easeOutCubic,
          child: AnimatedScale(
            scale: targetScale,
            duration: animDuration,
            curve: Curves.easeOutCubic,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showKana)
                  AnimatedDefaultTextStyle(
                    duration: animDuration,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.2,
                      fontWeight:
                          isSpeaking ? FontWeight.w700 : FontWeight.normal,
                      color: isSpeaking
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    child: Text(token.kana),
                  ),
                _buildTokenPill(colorScheme, animDuration),
                if (showRomaji)
                  AnimatedDefaultTextStyle(
                    duration: animDuration,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.25,
                      fontWeight:
                          isSpeaking ? FontWeight.w600 : FontWeight.normal,
                      color: isSpeaking
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    child: Text(token.romaji),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTokenPill(ColorScheme colorScheme, Duration animDuration) {
    final baseBg = token.isKey
        ? colorScheme.tertiaryContainer.withValues(alpha: 0.65)
        : (isSpoken
            ? colorScheme.primary.withValues(alpha: 0.06)
            : Colors.transparent);

    final textWidget = Padding(
      padding: const EdgeInsets.fromLTRB(5, 2, 5, 4),
      child: AnimatedDefaultTextStyle(
        duration: animDuration,
        style: TextStyle(
          fontSize: 18,
          height: 1.28,
          fontWeight:
              (isSpeaking || token.isKey) ? FontWeight.w700 : FontWeight.w500,
          color: isSpeaking ? colorScheme.primary : colorScheme.onSurface,
        ),
        child: Text(token.text),
      ),
    );

    return AnimatedContainer(
      duration: animDuration,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: baseBg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Stack(
        children: [
          if (isSpeaking)
            Positioned.fill(
              child: TweenAnimationBuilder<double>(
                key: sweepKey,
                tween: Tween<double>(begin: 0.0, end: 1.0),
                duration: Duration(milliseconds: sweepDurationMs),
                curve: Curves.linear,
                builder: (context, progress, _) {
                  final factor = progress.clamp(0.0, 1.0);
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Stack(
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: factor,
                            heightFactor: 1.0,
                            child: Container(
                              color:
                                  colorScheme.primary.withValues(alpha: 0.17),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 4,
                          right: 4,
                          bottom: 0,
                          height: 2.5,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: factor,
                              heightFactor: 1.0,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colorScheme.primary,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          textWidget,
        ],
      ),
    );
  }
}

class _PlayerControlButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  const _PlayerControlButton({
    required this.icon,
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final color =
        isActive ? colorScheme.primary : colorScheme.onSurfaceVariant;

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}