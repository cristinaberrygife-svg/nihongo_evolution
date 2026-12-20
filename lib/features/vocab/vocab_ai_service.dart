import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_config_service.dart';

/// AI 生成并缓存的单词扩展内容（例句 + 记忆技巧）
class VocabAiContent {
  final String exampleJp;
  final String exampleCn;
  final String memoryTip;

  const VocabAiContent({
    required this.exampleJp,
    required this.exampleCn,
    required this.memoryTip,
  });

  Map<String, dynamic> toJson() => {
    'exampleJp': exampleJp,
    'exampleCn': exampleCn,
    'memoryTip': memoryTip,
  };

  factory VocabAiContent.fromJson(Map<String, dynamic> json) {
    return VocabAiContent(
      exampleJp: (json['exampleJp'] as String?) ?? '',
      exampleCn: (json['exampleCn'] as String?) ?? '',
      memoryTip: (json['memoryTip'] as String?) ?? '',
    );
  }
}

/// 按需生成与本地缓存服务（接入 OpenAI 兼容协议）
class VocabAiService {
  static const String _keyPrefix = 'vocab_ai_cache_v1_';

  final AiConfig Function() _readConfig;

  VocabAiService(this._readConfig);

  /// 读取本地缓存，命中则直接返回，未命中返回 null
  Future<VocabAiContent?> getCached(int vocabId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_keyPrefix$vocabId');
    if (raw == null || raw.isEmpty) return null;

    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return VocabAiContent.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  /// 按需生成并写入本地缓存（forceRefresh 为 true 时忽略旧缓存重新生成）
  Future<VocabAiContent> generateAndCache({
    required int vocabId,
    required String word,
    required String reading,
    required String meaning,
    String? partOfSpeech,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = await getCached(vocabId);
      if (cached != null) return cached;
    }

    final content = await _fetchFromAi(
      word: word,
      reading: reading,
      meaning: meaning,
      partOfSpeech: partOfSpeech,
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_keyPrefix$vocabId', jsonEncode(content.toJson()));
    return content;
  }

  /// 调用 OpenAI 兼容接口生成地道例句与助记
  Future<VocabAiContent> _fetchFromAi({
    required String word,
    required String reading,
    required String meaning,
    String? partOfSpeech,
  }) async {
    final config = _readConfig();
    if (!config.isConfigured) {
      throw Exception('请先点击右上角配置 AI 接口和 API Key');
    }

    final uri = Uri.parse('${config.baseUrl}/chat/completions');
    final posText = (partOfSpeech != null && partOfSpeech.isNotEmpty)
        ? partOfSpeech
        : '未知';

    final prompt =
        '''
请为以下日语单词生成 1 句自然地道的日常例句（带中文翻译）和 1 条简短实用的记忆技巧（可结合词源、汉字拆分、联想或谐音）。
单词：$word
读音：$reading
词性：$posText
释义：$meaning

严格只返回 JSON 对象，不要包含任何多余说明或 Markdown 标记，格式如下：
{"exampleJp":"日语例句","exampleCn":"中文翻译","memoryTip":"50字以内的记忆技巧"}
''';

    final response = await http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${config.apiKey}',
          },
          body: jsonEncode({
            'model': config.model,
            'temperature': 0.7,
            'messages': [
              {
                'role': 'system',
                'content': '你是一位专业的日语词汇老师，擅长编写简洁地道的例句和高效记忆法。只输出合法 JSON。',
              },
              {'role': 'user', 'content': prompt},
            ],
          }),
        )
        .timeout(const Duration(seconds: 25));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('接口请求失败 (${response.statusCode})');
    }

    final data =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final choices = data['choices'] as List<dynamic>?;
    if (choices == null || choices.isEmpty) {
      throw Exception('AI 未返回有效内容');
    }

    final message =
        (choices.first as Map<String, dynamic>)['message']
            as Map<String, dynamic>?;
    final rawContent = (message?['content'] as String?)?.trim() ?? '';

    final cleanedJson = _extractJsonObject(rawContent);
    final parsed = jsonDecode(cleanedJson) as Map<String, dynamic>;
    return VocabAiContent.fromJson(parsed);
  }

  /// 兼容部分模型在 JSON 外包裹 ```json ... ``` 的情况
  String _extractJsonObject(String text) {
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start != -1 && end != -1 && end > start) {
      return text.substring(start, end + 1);
    }
    return text;
  }
}

final vocabAiServiceProvider = Provider<VocabAiService>((ref) {
  return VocabAiService(() => ref.read(aiConfigProvider));
});
