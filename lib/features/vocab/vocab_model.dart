/// 例句分词与注音单元（用于振假名渲染与点词查词）
class ExampleToken {
  const ExampleToken({
    required this.surface,
    this.reading = '',
    this.meaning = '',
  });

  final String surface;
  final String reading;
  final String meaning;

  factory ExampleToken.fromJson(Map<String, dynamic> json) {
    return ExampleToken(
      surface: (json['s'] ?? '').toString(),
      reading: (json['r'] ?? '').toString(),
      meaning: (json['m'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {'s': surface, 'r': reading, 'm': meaning};
}

List<ExampleToken> parseExampleTokens(Object? raw) {
  if (raw is! List) return const [];
  return raw
      .whereType()
      .map((e) => ExampleToken.fromJson(Map<String, dynamic>.from(e)))
      .where((e) => e.surface.isNotEmpty)
      .toList(growable: false);
}

/// 词库单词模型（兼容 JSON 外置词库与 SQLite 词库表）
class VocabItem {
  const VocabItem({
    required this.id,
    required this.word,
    required this.reading,
    required this.meaning,
    required this.jlptLevel,
    this.pitchAccent,
    this.partOfSpeech,
    this.meaningJp,
    this.exampleJp,
    this.exampleCn,
    this.memoryTip,
    this.exampleTokens = const [],
  });

  final int id;
  final String word;
  final String reading;
  final String meaning;
  final String jlptLevel;

  /// 可选深度标注字段（如声调 ①、词性 名词、日文释义、记忆技巧）
  final String? pitchAccent;
  final String? partOfSpeech;
  final String? meaningJp;
  final String? exampleJp;
  final String? exampleCn;
  final String? memoryTip;
  final List<ExampleToken> exampleTokens;

  factory VocabItem.fromMap(Map<String, Object?> map) {
    return VocabItem(
      id: map['id'] as int,
      word: map['word'] as String,
      reading: map['reading'] as String,
      meaning: map['meaning'] as String,
      jlptLevel: map['jlpt_level'] as String,
      pitchAccent: map['pitch_accent'] as String?,
      partOfSpeech: map['part_of_speech'] as String?,
      meaningJp: map['meaning_jp'] as String?,
      exampleJp: map['example_jp'] as String?,
      exampleCn: map['example_cn'] as String?,
      memoryTip: map['memory_tip'] as String?,
      exampleTokens: parseExampleTokens(map['example_tokens']),
    );
  }

  factory VocabItem.fromJson(Map<String, dynamic> json) {
    return VocabItem(
      id: json['id'] as int,
      word: json['word'] as String,
      reading: json['reading'] as String,
      meaning: json['meaning'] as String,
      jlptLevel: json['jlptLevel'] as String,
      pitchAccent: json['pitchAccent'] as String?,
      partOfSpeech: json['partOfSpeech'] as String?,
      meaningJp: json['meaningJp'] as String?,
      exampleJp: json['exampleJp'] as String?,
      exampleCn: json['exampleCn'] as String?,
      memoryTip: json['memoryTip'] as String?,
      exampleTokens: parseExampleTokens(json['exampleTokens']),
    );
  }
}

/// 用户单词记忆进度模型（对应 nihongo_user_progress.db 的 vocab_progress 表）
class VocabProgress {
  const VocabProgress({
    required this.vocabId,
    required this.status,
    required this.intervalDays,
    required this.easeFactor,
    required this.repetitions,
    required this.nextReviewAt,
    required this.updatedAt,
  });

  final int vocabId;

  /// 0 = 新词，1 = 学习中，2 = 已掌握（复习间隔 >= 21 天）
  final int status;
  final double intervalDays;
  final double easeFactor;
  final int repetitions;
  final int? nextReviewAt;
  final int updatedAt;

  /// 为从未背过的新词生成初始进度
  factory VocabProgress.initial(int vocabId) {
    return VocabProgress(
      vocabId: vocabId,
      status: 0,
      intervalDays: 0,
      easeFactor: 2.5,
      repetitions: 0,
      nextReviewAt: null,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  factory VocabProgress.fromMap(Map<String, Object?> map) {
    return VocabProgress(
      vocabId: map['vocab_id'] as int,
      status: map['status'] as int,
      intervalDays: (map['interval_days'] as num).toDouble(),
      easeFactor: (map['ease_factor'] as num).toDouble(),
      repetitions: map['repetitions'] as int,
      nextReviewAt: map['next_review_at'] as int?,
      updatedAt: map['updated_at'] as int,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'vocab_id': vocabId,
      'status': status,
      'interval_days': intervalDays,
      'ease_factor': easeFactor,
      'repetitions': repetitions,
      'next_review_at': nextReviewAt,
      'updated_at': updatedAt,
    };
  }
}
