import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nihongo_evolution/core/services/tts_service.dart';
import 'package:nihongo_evolution/widgets/interactive_example_text.dart';

import 'ai_config_service.dart';
import 'vocab_ai_service.dart';
import 'vocab_model.dart';

/// 词卡背面的 AI 例句与记忆技巧区块（自动读缓存 + 按需生成 + 接口配置弹窗）
class VocabAiSection extends ConsumerStatefulWidget {
  final int vocabId;
  final String word;
  final String reading;
  final String meaning;
  final String? partOfSpeech;
  final String? initialExampleJp;
  final String? initialExampleCn;
  final String? initialMemoryTip;
  final List<ExampleToken> initialExampleTokens;

  const VocabAiSection({
    super.key,
    required this.vocabId,
    required this.word,
    required this.reading,
    required this.meaning,
    this.partOfSpeech,
    this.initialExampleJp,
    this.initialExampleCn,
    this.initialMemoryTip,
    this.initialExampleTokens = const [],
  });

  @override
  ConsumerState<VocabAiSection> createState() => _VocabAiSectionState();
}

class _VocabAiSectionState extends ConsumerState<VocabAiSection> {
  VocabAiContent? _cached;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _loadCache();
  }

  @override
  void didUpdateWidget(covariant VocabAiSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.vocabId != widget.vocabId) {
      _cached = null;
      _isLoading = false;
      _loadCache();
    }
  }

  Future<void> _loadCache() async {
    final targetId = widget.vocabId;
    final cached = await ref.read(vocabAiServiceProvider).getCached(targetId);
    if (!mounted || widget.vocabId != targetId) return;
    setState(() {
      _cached = cached;
    });
  }

  Future<bool> _showConfigDialog() async {
    final current = ref.read(aiConfigProvider);
    final urlCtrl = TextEditingController(text: current.baseUrl);
    final keyCtrl = TextEditingController(text: current.apiKey);
    final modelCtrl = TextEditingController(text: current.model);

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('配置 AI 接口'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'Base URL (OpenAI 兼容)',
                  hintText: 'https://api.deepseek.com/v1',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: apiKeyController(keyCtrl),
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'API Key',
                  hintText: 'sk-...',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: modelCtrl,
                decoration: const InputDecoration(
                  labelText: '模型名称',
                  hintText: 'deepseek-chat',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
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
              if (ctx.mounted) {
                Navigator.of(ctx).pop(true);
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );

    urlCtrl.dispose();
    keyCtrl.dispose();
    modelCtrl.dispose();
    return saved == true;
  }

  TextEditingController apiKeyController(TextEditingController ctrl) => ctrl;

  Future<void> _generate({bool forceRefresh = false}) async {
    if (_isLoading) return;

    if (!ref.read(aiConfigProvider).isConfigured) {
      final saved = await _showConfigDialog();
      if (!saved || !ref.read(aiConfigProvider).isConfigured) return;
    }

    final targetId = widget.vocabId;
    setState(() => _isLoading = true);

    try {
      final result = await ref
          .read(vocabAiServiceProvider)
          .generateAndCache(
            vocabId: widget.vocabId,
            word: widget.word,
            reading: widget.reading,
            meaning: widget.meaning,
            partOfSpeech: widget.partOfSpeech,
            forceRefresh: forceRefresh,
          );
      if (!mounted || widget.vocabId != targetId) return;
      setState(() {
        _cached = result;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || widget.vocabId != targetId) return;
      setState(() => _isLoading = false);
      final msg = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('生成失败：$msg')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final exampleJp = _cached?.exampleJp ?? widget.initialExampleJp;
    final exampleCn = _cached?.exampleCn ?? widget.initialExampleCn;
    final memoryTip = _cached?.memoryTip ?? widget.initialMemoryTip;

    final hasContent =
        (exampleJp != null && exampleJp.isNotEmpty) ||
        (memoryTip != null && memoryTip.isNotEmpty);

    final colorScheme = Theme.of(context).colorScheme;

    if (!hasContent) {
      return Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _isLoading ? null : () => _generate(),
              icon: _isLoading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_awesome, size: 18),
              label: Text(_isLoading ? '正在生成例句与助记...' : 'AI 生成例句与记忆技巧'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            onPressed: _isLoading ? null : _showConfigDialog,
            icon: const Icon(Icons.settings_outlined),
            tooltip: '配置 AI 接口',
          ),
        ],
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, size: 16, color: colorScheme.primary),
              const SizedBox(width: 6),
              Text(
                'AI 例句与助记',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.primary,
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: _isLoading ? null : _showConfigDialog,
                icon: const Icon(Icons.settings_outlined, size: 17),
                tooltip: '配置 AI 接口',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              ),
              TextButton.icon(
                onPressed: _isLoading
                    ? null
                    : () => _generate(forceRefresh: true),
                icon: _isLoading
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 15),
                label: const Text('重新生成', style: TextStyle(fontSize: 12)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
          if (exampleJp != null && exampleJp.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: InteractiveExampleText(
                    fallbackText: exampleJp,
                    tokens: _cached != null
                        ? const []
                        : widget.initialExampleTokens,
                    fontSize: 15,
                    onSpeak: (w) => ref.read(ttsServiceProvider).speak(w),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: '朗读例句',
                  onPressed: () =>
                      ref.read(ttsServiceProvider).speak(exampleJp),
                  icon: Icon(
                    Icons.volume_up_rounded,
                    size: 20,
                    color: colorScheme.primary,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                ),
              ],
            ),
            if (exampleCn != null && exampleCn.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                exampleCn,
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
          if (memoryTip != null && memoryTip.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              memoryTip,
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
