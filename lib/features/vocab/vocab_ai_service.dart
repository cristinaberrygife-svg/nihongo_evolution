import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// 按需生成与本地缓存服务（当前为本地模拟生成，后续只需替换 _fetchFromAi 即可接入真实 API）
class VocabAiService {
  static const String _keyPrefix = 'vocab_ai_cache_v1_';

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

  /// 模拟 AI 生成（后续接入 Gemini / OpenAI 接口时，只需替换这个方法内部）
  Future<VocabAiContent> _fetchFromAi({
    required String word,
    required String reading,
    required String meaning,
    String? partOfSpeech,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 600));

    final posLabel = (partOfSpeech != null && partOfSpeech.isNotEmpty)
        ? partOfSpeech
        : '常用词';

    return VocabAiContent(
      exampleJp: '毎日「$word」を使って日本語を練習しています。',
      exampleCn: '我每天都在用「$word（$meaning）」来练习日语。',
      memoryTip:
          '【$posLabel】读音为「$reading」，可结合核心释义「$meaning」放进日常对话场景里联想记忆（当前为本地模拟数据，接入 AI 接口后将自动生成地道例句与谐音/词源助记）。',
    );
  }
}

final vocabAiServiceProvider = Provider<VocabAiService>((ref) {
  return VocabAiService();
});