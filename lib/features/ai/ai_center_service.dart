import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nihongo_evolution/features/vocab/ai_config_service.dart';

class AiCenterException implements Exception {
  const AiCenterException(this.message);
  final String message;

  @override
  String toString() => message;
}

class SentenceGrammarPoint {
  const SentenceGrammarPoint({
    required this.pattern,
    required this.meaning,
    required this.explanation,
  });

  final String pattern;
  final String meaning;
  final String explanation;

  Map<String, dynamic> toJson() => {
    'pattern': pattern,
    'meaning': meaning,
    'explanation': explanation,
  };

  factory SentenceGrammarPoint.fromJson(Map<String, dynamic> json) =>
      SentenceGrammarPoint(
        pattern: (json['pattern'] ?? '').toString().trim(),
        meaning: (json['meaning'] ?? '').toString().trim(),
        explanation: (json['explanation'] ?? '').toString().trim(),
      );
}

class SentenceVocabItem {
  const SentenceVocabItem({
    required this.word,
    required this.reading,
    required this.meaning,
    required this.pos,
  });

  final String word;
  final String reading;
  final String meaning;
  final String pos;

  Map<String, dynamic> toJson() => {
    'word': word,
    'reading': reading,
    'meaning': meaning,
    'pos': pos,
  };

  factory SentenceVocabItem.fromJson(Map<String, dynamic> json) =>
      SentenceVocabItem(
        word: (json['word'] ?? '').toString().trim(),
        reading: (json['reading'] ?? '').toString().trim(),
        meaning: (json['meaning'] ?? '').toString().trim(),
        pos: (json['pos'] ?? '').toString().trim(),
      );
}

class SentenceAnalysisResult {
  const SentenceAnalysisResult({
    required this.id,
    required this.sourceText,
    required this.japanese,
    required this.reading,
    required this.translation,
    required this.nuance,
    required this.level,
    required this.grammarPoints,
    required this.vocabItems,
    required this.createdAtIso,
  });

  final String id;
  final String sourceText;
  final String japanese;
  final String reading;
  final String translation;
  final String nuance;
  final String level;
  final List<SentenceGrammarPoint> grammarPoints;
  final List<SentenceVocabItem> vocabItems;
  final String createdAtIso;

  Map<String, dynamic> toJson() => {
    'id': id,
    'sourceText': sourceText,
    'japanese': japanese,
    'reading': reading,
    'translation': translation,
    'nuance': nuance,
    'level': level,
    'grammarPoints': grammarPoints.map((e) => e.toJson()).toList(),
    'vocabItems': vocabItems.map((e) => e.toJson()).toList(),
    'createdAtIso': createdAtIso,
  };

  factory SentenceAnalysisResult.fromJson(Map<String, dynamic> json) {
    final rawGrammar = json['grammarPoints'];
    final rawVocab = json['vocabItems'];
    return SentenceAnalysisResult(
      id: (json['id'] ?? '').toString(),
      sourceText: (json['sourceText'] ?? '').toString(),
      japanese: (json['japanese'] ?? '').toString(),
      reading: (json['reading'] ?? '').toString(),
      translation: (json['translation'] ?? '').toString(),
      nuance: (json['nuance'] ?? '').toString(),
      level: (json['level'] ?? 'N3').toString(),
      grammarPoints: rawGrammar is List
          ? rawGrammar
                .whereType()
                .map(
                  (e) => SentenceGrammarPoint.fromJson(
                    Map<String, dynamic>.from(e),
                  ),
                )
                .toList()
          : const [],
      vocabItems: rawVocab is List
          ? rawVocab
                .whereType()
                .map(
                  (e) =>
                      SentenceVocabItem.fromJson(Map<String, dynamic>.from(e)),
                )
                .toList()
          : const [],
      createdAtIso: (json['createdAtIso'] ?? '').toString(),
    );
  }
}

class RoleplayScenario {
  const RoleplayScenario({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.aiRole,
    required this.openingJp,
    required this.openingKana,
    required this.openingCn,
    required this.systemHint,
  });

  final String id;
  final String title;
  final String subtitle;
  final String aiRole;
  final String openingJp;
  final String openingKana;
  final String openingCn;
  final String systemHint;

  static const List<RoleplayScenario> presets = [
    RoleplayScenario(
      id: 'convenience_store',
      title: '便利店结账',
      subtitle: '加热、袋子、支付方式',
      aiRole: '日本便利店店员',
      openingJp: 'いらっしゃいませ！お弁当は温めますか？',
      openingKana: 'いらっしゃいませ！おべんとうは あたためますか？',
      openingCn: '欢迎光临！便当需要加热吗？',
      systemHint: '扮演日本便利店店员，围绕加热、塑料袋、积分卡、支付方式自然推进结账对话。',
    ),
    RoleplayScenario(
      id: 'restaurant',
      title: '餐厅点餐',
      subtitle: '入座、推荐菜、忌口与买单',
      aiRole: '日本拉面店/居酒屋店员',
      openingJp: 'いらっしゃいませ！何名様でしょうか？',
      openingKana: 'いらっしゃいませ！なんめいさまでしょうか？',
      openingCn: '欢迎光临！请问几位？',
      systemHint: '扮演日本餐厅店员，引导顾客入座、点单、确认口味偏好或推荐招牌菜。',
    ),
    RoleplayScenario(
      id: 'directions',
      title: '车站问路',
      subtitle: '换乘、出口、步行路线',
      aiRole: '热心的东京路人/站务员',
      openingJp: 'こんにちは。何かお探しですか？',
      openingKana: 'こんにちは。なにか おさがしですか？',
      openingCn: '你好，请问你在找什么地方吗？',
      systemHint: '扮演热心的日本当地人或车站工作人员，用清晰简洁的日语指路并互动确认。',
    ),
    RoleplayScenario(
      id: 'workplace',
      title: '职场寒暄',
      subtitle: '报联商、请假、敬语表达',
      aiRole: '日本公司的直属前辈',
      openingJp: 'お疲れ様です。昨日の資料、確認できましたか？',
      openingKana: 'おつかれさまです。きのうの しりょう、かくにんできましたか？',
      openingCn: '辛苦了。昨天的资料确认好了吗？',
      systemHint: '扮演日本公司前辈，进行自然的工作沟通，并特别留意对方敬语和职场礼仪是否得体。',
    ),
    RoleplayScenario(
      id: 'free_talk',
      title: '自由闲聊',
      subtitle: '动漫、旅行、日常话题',
      aiRole: '友善的日本朋友',
      openingJp: 'やっほー！最近どう？何か面白いことあった？',
      openingKana: 'やっほー！さいきん どう？なにか おもしろいこと あった？',
      openingCn: '嗨！最近怎么样？有什么好玩的事吗？',
      systemHint: '扮演友善的日本朋友，使用自然口语（简体或礼貌体随对方风格调整）轻松聊天。',
    ),
  ];
}

class RoleplayMessage {
  const RoleplayMessage({
    required this.id,
    required this.isUser,
    required this.jp,
    this.kana = '',
    this.cn = '',
    this.feedback = '',
    this.betterJp = '',
  });

  final String id;
  final bool isUser;
  final String jp;
  final String kana;
  final String cn;
  final String feedback;
  final String betterJp;

  RoleplayMessage copyWith({String? feedback, String? betterJp}) {
    return RoleplayMessage(
      id: id,
      isUser: isUser,
      jp: jp,
      kana: kana,
      cn: cn,
      feedback: feedback ?? this.feedback,
      betterJp: betterJp ?? this.betterJp,
    );
  }
}

class RoleplayReply {
  const RoleplayReply({
    required this.replyJp,
    required this.replyKana,
    required this.replyCn,
    required this.feedback,
    required this.betterJp,
  });

  final String replyJp;
  final String replyKana;
  final String replyCn;
  final String feedback;
  final String betterJp;
}

class SentenceHistoryNotifier extends Notifier<List<SentenceAnalysisResult>> {
  static const String _storageKey = 'ai_center_sentence_history_v1';
  static const int _maxItems = 20;

  @override
  List<SentenceAnalysisResult> build() {
    _load();
    return const [];
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      state = decoded
          .whereType()
          .map(
            (e) =>
                SentenceAnalysisResult.fromJson(Map<String, dynamic>.from(e)),
          )
          .toList();
    } catch (_) {
      // 忽略损坏缓存
    }
  }

  Future<void> addResult(SentenceAnalysisResult item) async {
    final next = [
      item,
      ...state.where((e) => e.id != item.id),
    ].take(_maxItems).toList();
    state = next;
    await _persist(next);
  }

  Future<void> removeById(String id) async {
    final next = state.where((e) => e.id != id).toList();
    state = next;
    await _persist(next);
  }

  Future<void> clearAll() async {
    state = const [];
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_storageKey);
  }

  Future<void> _persist(List<SentenceAnalysisResult> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _storageKey,
      jsonEncode(list.map((e) => e.toJson()).toList()),
    );
  }
}

final sentenceHistoryProvider =
    NotifierProvider<SentenceHistoryNotifier, List<SentenceAnalysisResult>>(
      SentenceHistoryNotifier.new,
    );

final aiCenterServiceProvider = Provider<AiCenterService>((ref) {
  return const AiCenterService();
});

class AiCenterService {
  const AiCenterService();

  Future<SentenceAnalysisResult> analyzeSentence({
    required AiConfig config,
    required String input,
    required String targetLevel,
  }) async {
    final trimmed = input.trim();
    if (trimmed.isEmpty) {
      throw const AiCenterException('请先输入需要解析的日语或中文句子');
    }
    _ensureConfigured(config);

    final systemPrompt =
        '''
你是一位专业的日语教研老师。用户会输入一句日语（需要精析）或一句中文（需要翻译为符合 JLPT $targetLevel 水平的地道日语并精析）。
请严格只输出合法的 JSON 对象，不要包含 Markdown 代码块或任何额外解释，字段必须完全符合以下格式：
{
  "japanese": "完整日语原句（若用户输入中文，则给出最地道的日语表达）",
  "reading": "整句平假名读音（词间用空格分隔，方便跟读）",
  "translation": "自然准确的中文意译",
  "nuance": "语感、敬语层级、使用场合或易错提醒（2~3句中文）",
  "grammarPoints": [
    {
      "pattern": "语法点或句型",
      "meaning": "简明含义",
      "explanation": "在本句中的接续与作用"
    }
  ],
  "vocabItems": [
    {
      "word": "重点词（汉字形式）",
      "reading": "假名读音",
      "pos": "词性（如 名词/五段动词/副词）",
      "meaning": "中文释义"
    }
  ]
}
''';

    final content = await _callChatCompletion(
      config: config,
      messages: [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': trimmed},
      ],
      temperature: 0.3,
    );

    final jsonMap = _extractJsonObject(content);
    final rawGrammar = jsonMap['grammarPoints'];
    final rawVocab = jsonMap['vocabItems'];

    return SentenceAnalysisResult(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      sourceText: trimmed,
      japanese: (jsonMap['japanese'] ?? trimmed).toString().trim(),
      reading: (jsonMap['reading'] ?? '').toString().trim(),
      translation: (jsonMap['translation'] ?? '').toString().trim(),
      nuance: (jsonMap['nuance'] ?? '').toString().trim(),
      level: targetLevel,
      grammarPoints: rawGrammar is List
          ? rawGrammar
                .whereType()
                .map(
                  (e) => SentenceGrammarPoint.fromJson(
                    Map<String, dynamic>.from(e),
                  ),
                )
                .where((e) => e.pattern.isNotEmpty)
                .toList()
          : const [],
      vocabItems: rawVocab is List
          ? rawVocab
                .whereType()
                .map(
                  (e) =>
                      SentenceVocabItem.fromJson(Map<String, dynamic>.from(e)),
                )
                .where((e) => e.word.isNotEmpty)
                .toList()
          : const [],
      createdAtIso: DateTime.now().toIso8601String(),
    );
  }

  Future<RoleplayReply> replyRoleplay({
    required AiConfig config,
    required RoleplayScenario scenario,
    required String targetLevel,
    required List<RoleplayMessage> history,
    required String userMessage,
  }) async {
    final trimmed = userMessage.trim();
    if (trimmed.isEmpty) {
      throw const AiCenterException('请输入你想说的内容');
    }
    _ensureConfigured(config);

    final systemPrompt =
        '''
你是一位只说日语的日本本地角色，正在和日语学习者进行情景口语陪练。
角色：${scenario.aiRole}
场景：${scenario.systemHint}
难度：严格贴合 JLPT $targetLevel 水平，每次只说 1~2 句自然日语口语。

【强制语言规则】
1. reply_jp 必须 100% 是纯日语！即使学习者发来的是中文，你也必须只用纯日语接话，绝对禁止在 reply_jp 中出现中文。
2. reply_kana 必须是 reply_jp 对应的纯假名读音（词间用空格分隔）。
3. reply_cn 写 reply_jp 的中文翻译。
4. feedback 用简短中文点评学习者刚才那句话（语法/语气是否自然）。
5. better_jp 必须写纯日语（如果学习者用了中文，这里给出对应的地道日语说法；如果原句已很自然则留空 ""）。

请严格只输出合法 JSON，不要包含 Markdown 代码块。参考格式：
{
  "reply_jp": "かしこまりました。温めますね。袋はいりますか？",
  "reply_kana": "かしこまりました。あたためますね。ふくろは いりますか？",
  "reply_cn": "好的，马上帮您加热。需要塑料袋吗？",
  "feedback": "用中文表达了需求，日语里可以直接说「お願いします」。",
  "better_jp": "はい、温めてお願いします。"
}
''';

    final recent = history.length > 10
        ? history.sublist(history.length - 10)
        : history;

    final messages = [
      {'role': 'system', 'content': systemPrompt},
      for (final msg in recent)
        {'role': msg.isUser ? 'user' : 'assistant', 'content': msg.jp},
      {
        'role': 'user',
        'content': '学习者说：$trimmed\n（请严格按 JSON 格式返回，reply_jp 必须为纯日语）',
      },
    ];

    final content = await _callChatCompletion(
      config: config,
      messages: messages,
      temperature: 0.45,
    );

    final jsonMap = _extractJsonObject(content);
    final replyJp = (jsonMap['reply_jp'] ?? '').toString().trim();
    if (replyJp.isEmpty) {
      throw const AiCenterException('AI 返回内容为空，请重试');
    }

    return RoleplayReply(
      replyJp: replyJp,
      replyKana: (jsonMap['reply_kana'] ?? '').toString().trim(),
      replyCn: (jsonMap['reply_cn'] ?? '').toString().trim(),
      feedback: (jsonMap['feedback'] ?? '').toString().trim(),
      betterJp: (jsonMap['better_jp'] ?? '').toString().trim(),
    );
  }

  void _ensureConfigured(AiConfig config) {
    if (!config.isConfigured) {
      throw const AiCenterException('请先点击右上角设置图标，配置 AI 接口地址与 API Key');
    }
  }

  Future<String> _callChatCompletion({
    required AiConfig config,
    required List<Object> messages,
    required double temperature,
  }) async {
    final cleanedBase = config.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final endpoint = cleanedBase.endsWith('/chat/completions')
        ? cleanedBase
        : '$cleanedBase/chat/completions';

    final uri = Uri.parse(endpoint);
    final response = await http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${config.apiKey.trim()}',
          },
          body: jsonEncode({
            'model': config.model.trim(),
            'temperature': temperature,
            'messages': messages,
          }),
        )
        .timeout(const Duration(seconds: 40));

    final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String detail = 'HTTP ${response.statusCode}';
      try {
        final errJson = jsonDecode(bodyText);
        if (errJson is Map && errJson['error'] is Map) {
          final msg = errJson['error']['message'];
          if (msg != null && msg.toString().trim().isNotEmpty) {
            detail = '$detail: $msg';
          }
        }
      } catch (_) {}
      throw AiCenterException('AI 请求失败（$detail）');
    }

    final decoded = jsonDecode(bodyText);
    if (decoded is! Map) {
      throw const AiCenterException('AI 返回了非预期格式');
    }
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) {
      throw const AiCenterException('AI 未返回有效回复');
    }
    final first = choices.first;
    final message = first is Map ? first['message'] : null;
    final content = message is Map ? message['content']?.toString() : null;
    if (content == null || content.trim().isEmpty) {
      throw const AiCenterException('AI 回复内容为空');
    }
    return content.trim();
  }

  Map<String, dynamic> _extractJsonObject(String raw) {
    var cleaned = raw.trim();
    cleaned = cleaned.replaceAll(
      RegExp(r'^```(?:json)?\s*', multiLine: true),
      '',
    );
    cleaned = cleaned.replaceAll(RegExp(r'\s*```$', multiLine: true), '');
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start == -1 || end == -1 || end <= start) {
      throw const AiCenterException('AI 未返回标准 JSON，请再试一次');
    }
    final slice = cleaned.substring(start, end + 1);
    final parsed = jsonDecode(slice);
    if (parsed is! Map) {
      throw const AiCenterException('AI 返回的 JSON 结构无效');
    }
    return Map<String, dynamic>.from(parsed);
  }
}
