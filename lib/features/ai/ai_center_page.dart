import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nihongo_evolution/features/ai/ai_center_service.dart';
import 'package:nihongo_evolution/features/vocab/ai_config_service.dart';

class AiCenterPage extends ConsumerStatefulWidget {
  const AiCenterPage({super.key});

  @override
  ConsumerState<AiCenterPage> createState() => _AiCenterPageState();
}

class _AiCenterPageState extends ConsumerState<AiCenterPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final FlutterTts _tts = FlutterTts();
  String _targetLevel = 'N3';
  bool _ttsReady = false;
  Map<String, String>? _jaVoice;

  static const List<String> _levels = ['N5', 'N4', 'N3', 'N2', 'N1'];

  double get _normalSpeechRate => kIsWeb ? 1.0 : 0.5;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _initTts();
  }

  Future<bool> _ensureJapaneseVoice() async {
    if (_jaVoice != null) {
      await _tts.setLanguage(_jaVoice!['locale'] ?? 'ja-JP');
      await _tts.setVoice(_jaVoice!);
      return true;
    }

    try {
      final rawVoices = await _tts.getVoices;
      if (rawVoices is List) {
        Map<String, String>? best;
        for (final item in rawVoices) {
          if (item is! Map) continue;
          final name = (item['name'] ?? '').toString();
          final locale = (item['locale'] ?? '').toString();
          if (name.isEmpty) continue;

          final lowerLocale = locale.toLowerCase();
          final lowerName = name.toLowerCase();
          final isJa =
              lowerLocale.startsWith('ja') ||
              lowerName.contains('japanese') ||
              lowerName.contains('nanami') ||
              lowerName.contains('keita');
          if (!isJa) continue;

          final candidate = {
            'name': name,
            'locale': locale.isEmpty ? 'ja-JP' : locale,
          };
          if (lowerName.contains('nanami') ||
              lowerName.contains('natural') ||
              lowerName.contains('google')) {
            best = candidate;
            break;
          }
          best ??= candidate;
        }

        if (best != null) {
          _jaVoice = best;
          await _tts.setLanguage(best['locale'] ?? 'ja-JP');
          await _tts.setVoice(best);
          return true;
        }
      }
    } catch (_) {}

    await _tts.setLanguage('ja-JP');
    return false;
  }

  Future<void> _initTts() async {
    try {
      await _tts.setLanguage('ja-JP');
      await _tts.setSpeechRate(_normalSpeechRate);
      await _tts.setPitch(1.0);
      await _ensureJapaneseVoice();
      _ttsReady = true;
    } catch (_) {
      _ttsReady = false;
    }
  }

  Future<void> _speak(String text) async {
    final cleaned = text.trim();
    if (cleaned.isEmpty) return;
    try {
      if (!_ttsReady) {
        await _initTts();
      }
      await _tts.stop();
      await _ensureJapaneseVoice();
      await _tts.setSpeechRate(_normalSpeechRate);
      await _tts.speak(cleaned);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前环境暂不支持语音朗读')));
    }
  }

  Future<void> _openAiConfigDialog() async {
    final current = ref.read(aiConfigProvider);
    final urlCtrl = TextEditingController(text: current.baseUrl);
    final keyCtrl = TextEditingController(text: current.apiKey);
    final modelCtrl = TextEditingController(text: current.model);
    var obscureKey = true;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('AI 接口配置'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '与「背词」模块共用同一套 OpenAI 兼容配置，仅保存在本地设备。',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: urlCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Base URL',
                        hintText: 'https://api.deepseek.com/v1',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: modelCtrl,
                      decoration: const InputDecoration(
                        labelText: '模型名称',
                        hintText: 'deepseek-chat',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: keyCtrl,
                      obscureText: obscureKey,
                      decoration: InputDecoration(
                        labelText: 'API Key',
                        hintText: 'sk-...',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscureKey
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () {
                            setDialogState(() => obscureKey = !obscureKey);
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () async {
                    await ref
                        .read(aiConfigProvider.notifier)
                        .save(
                          baseUrl: urlCtrl.text,
                          apiKey: keyCtrl.text,
                          model: modelCtrl.text,
                        );
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop(true);
                    }
                  },
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    );

    urlCtrl.dispose();
    keyCtrl.dispose();
    modelCtrl.dispose();

    if (saved == true && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('AI 配置已保存')));
    }
  }

  @override
  void dispose() {
    _tts.stop();
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final aiConfig = ref.watch(aiConfigProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 中心'),
        actions: [
          PopupMenuButton<String>(
            tooltip: '切换目标难度',
            initialValue: _targetLevel,
            onSelected: (level) => setState(() => _targetLevel = level),
            itemBuilder: (_) => _levels
                .map((lvl) => PopupMenuItem(value: lvl, child: Text('难度 $lvl')))
                .toList(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _targetLevel,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.arrow_drop_down_rounded,
                      size: 18,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'AI 接口设置',
            onPressed: _openAiConfigDialog,
            icon: Icon(
              aiConfig.isConfigured
                  ? Icons.tune_rounded
                  : Icons.settings_suggest_rounded,
              color: aiConfig.isConfigured ? null : colorScheme.error,
            ),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.auto_fix_high_rounded), text: '句子精析'),
            Tab(icon: Icon(Icons.forum_rounded), text: '口语陪练'),
          ],
        ),
      ),
      body: Column(
        children: [
          if (!aiConfig.isConfigured)
            MaterialBanner(
              content: const Text('尚未配置 AI API Key，配置后即可使用句子精析与口语陪练。'),
              leading: Icon(Icons.key_rounded, color: colorScheme.primary),
              actions: [
                TextButton(
                  onPressed: _openAiConfigDialog,
                  child: const Text('立即配置'),
                ),
              ],
            ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _SentenceAnalysisTab(
                  targetLevel: _targetLevel,
                  onSpeak: _speak,
                  onOpenConfig: _openAiConfigDialog,
                ),
                _RoleplayTab(
                  targetLevel: _targetLevel,
                  onSpeak: _speak,
                  onOpenConfig: _openAiConfigDialog,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Tab 1：句子精析（日语拆解 / 中译地道日语）
class _SentenceAnalysisTab extends ConsumerStatefulWidget {
  const _SentenceAnalysisTab({
    required this.targetLevel,
    required this.onSpeak,
    required this.onOpenConfig,
  });

  final String targetLevel;
  final Future<void> Function(String text) onSpeak;
  final VoidCallback onOpenConfig;

  @override
  ConsumerState<_SentenceAnalysisTab> createState() =>
      _SentenceAnalysisTabState();
}

class _SentenceAnalysisTabState extends ConsumerState<_SentenceAnalysisTab>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController _inputController = TextEditingController();
  SentenceAnalysisResult? _currentResult;
  bool _isLoading = false;
  bool _showReading = true;
  String? _errorMessage;

  static const List<String> _samples = [
    '雨が降りそうだから、傘を持って行ったほうがいいよ。',
    'お忙しいところ恐れ入りますが、ご確認のほどよろしくお願いいたします。',
    '中文求地道日语：不好意思，请问这里可以刷信用卡吗？',
  ];

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _analyze() async {
    final text = _inputController.text.trim();
    if (text.isEmpty) return;

    final config = ref.read(aiConfigProvider);
    if (!config.isConfigured) {
      widget.onOpenConfig();
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final result = await ref
          .read(aiCenterServiceProvider)
          .analyzeSentence(
            config: config,
            input: text,
            targetLevel: widget.targetLevel,
          );
      await ref.read(sentenceHistoryProvider.notifier).addResult(result);
      if (!mounted) return;
      setState(() {
        _currentResult = result;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final history = ref.watch(sentenceHistoryProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _inputController,
                  minLines: 2,
                  maxLines: 5,
                  decoration: InputDecoration(
                    hintText: '粘贴日语句子做语法/假名拆解，或输入中文获取地道日语表达…',
                    border: InputBorder.none,
                    suffixIcon: _inputController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded),
                            onPressed: () {
                              _inputController.clear();
                              setState(() {});
                            },
                          )
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: _samples
                      .map(
                        (s) => ActionChip(
                          label: Text(
                            s.length > 16 ? '${s.substring(0, 16)}…' : s,
                            style: const TextStyle(fontSize: 12),
                          ),
                          onPressed: () {
                            _inputController.text = s;
                            setState(() {});
                          },
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _isLoading ? null : _analyze,
                  icon: _isLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.auto_awesome_rounded),
                  label: Text(_isLoading ? '正在精析中…' : '开始 AI 精析'),
                ),
              ],
            ),
          ),
        ),
        if (_errorMessage != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _errorMessage!,
              style: TextStyle(color: colorScheme.onErrorContainer),
            ),
          ),
        ],
        if (_currentResult != null) ...[
          const SizedBox(height: 16),
          _buildResultCard(context, _currentResult!, colorScheme),
        ],
        if (history.isNotEmpty) ...[
          const SizedBox(height: 22),
          Row(
            children: [
              Text(
                '最近解析记录（${history.length}）',
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              TextButton(
                onPressed: () {
                  ref.read(sentenceHistoryProvider.notifier).clearAll();
                },
                child: const Text('清空'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...history.map(
            (item) => Card(
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: ListTile(
                title: Text(
                  item.japanese,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  item.translation,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  onPressed: () {
                    ref
                        .read(sentenceHistoryProvider.notifier)
                        .removeById(item.id);
                  },
                ),
                onTap: () {
                  setState(() {
                    _currentResult = item;
                    _inputController.text = item.sourceText;
                  });
                },
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildResultCard(
    BuildContext context,
    SentenceAnalysisResult result,
    ColorScheme colorScheme,
  ) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colorScheme.primary.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SelectableText(
                    result.japanese,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold, height: 1.5),
                  ),
                ),
                IconButton(
                  tooltip: '朗读',
                  onPressed: () => widget.onSpeak(result.japanese),
                  icon: Icon(
                    Icons.volume_up_rounded,
                    color: colorScheme.primary,
                  ),
                ),
                IconButton(
                  tooltip: '复制日文',
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: result.japanese),
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('已复制日语句子')));
                  },
                  icon: const Icon(Icons.copy_rounded, size: 20),
                ),
              ],
            ),
            if (result.reading.isNotEmpty) ...[
              Row(
                children: [
                  FilterChip(
                    label: const Text('假名读音', style: TextStyle(fontSize: 12)),
                    selected: _showReading,
                    onSelected: (v) => setState(() => _showReading = v),
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(width: 8),
                  Chip(
                    label: Text(
                      result.level,
                      style: const TextStyle(fontSize: 12),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              if (_showReading) ...[
                const SizedBox(height: 8),
                SelectableText(
                  result.reading,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: colorScheme.primary, height: 1.5),
                ),
              ],
            ],
            const SizedBox(height: 10),
            Text(
              result.translation,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(height: 1.5),
            ),
            if (result.nuance.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.secondaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '语感与使用场合',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSecondaryContainer,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      result.nuance,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSecondaryContainer,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (result.grammarPoints.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                '核心语法拆解',
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              ...result.grammarPoints.map(
                (g) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest.withValues(
                        alpha: 0.5,
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${g.pattern}  ·  ${g.meaning}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        if (g.explanation.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(g.explanation),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
            if (result.vocabItems.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                '重点词汇',
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: result.vocabItems
                    .map(
                      (v) => ActionChip(
                        avatar: const Icon(Icons.volume_up_rounded, size: 16),
                        label: Text(
                          '${v.word}${v.reading.isNotEmpty ? '（${v.reading}）' : ''} ${v.meaning}',
                        ),
                        onPressed: () => widget.onSpeak(v.word),
                      ),
                    )
                    .toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Tab 2：场景口语陪练（带实时润色纠错）
class _RoleplayTab extends ConsumerStatefulWidget {
  const _RoleplayTab({
    required this.targetLevel,
    required this.onSpeak,
    required this.onOpenConfig,
  });

  final String targetLevel;
  final Future<void> Function(String text) onSpeak;
  final VoidCallback onOpenConfig;

  @override
  ConsumerState<_RoleplayTab> createState() => _RoleplayTabState();
}

class _RoleplayTabState extends ConsumerState<_RoleplayTab>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  RoleplayScenario _scenario = RoleplayScenario.presets.first;
  late List<RoleplayMessage> _messages;
  bool _isSending = false;
  bool _showKana = true;
  bool _showCn = true;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _messages = [_buildOpeningMessage(_scenario)];
  }

  RoleplayMessage _buildOpeningMessage(RoleplayScenario scenario) {
    return RoleplayMessage(
      id: 'opening_${scenario.id}',
      isUser: false,
      jp: scenario.openingJp,
      kana: scenario.openingKana,
      cn: scenario.openingCn,
    );
  }

  void _selectScenario(RoleplayScenario scenario) {
    if (_isSending) return;
    setState(() {
      _scenario = scenario;
      _messages = [_buildOpeningMessage(scenario)];
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _sendMessage() async {
    final text = _msgController.text.trim();
    if (text.isEmpty || _isSending) return;

    final config = ref.read(aiConfigProvider);
    if (!config.isConfigured) {
      widget.onOpenConfig();
      return;
    }

    final historySnapshot = List<RoleplayMessage>.from(_messages);
    final userMsg = RoleplayMessage(
      id: 'u_${DateTime.now().microsecondsSinceEpoch}',
      isUser: true,
      jp: text,
    );

    _msgController.clear();
    setState(() {
      _messages.add(userMsg);
      _isSending = true;
    });
    _scrollToBottom();

    try {
      final reply = await ref
          .read(aiCenterServiceProvider)
          .replyRoleplay(
            config: config,
            scenario: _scenario,
            targetLevel: widget.targetLevel,
            history: historySnapshot,
            userMessage: text,
          );
      if (!mounted) return;
      setState(() {
        final idx = _messages.indexWhere((m) => m.id == userMsg.id);
        if (idx != -1) {
          _messages[idx] = _messages[idx].copyWith(
            feedback: reply.feedback,
            betterJp: reply.betterJp,
          );
        }
        _messages.add(
          RoleplayMessage(
            id: 'a_${DateTime.now().microsecondsSinceEpoch}',
            isUser: false,
            jp: reply.replyJp,
            kana: reply.replyKana,
            cn: reply.replyCn,
          ),
        );
        _isSending = false;
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSending = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  void dispose() {
    _msgController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        // 场景选择条
        SizedBox(
          height: 52,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            scrollDirection: Axis.horizontal,
            itemCount: RoleplayScenario.presets.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final s = RoleplayScenario.presets[index];
              final selected = s.id == _scenario.id;
              return ChoiceChip(
                label: Text(s.title),
                selected: selected,
                onSelected: (_) => _selectScenario(s),
              );
            },
          ),
        ),
        // 辅助开关栏
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              FilterChip(
                label: const Text('假名', style: TextStyle(fontSize: 12)),
                selected: _showKana,
                onSelected: (v) => setState(() => _showKana = v),
                visualDensity: VisualDensity.compact,
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('翻译', style: TextStyle(fontSize: 12)),
                selected: _showCn,
                onSelected: (v) => setState(() => _showCn = v),
                visualDensity: VisualDensity.compact,
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _isSending ? null : () => _selectScenario(_scenario),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('重开对话'),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        // 对话消息列表
        Expanded(
          child: ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.all(14),
            itemCount: _messages.length + (_isSending ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == _messages.length) {
                return Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 10),
                        Text('对方正在回复并润色你的表达…'),
                      ],
                    ),
                  ),
                );
              }
              return _buildBubble(context, _messages[index], colorScheme);
            },
          ),
        ),
        // 底部输入栏
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              border: Border(
                top: BorderSide(color: colorScheme.outlineVariant),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _msgController,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendMessage(),
                    decoration: InputDecoration(
                      hintText: '用日语回复（不会说也可直接输入中文）…',
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _isSending ? null : _sendMessage,
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBubble(
    BuildContext context,
    RoleplayMessage msg,
    ColorScheme colorScheme,
  ) {
    if (msg.isUser) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Container(
              constraints: const BoxConstraints(maxWidth: 320),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: colorScheme.primary,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                msg.jp,
                style: TextStyle(color: colorScheme.onPrimary, height: 1.4),
              ),
            ),
            if (msg.feedback.isNotEmpty || msg.betterJp.isNotEmpty) ...[
              const SizedBox(height: 6),
              Container(
                constraints: const BoxConstraints(maxWidth: 320),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colorScheme.tertiaryContainer.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (msg.betterJp.isNotEmpty)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '更地道：${msg.betterJp}',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: colorScheme.onTertiaryContainer,
                              ),
                            ),
                          ),
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            icon: Icon(
                              Icons.volume_up_rounded,
                              size: 18,
                              color: colorScheme.onTertiaryContainer,
                            ),
                            onPressed: () => widget.onSpeak(msg.betterJp),
                          ),
                        ],
                      ),
                    if (msg.feedback.isNotEmpty) ...[
                      if (msg.betterJp.isNotEmpty) const SizedBox(height: 4),
                      Text(
                        msg.feedback,
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.onTertiaryContainer,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 340),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: SelectableText(
                      msg.jp,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.45,
                      ),
                    ),
                  ),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    tooltip: '朗读',
                    onPressed: () => widget.onSpeak(msg.jp),
                    icon: Icon(
                      Icons.volume_up_rounded,
                      size: 20,
                      color: colorScheme.primary,
                    ),
                  ),
                ],
              ),
              if (_showKana && msg.kana.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  msg.kana,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colorScheme.primary,
                    height: 1.4,
                  ),
                ),
              ],
              if (_showCn && msg.cn.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  msg.cn,
                  style: TextStyle(
                    fontSize: 13,
                    color: colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
