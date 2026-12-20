import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:nihongo_evolution/features/vocab/ai_config_service.dart';

import 'jlpt_repository.dart';

class JlptAiException implements Exception {
  const JlptAiException(this.message);
  final String message;

  @override
  String toString() => message;
}

class JlptOptionNote {
  const JlptOptionNote({required this.option, required this.analysis});

  final String option;
  final String analysis;

  factory JlptOptionNote.fromJson(Map<String, dynamic> json) {
    return JlptOptionNote(
      option: (json['option'] ?? '').toString().trim(),
      analysis: (json['analysis'] ?? '').toString().trim(),
    );
  }
}

class JlptAiExplanation {
  const JlptAiExplanation({
    required this.summary,
    required this.mistakeReason,
    required this.optionNotes,
    required this.memoryTip,
    required this.exampleJp,
    required this.exampleCn,
  });

  final String summary;
  final String mistakeReason;
  final List<JlptOptionNote> optionNotes;
  final String memoryTip;
  final String exampleJp;
  final String exampleCn;
}

final jlptAiServiceProvider = Provider<JlptAiService>((ref) {
  return JlptAiService();
});

class JlptAiService {
  final Map<String, JlptAiExplanation> _cache = {};

  Future<JlptAiExplanation> explainQuestion({
    required AiConfig config,
    required JlptQuestion question,
    required int selectedIndex,
  }) async {
    final cacheKey = '${question.id}_$selectedIndex';
    final cached = _cache[cacheKey];
    if (cached != null) return cached;

    if (!config.isConfigured) {
      throw const JlptAiException('尚未配置 AI 接口，请先到底部「AI」页右上角填入 API Key');
    }

    final isCorrect = selectedIndex == question.correctIndex;
    final optionsText = List.generate(question.options.length, (i) {
      final letter = String.fromCharCode(65 + i);
      return '$letter. ${question.options[i]}';
    }).join('\n');

    final correctLetter = String.fromCharCode(65 + question.correctIndex);
    final selectedLetter = String.fromCharCode(65 + selectedIndex);

    final contextBuffer = StringBuffer()
      ..writeln('级别：${question.level}（${question.category.label}）');
    if (question.passage != null && question.passage!.trim().isNotEmpty) {
      contextBuffer.writeln('阅读短文：${question.passage}');
    }
    if (question.audioScript != null &&
        question.audioScript!.trim().isNotEmpty) {
      contextBuffer.writeln('听力原文：${question.audioScript}');
    }
    contextBuffer
      ..writeln('题干：${question.prompt}')
      ..writeln('选项：\n$optionsText')
      ..writeln(
        '正确答案：$correctLetter. ${question.options[question.correctIndex]}',
      )
      ..writeln(
        '学生所选：$selectedLetter. ${question.options[selectedIndex]}（${isCorrect ? '答对' : '答错'}）',
      );

    const systemPrompt = '''
你是一位资深 JLPT 日语备考名师，擅长用简洁、直击考点的方式精讲真题与错题。
请严格只输出合法的 JSON 对象，不要包含 Markdown 代码块或额外解释，字段必须符合以下格式：
{
  "mistakeReason": "若学生答错，直指其错选原因（1~2句中文）；若答对则留空字符串",
  "summary": "本题核心考点与解题思路（2~3句中文，讲清为什么选正确答案）",
  "optionNotes": [
    {
      "option": "A. 选项内容",
      "analysis": "该选项的含义、接续及为什么对/错（1句中文）"
    }
  ],
  "memoryTip": "一句话速记或考场避坑口诀",
  "exampleJp": "围绕本题核心考点造的一句自然日语例句",
  "exampleCn": "例句的中文翻译"
}
''';

    final cleanedBase = config.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final endpoint = cleanedBase.endsWith('/chat/completions')
        ? cleanedBase
        : '$cleanedBase/chat/completions';

    final messages = [
      {'role': 'system', 'content': systemPrompt},
      {'role': 'user', 'content': contextBuffer.toString()},
    ];

    final response = await http
        .post(
          Uri.parse(endpoint),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${config.apiKey.trim()}',
          },
          body: jsonEncode({
            'model': config.model.trim(),
            'temperature': 0.3,
            'messages': messages,
          }),
        )
        .timeout(const Duration(seconds: 40));

    final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw JlptAiException('AI 请求失败（HTTP ${response.statusCode}）');
    }

    final decoded = jsonDecode(bodyText);
    final choices = decoded is Map ? decoded['choices'] : null;
    if (choices is! List || choices.isEmpty) {
      throw const JlptAiException('AI 未返回有效解析');
    }
    final first = choices.first;
    final message = first is Map ? first['message'] : null;
    final content = message is Map ? message['content']?.toString() : null;
    if (content == null || content.trim().isEmpty) {
      throw const JlptAiException('AI 解析内容为空');
    }

    final jsonMap = _extractJsonObject(content);
    final rawNotes = jsonMap['optionNotes'];
    final notes = rawNotes is List
        ? rawNotes
              .whereType()
              .map((e) => JlptOptionNote.fromJson(Map<String, dynamic>.from(e)))
              .where((e) => e.option.isNotEmpty || e.analysis.isNotEmpty)
              .toList()
        : const <JlptOptionNote>[];

    final result = JlptAiExplanation(
      summary: (jsonMap['summary'] ?? '').toString().trim(),
      mistakeReason: (jsonMap['mistakeReason'] ?? '').toString().trim(),
      optionNotes: notes,
      memoryTip: (jsonMap['memoryTip'] ?? '').toString().trim(),
      exampleJp: (jsonMap['exampleJp'] ?? '').toString().trim(),
      exampleCn: (jsonMap['exampleCn'] ?? '').toString().trim(),
    );

    _cache[cacheKey] = result;
    return result;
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
      throw const JlptAiException('AI 返回格式异常，请重试');
    }
    final parsed = jsonDecode(cleaned.substring(start, end + 1));
    if (parsed is! Map) {
      throw const JlptAiException('AI 返回结构无效');
    }
    return Map<String, dynamic>.from(parsed);
  }
}
