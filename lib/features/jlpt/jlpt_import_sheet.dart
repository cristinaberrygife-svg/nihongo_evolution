import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'jlpt_quiz_page.dart';
import 'jlpt_repository.dart';

enum _PromptPreset { standard20, quick10, listening6 }

Future<void> showJlptImportSheet(
  BuildContext context, {
  String initialLevel = 'N3',
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => JlptImportSheet(initialLevel: initialLevel),
  );
}

class JlptImportSheet extends ConsumerStatefulWidget {
  final String initialLevel;

  const JlptImportSheet({super.key, this.initialLevel = 'N3'});

  @override
  ConsumerState<JlptImportSheet> createState() => _JlptImportSheetState();
}

class _JlptImportSheetState extends ConsumerState<JlptImportSheet> {
  late String _level;
  _PromptPreset _preset = _PromptPreset.standard20;
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _rawCtrl = TextEditingController();

  bool _isImporting = false;
  String? _statusMessage;
  bool _statusOk = false;
  JlptImportResult? _lastSuccess;

  @override
  void initState() {
    super.initState();
    _level = JlptBankNotifier.levels.contains(widget.initialLevel)
        ? widget.initialLevel
        : 'N3';
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _rawCtrl.dispose();
    super.dispose();
  }

  String _buildPrompt() {
    final now = DateTime.now();
    final mm = now.month.toString().padLeft(2, '0');
    final dd = now.day.toString().padLeft(2, '0');
    final defaultTitle = _titleCtrl.text.trim().isNotEmpty
        ? _titleCtrl.text.trim()
        : 'AI套卷 $mm-$dd';

    final String planDesc;
    final int totalCount;
    switch (_preset) {
      case _PromptPreset.standard20:
        totalCount = 20;
        planDesc =
            '- vocab（文字词汇）7题：2道汉字读音/写法 + 3道上下文选词 + 2道近义替换或正确用法\n'
            '- grammar（语法）5题：4道句子文法填空 + 1道星号排序（题干含 ___ ___ ★ ___，确认仅唯一通顺语序）\n'
            '- reading（阅读）3题：每题独立 passage（140～220字自然日语通知/邮件/短评，正解做同义改写）\n'
            '- listening（听力）5题：4道课题/要点理解（audioTurns 含 4～6 句男女口语对话 + 最后 1 条 role="narrator" 日语提问，埋入先后顺序/分工/改期陷阱）+ 1道即时应答（audioTurns 1句发言）';
      case _PromptPreset.quick10:
        totalCount = 10;
        planDesc =
            '- vocab（文字词汇）3题\n'
            '- grammar（语法）3题（含1道 ★ 排序）\n'
            '- reading（阅读）1题（passage 140～200字）\n'
            '- listening（听力）3题（audioTurns 含 4～6 句男女对话 + narrator 提问）';
      case _PromptPreset.listening6:
        totalCount = 6;
        planDesc =
            '- listening（听力）6题：4道课题/要点理解（audioTurns 含 5～7 句自然男女对话 + 最后 1 条 role="narrator" 提问，埋入改期/他人分工/先后顺序陷阱）+ 2道即时应答（audioTurns 1句发言）';
    }

    return '''
你是资深日语 $_level 考纲命题专家。请生成 1 套共 $totalCount 道高质量、有真实训练价值的 $_level 模拟卷（严禁白给题），严格按以下配比：
$planDesc

硬性要求：
1. 所有题干(prompt)、短文(passage)、选项(options)、听力对话(audioTurns)必须为100%地道自然的日语，严禁出现中文提示或简体字。
2. options 固定 4 项，不要加 A:/B:/C:/D: 前缀；correctIndex 为 0～3 且均匀分布。
3. 听力同一说话人的敬简体语体必须前后一致；audioTurns 的 role 只能填 "male"、"female"、"narrator"。
4. explanation 用简洁中文直接引用日语原词说明正误与干扰项陷阱（不要只写"选A"）。
5. 只输出一个完整合法的 JSON 代码块（不要额外寒暄）：

```json
{
  "level": "$_level",
  "paperTitle": "$defaultTitle",
  "questions": [
    {
      "category": "vocab",
      "subType": "context_vocab",
      "passage": null,
      "audioTurns": null,
      "prompt": "纯日语题干",
      "options": ["选项1", "选项2", "选项3", "选项4"],
      "correctIndex": 0,
      "explanation": "简洁中文解析"
    },
    {
      "category": "listening",
      "subType": "task_comprehension",
      "passage": null,
      "audioTurns": [
        {"role": "female", "text": "..."},
        {"role": "male", "text": "..."},
        {"role": "narrator", "text": "女の人はこのあとまず何をしますか。"}
      ],
      "prompt": "女の人はこのあとまず何をしますか。",
      "options": ["选项1", "选项2", "选项3", "选项4"],
      "correctIndex": 2,
      "explanation": "简洁中文解析"
    }
  ]
}
```''';
  }

  Future<void> _copyPrompt() async {
    await Clipboard.setData(ClipboardData(text: _buildPrompt()));
    if (!mounted) return;
    setState(() {
      _statusOk = true;
      _statusMessage = '已复制 $_level 出题提示词，切到 Gemini 发送后复制回复回来粘贴即可。';
    });
  }

  Future<void> _pasteFromClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text ?? '';
      if (!mounted) return;
      if (text.trim().isEmpty) {
        setState(() {
          _statusOk = false;
          _statusMessage = '剪贴板为空，或 Safari 拦截了自动读取，请直接长按下方输入框选择「粘贴」。';
        });
        return;
      }
      setState(() {
        _rawCtrl.text = text;
        _statusOk = true;
        _statusMessage = '已粘贴 ${text.length} 个字符，点击下方「自动识别并导入」。';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _statusOk = false;
        _statusMessage = '请直接长按下方输入框，手动点「粘贴」。';
      });
    }
  }

  Future<void> _runImport() async {
    if (_isImporting) return;
    final raw = _rawCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() {
        _statusOk = false;
        _statusMessage = '请先把 Gemini 生成的回复粘贴到输入框里。';
      });
      return;
    }

    setState(() {
      _isImporting = true;
      _statusMessage = null;
      _lastSuccess = null;
    });

    final result = await ref
        .read(jlptBankProvider.notifier)
        .importFromRawText(
          raw,
          overrideLevel: _level,
          overrideTitle: _titleCtrl.text.trim(),
        );

    if (!mounted) return;
    setState(() {
      _isImporting = false;
      _statusOk = result.ok;
      _statusMessage = result.message;
      if (result.ok) {
        _lastSuccess = result;
        _rawCtrl.clear();
      }
    });
  }

  void _startImportedPaper(JlptImportResult res) {
    final questions = ref
        .read(jlptBankProvider)
        .questionsForPaper(level: res.level!, paperId: res.paperId!);
    if (questions.isEmpty) return;

    final nav = Navigator.of(context);
    nav.pop();
    nav.push(
      MaterialPageRoute(
        builder: (_) => JlptQuizPage(
          title: '${res.level} · ${res.title}',
          questions: questions,
          lockedLevel: res.level,
          lockedPaperId: res.paperId,
          mode: JlptQuizMode.paper,
          isExamMode: true,
          examDurationMinutes: (questions.length * 1.5).round().clamp(10, 90),
        ),
      ),
    );
  }

  Future<void> _backupImported() async {
    final jsonText = ref
        .read(jlptBankProvider.notifier)
        .exportLocalImportedJson();
    await Clipboard.setData(ClipboardData(text: jsonText));
    if (!mounted) return;
    setState(() {
      _statusOk = true;
      _statusMessage = '已把全部本地导入试卷备份复制到剪贴板，可粘贴到备忘录保存。';
    });
  }

  Future<void> _confirmDeletePaper(
    ({String paperId, String level, String title, int count}) paper,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dc) => AlertDialog(
        title: const Text('删除本地导入试卷？'),
        content: Text('确定删除「${paper.level} · ${paper.title}」（共 ${paper.count} 题）吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dc).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dc).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await ref
          .read(jlptBankProvider.notifier)
          .deleteImportedPaper(paper.paperId);
      if (!mounted) return;
      setState(() {
        _statusOk = true;
        _statusMessage = '已删除「${paper.level} · ${paper.title}」。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bank = ref.watch(jlptBankProvider);
    final importedPapers = bank.importedPapers;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome_rounded, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '手机一键导入试卷（Gemini）',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '复制提示词发给 Gemini → 把整段回复粘回来 → 自动识别题目与听力并保存到本机。',
              style: TextStyle(
                fontSize: 12.5,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),

            // 级别选择
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: JlptBankNotifier.levels.map((lv) {
                return ChoiceChip(
                  label: Text(lv),
                  selected: _level == lv,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _level = lv),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),

            // 题量模板选择
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: const Text('20题整卷（推荐）'),
                  selected: _preset == _PromptPreset.standard20,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      setState(() => _preset = _PromptPreset.standard20),
                ),
                ChoiceChip(
                  label: const Text('10题速练'),
                  selected: _preset == _PromptPreset.quick10,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      setState(() => _preset = _PromptPreset.quick10),
                ),
                ChoiceChip(
                  label: const Text('仅听力6题'),
                  selected: _preset == _PromptPreset.listening6,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      setState(() => _preset = _PromptPreset.listening6),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // 第一步：复制提示词
            FilledButton.tonalIcon(
              onPressed: _copyPrompt,
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: Text('1. 复制 $_level 出题提示词'),
            ),
            const SizedBox(height: 12),

            // 可选试卷名（同名分两次粘贴可自动合并成 40 题）
            TextField(
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: '试卷名称（可选，同名多次粘贴自动合并）',
                hintText: '留空自动命名，如：AI套卷 12-21',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),

            // 粘贴区域
            Row(
              children: [
                Text(
                  '粘贴 Gemini 回复（可带说明文字/代码块）',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: _pasteFromClipboard,
                  icon: const Icon(Icons.content_paste_rounded, size: 16),
                  label: const Text('粘贴'),
                ),
              ],
            ),
            TextField(
              controller: _rawCtrl,
              minLines: 4,
              maxLines: 6,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                hintText: '在这里粘贴整段 JSON 回复…',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),

            if (_statusMessage != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: _statusOk
                      ? Colors.green.withValues(alpha: 0.12)
                      : colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _statusMessage!,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: _statusOk
                            ? Colors.green.shade800
                            : colorScheme.onErrorContainer,
                      ),
                    ),
                    if (_lastSuccess != null) ...[
                      const SizedBox(height: 8),
                      FilledButton.tonalIcon(
                        onPressed: () => _startImportedPaper(_lastSuccess!),
                        icon: const Icon(Icons.play_arrow_rounded, size: 18),
                        label: const Text('立即开始这套模考'),
                      ),
                    ],
                  ],
                ),
              ),
            ],

            SizedBox(
              height: 48,
              child: FilledButton.icon(
                onPressed: _isImporting ? null : _runImport,
                icon: _isImporting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.playlist_add_check_rounded),
                label: Text(_isImporting ? '识别导入中…' : '2. 自动识别并导入'),
              ),
            ),

            if (importedPapers.isNotEmpty) ...[
              const SizedBox(height: 18),
              const Divider(height: 1),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    '已导入本地试卷（${importedPapers.length} 套）',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _backupImported,
                    child: const Text('复制备份'),
                  ),
                ],
              ),
              ...importedPapers.map(
                (p) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor: colorScheme.primaryContainer,
                    child: Text(
                      p.level,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                  title: Text(p.title),
                  subtitle: Text('共 ${p.count} 题（仅存本机，不被同步覆盖）'),
                  trailing: IconButton(
                    tooltip: '删除',
                    onPressed: () => _confirmDeletePaper(p),
                    icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}