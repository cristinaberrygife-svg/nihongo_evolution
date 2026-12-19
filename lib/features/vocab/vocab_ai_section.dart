import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'vocab_ai_service.dart';

/// 词卡背面的 AI 例句与记忆技巧区块（自动读缓存 + 按需生成）
class VocabAiSection extends ConsumerStatefulWidget {
  final int vocabId;
  final String word;
  final String reading;
  final String meaning;
  final String? partOfSpeech;
  final String? initialExampleJp;
  final String? initialExampleCn;
  final String? initialMemoryTip;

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

  Future<void> _generate({bool forceRefresh = false}) async {
    if (_isLoading) return;
    final targetId = widget.vocabId;
    setState(() => _isLoading = true);

    try {
      final result = await ref.read(vocabAiServiceProvider).generateAndCache(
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
    } catch (_) {
      if (!mounted || widget.vocabId != targetId) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('生成失败，请稍后重试')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final exampleJp = _cached?.exampleJp ?? widget.initialExampleJp;
    final exampleCn = _cached?.exampleCn ?? widget.initialExampleCn;
    final memoryTip = _cached?.memoryTip ?? widget.initialMemoryTip;

    final hasContent = (exampleJp != null && exampleJp.isNotEmpty) ||
        (memoryTip != null && memoryTip.isNotEmpty);

    final colorScheme = Theme.of(context).colorScheme;

    if (!hasContent) {
      return SizedBox(
        width: double.infinity,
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
            Text(
              exampleJp,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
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