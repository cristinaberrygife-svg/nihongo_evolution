import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'ai_reading_service.dart';
import 'jp_text_parser.dart';
import 'reading_detail_page.dart';
import 'reading_repository.dart';

class ReadingPage extends ConsumerStatefulWidget {
  const ReadingPage({super.key});

  @override
  ConsumerState<ReadingPage> createState() => _ReadingPageState();
}

class _ReadingPageState extends ConsumerState<ReadingPage> {
  ReadingContentType? _selectedType;
  String _selectedTag = '全部';
  bool _onlyBookmarks = false;
  bool _onlyRecent = false;
  final TextEditingController _searchCtrl = TextEditingController();
  String _keyword = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _openArticle(ReadingArticle article, int initialSentenceIndex) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReadingDetailPage(
          article: article,
          initialSentenceIndex: initialSentenceIndex,
        ),
      ),
    );
  }

  ReadingArticle? _pickContinueArticle(
    List<ReadingArticle> all,
    ReadingProgressState progress,
  ) {
    if (all.isEmpty) return null;

    final byId = {for (final a in all) a.id: a};
    for (final id in progress.recentArticleIds) {
      final hit = byId[id];
      if (hit != null &&
          (progress.preferredLevel == '全部' ||
              hit.level == progress.preferredLevel)) {
        return hit;
      }
    }

    if (progress.preferredLevel != '全部') {
      for (final a in all) {
        if (a.level == progress.preferredLevel) return a;
      }
    }
    return all.first;
  }

  Future<void> _showAiConfigDialog() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => const _AiConfigDialog(),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('AI 精读接口配置已保存')),
      );
    }
  }

  Future<void> _showImportTextSheet(String currentPreferredLevel) async {
    final article = await showModalBottomSheet<ReadingArticle>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ImportTextBottomSheet(
        initialLevel: currentPreferredLevel,
      ),
    );
    if (article == null || !mounted) return;

    await ref.read(readingBankProvider.notifier).addCustomArticle(article);
    if (!mounted) return;
    _openArticle(article, 0);
  }

  Future<void> _confirmDeleteCustomArticle(ReadingArticle article) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除自定义素材'),
        content: Text('确定删除「${article.title}」吗？删除后无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref
        .read(readingBankProvider.notifier)
        .removeCustomArticle(article.id);
  }

  Future<void> _showLevelPreferenceSheet(String currentLevel) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '选择精读跟读级别偏好',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                ),
                const SizedBox(height: 8),
                ...ReadingBankNotifier.levels.map((level) {
                  final selected = level == currentLevel;
                  return ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    title: Text(
                      level == '全部' ? '全部级别（N5 - N1）' : '$level 级别素材',
                      style: TextStyle(
                        fontWeight:
                            selected ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                    trailing: selected
                        ? Icon(
                            Icons.check_circle_rounded,
                            color: Theme.of(context).colorScheme.primary,
                          )
                        : null,
                    onTap: () async {
                      Navigator.of(sheetContext).pop();
                      await ref
                          .read(readingProgressProvider.notifier)
                          .setPreferredLevel(level);
                    },
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showSyncDialog(ReadingBankState bank) async {
    final urlCtrl = TextEditingController(text: bank.remoteUrl);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('跟读文本库同步设置'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前版本：${bank.version}（共 ${bank.articles.length} 篇）',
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
                    labelText: '远程文本库 JSON 地址',
                    hintText: 'https://.../reading_bank.json',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '配置后每次启动 App 会每 24 小时自动拉取新场景与播客，也可随时点击下方立即同步。',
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
                await ref.read(readingBankProvider.notifier).setRemoteUrl(url);
                if (url.isNotEmpty) {
                  await ref
                      .read(readingBankProvider.notifier)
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

  void _resetFilters() {
    _searchCtrl.clear();
    setState(() {
      _selectedType = null;
      _selectedTag = '全部';
      _onlyBookmarks = false;
      _onlyRecent = false;
      _keyword = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bank = ref.watch(readingBankProvider);
    final progress = ref.watch(readingProgressProvider);
    final aiConfig = ref.watch(aiConfigProvider);

    final continueArticle = _pickContinueArticle(bank.articles, progress);

    Set<String>? onlyIds;
    if (_onlyBookmarks && _onlyRecent) {
      onlyIds = progress.bookmarkedArticleIds
          .intersection(progress.recentArticleIds.toSet());
    } else if (_onlyBookmarks) {
      onlyIds = progress.bookmarkedArticleIds;
    } else if (_onlyRecent) {
      onlyIds = progress.recentArticleIds.toSet();
    }

    final filtered = bank.filter(
      level: progress.preferredLevel,
      contentType: _selectedType,
      tag: _selectedTag,
      keyword: _keyword,
      onlyIds: onlyIds,
    );

    if (_onlyRecent && filtered.length > 1) {
      final order = {
        for (var i = 0; i < progress.recentArticleIds.length; i++)
          progress.recentArticleIds[i]: i,
      };
      filtered.sort(
        (a, b) => (order[a.id] ?? 999).compareTo(order[b.id] ?? 999),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '精读跟读',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          TextButton.icon(
            onPressed: () =>
                _showLevelPreferenceSheet(progress.preferredLevel),
            icon: const Icon(Icons.tune_rounded, size: 18),
            label: Text(
              progress.preferredLevel == '全部'
                  ? '全部 · 偏好'
                  : '${progress.preferredLevel} · 偏好',
            ),
          ),
          IconButton(
            tooltip: aiConfig.isConfigured
                ? 'AI 精读已就绪（点击修改）'
                : '配置 AI 精读接口',
            onPressed: _showAiConfigDialog,
            icon: Icon(
              aiConfig.isConfigured
                  ? Icons.auto_awesome_rounded
                  : Icons.auto_awesome_outlined,
              color: aiConfig.isConfigured ? colorScheme.primary : null,
            ),
          ),
          IconButton(
            tooltip: '文本库同步设置',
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
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showImportTextSheet(progress.preferredLevel),
        icon: const Icon(Icons.post_add_rounded),
        label: const Text('导入文本'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 92),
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
          if (continueArticle != null) ...[
            _ContinueLearningCard(
              article: continueArticle,
              savedSentenceIndex:
                  progress.lastSentenceIndex[continueArticle.id] ?? 0,
              hasStarted:
                  progress.lastSentenceIndex.containsKey(continueArticle.id),
              onContinue: () => _openArticle(
                continueArticle,
                progress.lastSentenceIndex[continueArticle.id] ?? 0,
              ),
            ),
            const SizedBox(height: 18),
          ],
          _ContentTypeBar(
            selected: _selectedType,
            onSelected: (type) => setState(() => _selectedType = type),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _QuickToggleIcon(
                icon: _onlyBookmarks
                    ? Icons.bookmark_rounded
                    : Icons.bookmark_border_rounded,
                tooltip: '只看收藏',
                selected: _onlyBookmarks,
                onTap: () => setState(() => _onlyBookmarks = !_onlyBookmarks),
              ),
              const SizedBox(width: 8),
              _QuickToggleIcon(
                icon: Icons.history_rounded,
                tooltip: '最近学过',
                selected: _onlyRecent,
                onTap: () => setState(() => _onlyRecent = !_onlyRecent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _keyword = v),
                  decoration: InputDecoration(
                    hintText: '搜索场景、播客或话题...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    suffixIcon: _keyword.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _keyword = '');
                            },
                          ),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    filled: true,
                    fillColor: colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.45),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: ReadingBankNotifier.topicTags.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final tag = ReadingBankNotifier.topicTags[index];
                return ChoiceChip(
                  label: Text(tag),
                  selected: _selectedTag == tag,
                  onSelected: (_) => setState(() => _selectedTag = tag),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 42),
              child: Column(
                children: [
                  Icon(
                    Icons.menu_book_outlined,
                    size: 56,
                    color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '当前筛选条件下暂无素材',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: _resetFilters,
                    child: const Text('重置筛选条件'),
                  ),
                ],
              ),
            )
          else
            ...filtered.map((article) {
              final savedIndex = progress.lastSentenceIndex[article.id] ?? 0;
              final completed = progress.completedCounts[article.id] ?? 0;
              final isBookmarked =
                  progress.bookmarkedArticleIds.contains(article.id);
              final isCustom = article.id.startsWith('custom_');

              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _ArticleListCard(
                  article: article,
                  savedSentenceIndex: savedIndex,
                  hasStarted: progress.lastSentenceIndex.containsKey(article.id),
                  completedCount: completed,
                  isBookmarked: isBookmarked,
                  onTap: () => _openArticle(article, savedIndex),
                  onToggleBookmark: () => ref
                      .read(readingProgressProvider.notifier)
                      .toggleBookmarkArticle(article.id),
                  onDelete: isCustom
                      ? () => _confirmDeleteCustomArticle(article)
                      : null,
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _AiConfigDialog extends ConsumerStatefulWidget {
  const _AiConfigDialog();

  @override
  ConsumerState<_AiConfigDialog> createState() => _AiConfigDialogState();
}

class _AiConfigDialogState extends ConsumerState<_AiConfigDialog> {
  late AiProviderType _provider;
  late TextEditingController _apiKeyCtrl;
  late TextEditingController _modelCtrl;
  late TextEditingController _baseUrlCtrl;
  bool _obscureKey = true;

  @override
  void initState() {
    super.initState();
    final current = ref.read(aiConfigProvider);
    _provider = current.provider;
    _apiKeyCtrl = TextEditingController(text: current.apiKey);
    _modelCtrl = TextEditingController(text: current.effectiveModel);
    _baseUrlCtrl = TextEditingController(text: current.baseUrl);
  }

  @override
  void dispose() {
    _apiKeyCtrl.dispose();
    _modelCtrl.dispose();
    _baseUrlCtrl.dispose();
    super.dispose();
  }

  void _switchProvider(AiProviderType next) {
    if (_provider == next) return;
    final currentModel = _modelCtrl.text.trim();
    setState(() {
      _provider = next;
      if (currentModel.isEmpty ||
          currentModel == 'gemini-2.5-flash' ||
          currentModel == 'deepseek-chat') {
        _modelCtrl.text = next == AiProviderType.gemini
            ? 'gemini-2.5-flash'
            : 'deepseek-chat';
      }
    });
  }

  Future<void> _save() async {
    final nextConfig = AiConfig(
      provider: _provider,
      apiKey: _apiKeyCtrl.text.trim(),
      model: _modelCtrl.text.trim(),
      baseUrl: _baseUrlCtrl.text.trim(),
    );
    await ref.read(aiConfigProvider.notifier).saveConfig(nextConfig);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isGemini = _provider == AiProviderType.gemini;

    return AlertDialog(
      title: const Text('AI 精读解析接口设置'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '选择接口类型',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: AiProviderType.values.map((p) {
                  return ChoiceChip(
                    label: Text(p.label),
                    selected: _provider == p,
                    onSelected: (_) => _switchProvider(p),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _apiKeyCtrl,
                obscureText: _obscureKey,
                decoration: InputDecoration(
                  labelText: 'API Key',
                  hintText: isGemini ? 'AIzaSy...' : 'sk-...',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: _obscureKey ? '显示 Key' : '隐藏 Key',
                    onPressed: () =>
                        setState(() => _obscureKey = !_obscureKey),
                    icon: Icon(
                      _obscureKey
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _modelCtrl,
                decoration: InputDecoration(
                  labelText: '模型名称',
                  hintText: isGemini ? 'gemini-2.5-flash' : 'deepseek-chat',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _baseUrlCtrl,
                decoration: InputDecoration(
                  labelText: 'Base URL（选填，留空走官方地址）',
                  hintText: isGemini
                      ? 'https://generativelanguage.googleapis.com'
                      : 'https://api.deepseek.com/v1',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'API Key 仅保存在本机浏览器/设备本地存储中，用于把生肉日语自动标假名、翻译和拆解语法。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _save,
          child: const Text('保存配置'),
        ),
      ],
    );
  }
}

class _ImportTextBottomSheet extends ConsumerStatefulWidget {
  final String initialLevel;

  const _ImportTextBottomSheet({required this.initialLevel});

  @override
  ConsumerState<_ImportTextBottomSheet> createState() =>
      _ImportTextBottomSheetState();
}

class _ImportTextBottomSheetState
    extends ConsumerState<_ImportTextBottomSheet> {
  static const List<String> _levelOptions = ['N5', 'N4', 'N3', 'N2', 'N1'];

  final TextEditingController _rawCtrl = TextEditingController();
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _cnCtrl = TextEditingController();

  late String _level;
  ReadingContentType _contentType = ReadingContentType.scenario;
  bool _showOptionalFields = false;
  bool _isAnalyzing = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _level = _levelOptions.contains(widget.initialLevel)
        ? widget.initialLevel
        : 'N3';
  }

  @override
  void dispose() {
    _rawCtrl.dispose();
    _titleCtrl.dispose();
    _cnCtrl.dispose();
    super.dispose();
  }

  void _fillRawSample() {
    _titleCtrl.clear();
    _cnCtrl.clear();
    _rawCtrl.text = 'ケン：今日の午後、少し時間ある？新しくできた駅前のカフェに行ってみない？\n'
        'ユイ：いいね！あそこの抹茶ラテがすごく美味しいって評判だよね。\n'
        'ケン：じゃあ、三時に改札の前で待ち合わせしよう。楽しみにしてるね。';
    setState(() => _errorText = null);
  }

  Future<void> _openAiConfig() async {
    await showDialog<bool>(
      context: context,
      builder: (_) => const _AiConfigDialog(),
    );
  }

  void _submitLocal() {
    final raw = _rawCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _errorText = '请先粘贴一段日语原文');
      return;
    }

    final article = JpTextParser.parseToArticle(
      rawText: raw,
      title: _titleCtrl.text,
      level: _level,
      contentType: _contentType,
      chineseText: _cnCtrl.text,
    );

    if (article.sentences.isEmpty) {
      setState(() => _errorText = '未识别到可朗读的句子，请检查输入内容');
      return;
    }

    Navigator.of(context).pop(article);
  }

  Future<void> _submitWithAi() async {
    final raw = _rawCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _errorText = '请先粘贴一段日语原文');
      return;
    }

    var config = ref.read(aiConfigProvider);
    if (!config.isConfigured) {
      final saved = await showDialog<bool>(
        context: context,
        builder: (_) => const _AiConfigDialog(),
      );
      if (saved != true || !mounted) return;
      config = ref.read(aiConfigProvider);
      if (!config.isConfigured) {
        setState(() => _errorText = '未填写 API Key，可先使用「本地秒读」');
        return;
      }
    }

    setState(() {
      _isAnalyzing = true;
      _errorText = null;
    });

    try {
      final article =
          await ref.read(aiReadingServiceProvider).analyzeRawJapanese(
                config: config,
                rawText: raw,
                title: _titleCtrl.text,
                level: _level,
                contentType: _contentType,
              );
      if (!mounted) return;
      Navigator.of(context).pop(article);
    } on AiReadingException catch (e) {
      if (!mounted) return;
      setState(() {
        _isAnalyzing = false;
        _errorText = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isAnalyzing = false;
        _errorText = 'AI 解析失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final aiConfig = ref.watch(aiConfigProvider);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '导入任意日语文本跟读',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _isAnalyzing ? null : _fillRawSample,
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                    label: const Text('填入生肉示例'),
                  ),
                ],
              ),
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 6, bottom: 12),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: aiConfig.isConfigured
                      ? colorScheme.primaryContainer.withValues(alpha: 0.45)
                      : colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      aiConfig.isConfigured
                          ? Icons.auto_awesome_rounded
                          : Icons.key_outlined,
                      size: 17,
                      color: aiConfig.isConfigured
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        aiConfig.isConfigured
                            ? 'AI 已就绪：${aiConfig.effectiveModel}（自动标假名+翻译+拆解）'
                            : '配置 AI Key 后可给生肉日语自动标假名、翻译和拆解语法',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: _isAnalyzing ? null : _openAiConfig,
                      child: Text(aiConfig.isConfigured ? '修改' : '配置'),
                    ),
                  ],
                ),
              ),
              TextField(
                controller: _rawCtrl,
                enabled: !_isAnalyzing,
                minLines: 5,
                maxLines: 9,
                onChanged: (_) {
                  if (_errorText != null) {
                    setState(() => _errorText = null);
                  }
                },
                decoration: InputDecoration(
                  labelText: '日语原文 *',
                  hintText: '粘贴任意新闻、动漫台词或日语段落（支持「角色：台词」自动分声线）...',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _errorText!,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    '级别',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: _levelOptions.map((lv) {
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(lv),
                              visualDensity: VisualDensity.compact,
                              selected: _level == lv,
                              onSelected: _isAnalyzing
                                  ? null
                                  : (_) => setState(() => _level = lv),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    '题材',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: ReadingContentType.values.map((t) {
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(t.label),
                              visualDensity: VisualDensity.compact,
                              selected: _contentType == t,
                              onSelected: _isAnalyzing
                                  ? null
                                  : (_) => setState(() => _contentType = t),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _isAnalyzing
                      ? null
                      : () => setState(
                            () => _showOptionalFields = !_showOptionalFields,
                          ),
                  icon: Icon(
                    _showOptionalFields
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                  ),
                  label: Text(
                    _showOptionalFields ? '收起标题与手动翻译（选填）' : '自定义标题或手动翻译（选填）',
                  ),
                ),
              ),
              if (_showOptionalFields) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _titleCtrl,
                  enabled: !_isAnalyzing,
                  decoration: InputDecoration(
                    labelText: '素材标题（留空由 AI 或首句自动生成）',
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _cnCtrl,
                  enabled: !_isAnalyzing,
                  minLines: 2,
                  maxLines: 5,
                  decoration: InputDecoration(
                    labelText: '手动中文翻译（仅「本地秒读」时使用）',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
              if (_isAnalyzing) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'AI 正在逐句标假名、翻译与拆解语法，约需 3～10 秒...',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        onPressed: _isAnalyzing ? null : _submitLocal,
                        icon: const Icon(Icons.flash_on_rounded, size: 18),
                        label: const Text('本地秒读'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 48,
                      child: FilledButton.icon(
                        onPressed: _isAnalyzing ? null : _submitWithAi,
                        icon: _isAnalyzing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.auto_awesome_rounded, size: 18),
                        label: Text(_isAnalyzing ? 'AI 解析中...' : 'AI 精读解析'),
                      ),
                    ),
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

class _ContinueLearningCard extends StatelessWidget {
  final ReadingArticle article;
  final int savedSentenceIndex;
  final bool hasStarted;
  final VoidCallback onContinue;

  const _ContinueLearningCard({
    required this.article,
    required this.savedSentenceIndex,
    required this.hasStarted,
    required this.onContinue,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final total = article.sentences.length;
    final displaySentence =
        total == 0 ? 0 : (savedSentenceIndex + 1).clamp(1, total);
    final ratio = total == 0 ? 0.0 : displaySentence / total;

    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ArticleCoverThumb(article: article, width: 86, height: 112),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        article.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${article.levelBadge}  ·  $total 句  ·  ${article.durationSeconds}秒',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        article.summary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '第 $displaySentence / $total 句',
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: ratio,
                          minHeight: 5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                onPressed: onContinue,
                icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                label: Text(hasStarted ? '继续学习' : '开始跟读'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArticleListCard extends StatelessWidget {
  final ReadingArticle article;
  final int savedSentenceIndex;
  final bool hasStarted;
  final int completedCount;
  final bool isBookmarked;
  final VoidCallback onTap;
  final VoidCallback onToggleBookmark;
  final VoidCallback? onDelete;

  const _ArticleListCard({
    required this.article,
    required this.savedSentenceIndex,
    required this.hasStarted,
    required this.completedCount,
    required this.isBookmarked,
    required this.onTap,
    required this.onToggleBookmark,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final total = article.sentences.length;

    return Card(
      elevation: 0,
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ArticleCoverThumb(article: article, width: 78, height: 92),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            article.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              height: 1.3,
                            ),
                          ),
                        ),
                        if (onDelete != null)
                          IconButton(
                            tooltip: '删除自定义素材',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            onPressed: onDelete,
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 19,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          onPressed: onToggleBookmark,
                          icon: Icon(
                            isBookmarked
                                ? Icons.bookmark_rounded
                                : Icons.bookmark_border_rounded,
                            size: 20,
                            color: isBookmarked
                                ? colorScheme.primary
                                : colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      article.summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${article.levelBadge} · $total 句 · ${article.durationSeconds}秒',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (completedCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.green.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '已完成 $completedCount 次',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.green.shade800,
                              ),
                            ),
                          )
                        else if (hasStarted)
                          Text(
                            '学至第 ${savedSentenceIndex + 1} 句',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.primary,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ArticleCoverThumb extends StatelessWidget {
  final ReadingArticle article;
  final double width;
  final double height;

  const _ArticleCoverThumb({
    required this.article,
    required this.width,
    required this.height,
  });

  IconData get _typeIcon {
    switch (article.contentType) {
      case ReadingContentType.scenario:
        return Icons.chat_bubble_outline_rounded;
      case ReadingContentType.podcast:
        return Icons.podcasts_rounded;
      case ReadingContentType.lecture:
        return Icons.school_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final baseColor = Color(article.accentColorValue);
    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            baseColor,
            baseColor.withValues(alpha: 0.72),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              article.level,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          Center(
            child: Icon(
              _typeIcon,
              color: Colors.white.withValues(alpha: 0.92),
              size: 26,
            ),
          ),
          Text(
            article.contentType.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ContentTypeBar extends StatelessWidget {
  final ReadingContentType? selected;
  final ValueChanged<ReadingContentType?> onSelected;

  const _ContentTypeBar({
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final items = <(ReadingContentType?, String)>[
      (null, '全部'),
      (ReadingContentType.scenario, '场景'),
      (ReadingContentType.podcast, '播客'),
      (ReadingContentType.lecture, '讲座'),
    ];

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: items.map((item) {
          final isSelected = selected == item.$1;
          return Expanded(
            child: GestureDetector(
              onTap: () => onSelected(item.$1),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: isSelected ? colorScheme.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  item.$2,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight:
                        isSelected ? FontWeight.bold : FontWeight.w500,
                    color: isSelected
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _QuickToggleIcon extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  const _QuickToggleIcon({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: selected
                ? colorScheme.primaryContainer
                : colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            icon,
            size: 20,
            color: selected
                ? colorScheme.primary
                : colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}