import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'jp_text_parser.dart';
import 'reading_repository.dart';

enum AiProviderType {
  gemini('Gemini 官方接口'),
  openaiCompatible('OpenAI 兼容接口（DeepSeek / 中转）');

  final String label;
  const AiProviderType(this.label);

  static AiProviderType fromKey(String key) {
    return AiProviderType.values.firstWhere(
      (e) => e.name == key,
      orElse: () => AiProviderType.gemini,
    );
  }
}

class AiConfig {
  final AiProviderType provider;
  final String apiKey;
  final String baseUrl;
  final String model;

  const AiConfig({
    this.provider = AiProviderType.gemini,
    this.apiKey = '',
    this.baseUrl = '',
    this.model = 'gemini-2.5-flash',
  });

  bool get isConfigured => apiKey.trim().isNotEmpty;

  String get effectiveModel {
    final m = model.trim();
    if (m.isNotEmpty) return m;
    return provider == AiProviderType.gemini
        ? 'gemini-2.5-flash'
        : 'deepseek-chat';
  }

  String get effectiveBaseUrl {
    final u = baseUrl.trim();
    if (u.isNotEmpty) {
      return u.endsWith('/') ? u.substring(0, u.length - 1) : u;
    }
    return provider == AiProviderType.gemini
        ? 'https://generativelanguage.googleapis.com'
        : 'https://api.deepseek.com/v1';
  }

  AiConfig copyWith({
    AiProviderType? provider,
    String? apiKey,
    String? baseUrl,
    String? model,
  }) {
    return AiConfig(
      provider: provider ?? this.provider,
      apiKey: apiKey ?? this.apiKey,
      baseUrl: baseUrl ?? this.baseUrl,
      model: model ?? this.model,
    );
  }
}

class AiConfigNotifier extends Notifier<AiConfig> {
  static const String _keyProvider = 'reading_ai_provider_v1';
  static const String _keyApiKey = 'reading_ai_api_key_v1';
  static const String _keyBaseUrl = 'reading_ai_base_url_v1';
  static const String _keyModel = 'reading_ai_model_v1';

  @override
  AiConfig build() {
    _load();
    return const AiConfig();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final provider = AiProviderType.fromKey(
      prefs.getString(_keyProvider) ?? AiProviderType.gemini.name,
    );
    final apiKey = prefs.getString(_keyApiKey) ?? '';
    final baseUrl = prefs.getString(_keyBaseUrl) ?? '';
    final model = prefs.getString(_keyModel) ??
        (provider == AiProviderType.gemini
            ? 'gemini-2.5-flash'
            : 'deepseek-chat');

    state = AiConfig(
      provider: provider,
      apiKey: apiKey,
      baseUrl: baseUrl,
      model: model,
    );
  }

  Future<void> saveConfig(AiConfig next) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyProvider, next.provider.name);
    await prefs.setString(_keyApiKey, next.apiKey.trim());
    await prefs.setString(_keyBaseUrl, next.baseUrl.trim());
    await prefs.setString(_keyModel, next.model.trim());
    state = next;
  }
}

final aiConfigProvider = NotifierProvider<AiConfigNotifier, AiConfig>(
  AiConfigNotifier.new,
);

final aiReadingServiceProvider = Provider<AiReadingService>((ref) {
  return const AiReadingService();
});

class AiReadingException implements Exception {
  final String message;
  const AiReadingException(this.message);

  @override
  String toString() => message;
}

class _DraftToken {
  String text;
  String kana;
  String romaji;
  bool isKey;

  _DraftToken({
    required this.text,
    required this.kana,
    required this.romaji,
    required this.isKey,
  });
}

class _DraftSentence {
  final String speaker;
  final List<_DraftToken> tokens;
  final String cn;
  final String? note;
  final List<int> blankIndices;

  const _DraftSentence({
    required this.speaker,
    required this.tokens,
    required this.cn,
    required this.note,
    required this.blankIndices,
  });

  String get jp => tokens.map((t) => t.text).join();
}

class _MissingKanaRef {
  final int sentenceIndex;
  final int tokenIndex;
  final String text;
  final String sentenceText;

  const _MissingKanaRef({
    required this.sentenceIndex,
    required this.tokenIndex,
    required this.text,
    required this.sentenceText,
  });
}

/// 调用大模型将任意生肉日语转换为带完整汉字注音、罗马音、中文翻译与语法精解的跟读素材
class AiReadingService {
  const AiReadingService();

  static final RegExp _kanjiRegex = RegExp(
    r'[\u3400-\u4DBF\u4E00-\u9FFF々ヶ〆〇]',
  );
  static final RegExp _jpCharRegex = RegExp(
    r'[\u3040-\u309F\u30A0-\u30FF\u3400-\u4DBF\u4E00-\u9FFF々ヶ〆〇]',
  );

  Future<ReadingArticle> analyzeRawJapanese({
    required AiConfig config,
    required String rawText,
    String? title,
    String level = 'N3',
    ReadingContentType contentType = ReadingContentType.scenario,
  }) async {
    final cleanedRaw = rawText.trim();
    if (cleanedRaw.isEmpty) {
      throw const AiReadingException('请先粘贴需要解析的日语原文');
    }
    if (!config.isConfigured) {
      throw const AiReadingException('请先配置 AI 接口的 API Key');
    }

    final prompt = _buildPrompt(
      rawText: cleanedRaw,
      title: title,
      level: level,
    );

    final responseText = await _requestModel(config: config, prompt: prompt);
    final jsonMap = _decodeJsonMap(responseText);

    return _buildArticleFromAiJson(
      config: config,
      jsonMap: jsonMap,
      fallbackTitle: title,
      level: level,
      contentType: contentType,
    );
  }

  Future<String> _requestModel({
    required AiConfig config,
    required String prompt,
  }) {
    return config.provider == AiProviderType.gemini
        ? _callGemini(config: config, prompt: prompt)
        : _callOpenAiCompatible(config: config, prompt: prompt);
  }

  String _buildPrompt({
    required String rawText,
    required String? title,
    required String level,
  }) {
    final titleHint = (title ?? '').trim().isEmpty
        ? '（请根据内容自动起一个简洁中文标题）'
        : title!.trim();

    return '''
你是一名专业的日语精读与影子跟读教材编辑。请将用户提供的日语原文拆分为逐句、逐词块的精读 JSON，严格只输出合法 JSON 对象，不要包含任何额外解释或 Markdown 标记。

目标级别参考：$level
标题参考：$titleHint

输出 JSON 结构必须严格符合：
{
  "title": "简洁中文标题（15字以内）",
  "summary": "一句简洁中文简介（40字以内）",
  "sentences": [
    {
      "speaker": "角色名（原文有对话角色则保留，如 田中 / ミナ / 先生；无角色时填 朗读）",
      "cn": "自然流畅的中文翻译",
      "note": "精炼的语法/词汇/语感拆解（1～2句话，中文说明）",
      "blankIndices": [0, 2],
      "tokens": [
        {
          "text": "忙しくて、",
          "kana": "いそがしくて、",
          "romaji": "isogashikute,",
          "isKey": true
        }
      ]
    }
  ]
}

强制校验规则（必须全部遵守）：
1. 必须忠实保留原文全部日语内容，不要遗漏或改写句子，长段按自然句号/感叹号/问号分句。
2. 每个词块长度适中（1～6字），标点并入前一个词块，拼接所有 token.text 必须还原原句。
3. 【最重要】凡是 text 中包含哪怕一个汉字（包括纯汉字词如「仕事」「十分」「紅葉」、单字汉字如「日」「人」、以及汉字加送假名如「忙しくて」「取れない」「遅れています」「暖かい」），kana 字段必须填写该整个词块的完整纯平假名读音，绝对禁止留空，也绝对禁止在 kana 中残留任何汉字！
4. 纯平假名/纯片假名词块的 kana 可留空字符串，但所有词块（含汉字词和纯假名词）都必须在 romaji 字段填写准确的平文式罗马音（仅限英文字母与标点，严禁出现汉字或假名）。
5. 汉字读音必须结合语境准确标注（如「十分だけ」标 じゅっぷんだけ，「紅葉」标 こうよう，「暖かい」标 あたたかい）。
6. 每句标记 1～3 个核心实词 isKey 为 true，并在 blankIndices 中给出 1～2 个适合听音填空的核心词块下标（从 0 开始）。

待解析日语原文：
$rawText
''';
  }

  Future<String> _callGemini({
    required AiConfig config,
    required String prompt,
  }) async {
    final uri = Uri.parse(
      '${config.effectiveBaseUrl}/v1beta/models/${config.effectiveModel}:generateContent'
      '?key=${Uri.encodeQueryComponent(config.apiKey.trim())}',
    );

    final http.Response response;
    try {
      response = await http
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {
                  'parts': [
                    {'text': prompt},
                  ],
                },
              ],
              'generationConfig': {
                'temperature': 0.15,
                'responseMimeType': 'application/json',
              },
            }),
          )
          .timeout(const Duration(seconds: 60));
    } catch (e) {
      throw AiReadingException('网络请求失败，请检查网络或代理设置：$e');
    }

    if (response.statusCode != 200) {
      throw AiReadingException(
        'Gemini 请求失败（HTTP ${response.statusCode}）：${_extractErrorSnippet(response.bodyBytes)}',
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const AiReadingException('Gemini 返回格式异常');
    }
    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      throw const AiReadingException('Gemini 未返回有效内容，请检查文本或 Key 配额');
    }
    final content = candidates.first['content'];
    final parts = content is Map ? content['parts'] : null;
    if (parts is! List || parts.isEmpty) {
      throw const AiReadingException('Gemini 返回缺少文本节点');
    }
    final text = (parts.first['text'] ?? '').toString().trim();
    if (text.isEmpty) {
      throw const AiReadingException('Gemini 返回内容为空');
    }
    return text;
  }

  Future<String> _callOpenAiCompatible({
    required AiConfig config,
    required String prompt,
  }) async {
    final base = config.effectiveBaseUrl;
    final endpoint = base.endsWith('/chat/completions')
        ? base
        : '$base/chat/completions';

    final http.Response response;
    try {
      response = await http
          .post(
            Uri.parse(endpoint),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${config.apiKey.trim()}',
            },
            body: jsonEncode({
              'model': config.effectiveModel,
              'temperature': 0.15,
              'response_format': {'type': 'json_object'},
              'messages': [
                {
                  'role': 'system',
                  'content': '你是专业的日语精读教材解析助手，必须为每个含汉字的词块准确标注纯平假名读音和罗马音，只输出合法 JSON 对象。',
                },
                {
                  'role': 'user',
                  'content': prompt,
                },
              ],
            }),
          )
          .timeout(const Duration(seconds: 60));
    } catch (e) {
      throw AiReadingException('网络请求失败，请检查 Base URL 或网络设置：$e');
    }

    if (response.statusCode != 200) {
      throw AiReadingException(
        'AI 接口请求失败（HTTP ${response.statusCode}）：${_extractErrorSnippet(response.bodyBytes)}',
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const AiReadingException('AI 接口返回格式异常');
    }
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) {
      throw const AiReadingException('AI 接口未返回有效选项');
    }
    final message = choices.first['message'];
    final content = (message is Map ? message['content'] : '') ?? '';
    final text = content.toString().trim();
    if (text.isEmpty) {
      throw const AiReadingException('AI 返回内容为空');
    }
    return text;
  }

  String _extractErrorSnippet(List<int> bodyBytes) {
    try {
      final raw = utf8.decode(bodyBytes).trim();
      if (raw.length <= 140) return raw;
      return '${raw.substring(0, 140)}...';
    } catch (_) {
      return '无法读取错误详情';
    }
  }

  Map<String, dynamic> _decodeJsonMap(String raw) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      final firstNewline = text.indexOf('\n');
      if (firstNewline != -1) {
        text = text.substring(firstNewline + 1);
      }
      if (text.endsWith('```')) {
        text = text.substring(0, text.length - 3);
      }
      text = text.trim();
    }

    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start != -1 && end > start) {
      text = text.substring(start, end + 1);
    }

    try {
      final parsed = jsonDecode(text);
      if (parsed is Map<String, dynamic>) {
        return parsed;
      }
    } catch (_) {}

    throw const AiReadingException('AI 输出未能解析为标准 JSON，请重试一次');
  }

  /// 二次自检补全：把遗漏假名（或假名中混入汉字）的词块一次性补齐
  Future<void> _repairMissingKana({
    required AiConfig config,
    required List<_DraftSentence> drafts,
  }) async {
    final missing = <_MissingKanaRef>[];

    for (var sIdx = 0; sIdx < drafts.length; sIdx++) {
      final sentence = drafts[sIdx];
      final sentenceText = sentence.jp;
      for (var tIdx = 0; tIdx < sentence.tokens.length; tIdx++) {
        final tk = sentence.tokens[tIdx];
        final hasKanji = _kanjiRegex.hasMatch(tk.text);
        final invalidKana = tk.kana.isEmpty || _kanjiRegex.hasMatch(tk.kana);
        if (hasKanji && invalidKana) {
          missing.add(
            _MissingKanaRef(
              sentenceIndex: sIdx,
              tokenIndex: tIdx,
              text: tk.text,
              sentenceText: sentenceText,
            ),
          );
        }
      }
    }

    if (missing.isEmpty) return;

    final lines = StringBuffer();
    for (var i = 0; i < missing.length; i++) {
      final item = missing[i];
      lines.writeln('$i: 词块「${item.text}」（语境句：${item.sentenceText}）');
    }

    final repairPrompt = '''
请为以下遗漏注音的日语词块补全完整纯平假名读音（包含词块里的送假名与标点，严禁出现任何汉字）。
严格只输出 JSON 对象，格式为 {"0": "平假名读音", "1": "平假名读音"}：

$lines
''';

    try {
      final reply = await _requestModel(config: config, prompt: repairPrompt);
      final map = _decodeJsonMap(reply);

      for (var i = 0; i < missing.length; i++) {
        final rawReading = map['$i'];
        if (rawReading == null) continue;
        final reading = rawReading.toString().trim();
        if (reading.isEmpty || _kanjiRegex.hasMatch(reading)) continue;

        final ref = missing[i];
        final target = drafts[ref.sentenceIndex].tokens[ref.tokenIndex];
        target.kana = reading;
        target.romaji = JpTextParser.kanaToRomaji(reading);
      }
    } catch (_) {
      // 补全请求失败时不中断主流程，保留已解析部分
    }
  }

  Future<ReadingArticle> _buildArticleFromAiJson({
    required AiConfig config,
    required Map<String, dynamic> jsonMap,
    required String? fallbackTitle,
    required String level,
    required ReadingContentType contentType,
  }) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final articleId = 'custom_ai_$nowMs';

    final rawSentences = jsonMap['sentences'];
    if (rawSentences is! List || rawSentences.isEmpty) {
      throw const AiReadingException('AI 返回中缺少有效句子列表，请重试');
    }

    final drafts = <_DraftSentence>[];
    for (var i = 0; i < rawSentences.length; i++) {
      final item = rawSentences[i];
      if (item is! Map) continue;

      final rawTokens = item['tokens'];
      if (rawTokens is! List || rawTokens.isEmpty) continue;

      final tokens = <_DraftToken>[];
      for (final tk in rawTokens) {
        if (tk is! Map) continue;
        final text = (tk['text'] ?? '').toString();
        if (text.trim().isEmpty) continue;

        final hasKanji = _kanjiRegex.hasMatch(text);
        final rawKana = (tk['kana'] ?? '').toString().trim();
        // 含汉字词块若 AI 误把汉字原样填进 kana，则先置空交给自检补全
        final kana = hasKanji
            ? (_kanjiRegex.hasMatch(rawKana) ? '' : rawKana)
            : '';
        final rawRomaji = (tk['romaji'] ?? '').toString().trim();
        final romaji =
            _jpCharRegex.hasMatch(rawRomaji) ? '' : rawRomaji;
        final isKey = tk['isKey'] == true;

        tokens.add(
          _DraftToken(
            text: text,
            kana: kana,
            romaji: romaji,
            isKey: isKey,
          ),
        );
      }
      if (tokens.isEmpty) continue;

      final rawBlanks = item['blankIndices'];
      final validBlanks = <int>[];
      if (rawBlanks is List) {
        for (final b in rawBlanks) {
          final idx = b is int ? b : int.tryParse(b.toString());
          if (idx != null &&
              idx >= 0 &&
              idx < tokens.length &&
              !validBlanks.contains(idx)) {
            validBlanks.add(idx);
          }
        }
      }
      if (validBlanks.isEmpty) {
        for (var tIdx = 0; tIdx < tokens.length; tIdx++) {
          if (tokens[tIdx].isKey) {
            validBlanks.add(tIdx);
            if (validBlanks.length >= 2) break;
          }
        }
      }

      final speaker = (item['speaker'] ?? '').toString().trim();
      final cn = (item['cn'] ?? '').toString().trim();
      final note = (item['note'] ?? '').toString().trim();

      drafts.add(
        _DraftSentence(
          speaker: speaker.isEmpty ? '朗读' : speaker,
          tokens: tokens,
          cn: cn,
          note: note.isEmpty ? null : note,
          blankIndices: validBlanks,
        ),
      );
    }

    if (drafts.isEmpty) {
      throw const AiReadingException('未能从 AI 结果中提取出可跟读的句子');
    }

    // 对漏标汉字自动发起二次补全
    await _repairMissingKana(config: config, drafts: drafts);

    // 统一校准每个词块的罗马音，确保所有词块都有干净的罗马音
    final sentences = <ReadingSentence>[];
    for (var sIdx = 0; sIdx < drafts.length; sIdx++) {
      final d = drafts[sIdx];
      final finalTokens = d.tokens.map((tk) {
        var finalRomaji = tk.romaji.trim();
        if (finalRomaji.isEmpty || _jpCharRegex.hasMatch(finalRomaji)) {
          if (tk.kana.isNotEmpty && !_kanjiRegex.hasMatch(tk.kana)) {
            finalRomaji = JpTextParser.kanaToRomaji(tk.kana);
          } else if (!_kanjiRegex.hasMatch(tk.text)) {
            finalRomaji = JpTextParser.kanaToRomaji(tk.text);
          }
        }
        return ReadingToken(
          text: tk.text,
          kana: tk.kana,
          romaji: finalRomaji,
          isKey: tk.isKey,
        );
      }).toList();

      sentences.add(
        ReadingSentence(
          id: '${articleId}_s${sIdx + 1}',
          speaker: d.speaker,
          tokens: finalTokens,
          cn: d.cn,
          note: d.note,
          blankIndices: d.blankIndices,
        ),
      );
    }

    final userTitle = (fallbackTitle ?? '').trim();
    final aiTitle = (jsonMap['title'] ?? '').toString().trim();
    final resolvedTitle = userTitle.isNotEmpty
        ? userTitle
        : (aiTitle.isNotEmpty
            ? aiTitle
            : sentences.first.jp.substring(
                0,
                sentences.first.jp.length > 18 ? 18 : sentences.first.jp.length,
              ));

    final aiSummary = (jsonMap['summary'] ?? '').toString().trim();
    final fallbackSummary = sentences.take(2).map((s) => s.jp).join(' ');
    final resolvedSummary = aiSummary.isNotEmpty
        ? aiSummary
        : (fallbackSummary.length > 60
            ? '${fallbackSummary.substring(0, 60)}...'
            : fallbackSummary);

    final totalChars = sentences.fold<int>(0, (sum, s) => sum + s.jp.length);
    final durationSeconds = (totalChars * 0.24).round().clamp(15, 600);

    return ReadingArticle(
      id: articleId,
      level: level,
      subLevel: 'AI精读',
      contentType: contentType,
      tags: const ['自定义'],
      title: resolvedTitle,
      summary: resolvedSummary,
      durationSeconds: durationSeconds,
      accentColorValue: 0xFF7C3AED,
      sentences: sentences,
    );
  }
}