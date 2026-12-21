import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

enum JlptCategory {
  vocab('文字词汇', 0),
  grammar('语法', 1),
  reading('阅读', 2),
  listening('听力', 3);

  final String label;
  final int examOrder;
  const JlptCategory(this.label, this.examOrder);

  static JlptCategory fromKey(String key) {
    return JlptCategory.values.firstWhere(
      (e) => e.name == key,
      orElse: () => JlptCategory.vocab,
    );
  }
}

class JlptAudioTurn {
  final String role; // male / female / narrator
  final String text;

  const JlptAudioTurn({required this.role, required this.text});

  factory JlptAudioTurn.fromJson(Map<String, dynamic> json) {
    return JlptAudioTurn(
      role: (json['role'] ?? 'female').toString().trim(),
      text: (json['text'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toJson() => {'role': role, 'text': text};
}

class JlptQuestion {
  static final RegExp _optionPrefixRe = RegExp(r'^[A-Da-d]\s*[:：\.、\)]\s*');

  final String id;
  final String level; // N5, N4, N3, N2, N1
  final String paperId; // 所属套卷 ID（旧题自动由 level + examSession 推导）
  final String examSession; // 套卷展示名，如：模拟卷 01、精选模拟
  final JlptCategory category;
  final String? subType; // 细分题型，如：star_order、task_comprehension
  final String? passage; // 阅读短文
  final String? audioScript; // 听力原文（可配合 TTS 朗读与错后/交卷后查看）
  final List<JlptAudioTurn>? audioTurns; // 结构化多角色对话
  final String? audioUrl; // 整段双人听力 MP3 链接
  final String prompt;
  final List<String> options;
  final int correctIndex;

  // 基础解析 + 语法/考点深度拆解
  final String explanation;
  final String? grammarPoint;
  final String? connection;
  final String? usage;
  final String? similarComparison;
  final String? exampleSentence;
  final String? qaStatus;
  final String? source;

  const JlptQuestion({
    required this.id,
    required this.level,
    required this.paperId,
    required this.examSession,
    required this.category,
    this.subType,
    this.passage,
    this.audioScript,
    this.audioTurns,
    this.audioUrl,
    required this.prompt,
    required this.options,
    required this.correctIndex,
    required this.explanation,
    this.grammarPoint,
    this.connection,
    this.usage,
    this.similarComparison,
    this.exampleSentence,
    this.qaStatus,
    this.source,
  });

  factory JlptQuestion.fromJson(Map<String, dynamic> json) {
    final level = (json['level'] ?? 'N5').toString().trim().toUpperCase();
    final examSession = ((json['examSession'] as String?) ?? '精选模拟').trim();
    final rawPaperId = json['paperId']?.toString().trim() ?? '';
    final effectivePaperId = rawPaperId.isNotEmpty
        ? rawPaperId
        : '${level.toLowerCase()}_$examSession';

    final rawOptions = (json['options'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim().replaceFirst(_optionPrefixRe, '').trim())
        .toList();
    final rawIndex = (json['correctIndex'] as num?)?.toInt() ?? 0;
    final safeIndex = rawOptions.isEmpty
        ? 0
        : rawIndex.clamp(0, rawOptions.length - 1);

    final rawTurns = json['audioTurns'];
    final parsedTurns = rawTurns is List
        ? rawTurns
              .whereType()
              .map((e) => JlptAudioTurn.fromJson(Map<String, dynamic>.from(e)))
              .where((t) => t.text.isNotEmpty)
              .toList()
        : null;

    final rawAudioUrl = (json['audioUrl'] as String?)?.trim();

    return JlptQuestion(
      id: (json['id'] ?? '').toString().trim(),
      level: level,
      paperId: effectivePaperId,
      examSession: examSession.isEmpty ? '精选模拟' : examSession,
      category: JlptCategory.fromKey((json['category'] as String?) ?? 'vocab'),
      subType: json['subType'] as String?,
      passage: json['passage'] as String?,
      audioScript: json['audioScript'] as String?,
      audioTurns: (parsedTurns == null || parsedTurns.isEmpty)
          ? null
          : parsedTurns,
      audioUrl: (rawAudioUrl == null || rawAudioUrl.isEmpty)
          ? null
          : rawAudioUrl,
      prompt: (json['prompt'] ?? '').toString().trim(),
      options: rawOptions,
      correctIndex: safeIndex,
      explanation: (json['explanation'] as String?) ?? '',
      grammarPoint: json['grammarPoint'] as String?,
      connection: json['connection'] as String?,
      usage: json['usage'] as String?,
      similarComparison: json['similarComparison'] as String?,
      exampleSentence: json['exampleSentence'] as String?,
      qaStatus: json['qaStatus'] as String?,
      source: json['source'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'level': level,
      'paperId': paperId,
      'examSession': examSession,
      'category': category.name,
      'subType': subType,
      'passage': passage,
      'audioScript': audioScript,
      'audioTurns': audioTurns?.map((e) => e.toJson()).toList(),
      'audioUrl': audioUrl,
      'prompt': prompt,
      'options': options,
      'correctIndex': correctIndex,
      'explanation': explanation,
      'grammarPoint': grammarPoint,
      'connection': connection,
      'usage': usage,
      'similarComparison': similarComparison,
      'exampleSentence': exampleSentence,
      'qaStatus': qaStatus,
      'source': source,
    };
  }
}

class JlptPaperInfo {
  final String level;
  final String paperId;
  final String title;
  final List<JlptQuestion> questions;
  final Map<JlptCategory, int> countsByCategory;
  final int recommendedMinutes;

  const JlptPaperInfo({
    required this.level,
    required this.paperId,
    required this.title,
    required this.questions,
    required this.countsByCategory,
    required this.recommendedMinutes,
  });

  int get totalCount => questions.length;
}

class JlptPaperResult {
  final String paperId;
  final String level;
  final int correctCount;
  final int answeredCount;
  final int totalCount;
  final int submittedAtMs;

  const JlptPaperResult({
    required this.paperId,
    required this.level,
    required this.correctCount,
    required this.answeredCount,
    required this.totalCount,
    required this.submittedAtMs,
  });

  int get accuracyPercent =>
      totalCount == 0 ? 0 : ((correctCount / totalCount) * 100).round();

  factory JlptPaperResult.fromJson(Map<String, dynamic> json) {
    return JlptPaperResult(
      paperId: (json['paperId'] ?? '').toString(),
      level: (json['level'] ?? '').toString(),
      correctCount: (json['correctCount'] as num?)?.toInt() ?? 0,
      answeredCount: (json['answeredCount'] as num?)?.toInt() ?? 0,
      totalCount: (json['totalCount'] as num?)?.toInt() ?? 0,
      submittedAtMs: (json['submittedAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'paperId': paperId,
    'level': level,
    'correctCount': correctCount,
    'answeredCount': answeredCount,
    'totalCount': totalCount,
    'submittedAtMs': submittedAtMs,
  };
}

/// 错题本、已掌握题目与套卷模考成绩（本地持久化）
class JlptProgressState {
  final Map<String, int> wrongCounts;
  final Set<String> masteredIds;
  final Map<String, JlptPaperResult> paperResults;

  const JlptProgressState({
    this.wrongCounts = const {},
    this.masteredIds = const {},
    this.paperResults = const {},
  });

  Set<String> get wrongIds => wrongCounts.keys.toSet();

  JlptProgressState copyWith({
    Map<String, int>? wrongCounts,
    Set<String>? masteredIds,
    Map<String, JlptPaperResult>? paperResults,
  }) {
    return JlptProgressState(
      wrongCounts: wrongCounts ?? this.wrongCounts,
      masteredIds: masteredIds ?? this.masteredIds,
      paperResults: paperResults ?? this.paperResults,
    );
  }
}

class JlptProgressNotifier extends Notifier<JlptProgressState> {
  static const String _keyWrongMap = 'jlpt_wrong_counts_v2';
  static const String _keyMasteredIds = 'jlpt_mastered_question_ids_v2';
  static const String _keyPaperResults = 'jlpt_paper_results_v1';

  @override
  JlptProgressState build() {
    _load();
    return const JlptProgressState();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final rawMap = prefs.getString(_keyWrongMap);
    final mastered = prefs.getStringList(_keyMasteredIds) ?? const [];
    final rawPapers = prefs.getString(_keyPaperResults);

    final parsedWrong = <String, int>{};
    if (rawMap != null && rawMap.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMap) as Map<String, dynamic>;
        decoded.forEach((k, v) {
          if (v is num && v > 0) parsedWrong[k] = v.toInt();
        });
      } catch (_) {}
    }

    final parsedPapers = <String, JlptPaperResult>{};
    if (rawPapers != null && rawPapers.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPapers) as Map<String, dynamic>;
        decoded.forEach((k, v) {
          if (v is Map) {
            parsedPapers[k] = JlptPaperResult.fromJson(
              Map<String, dynamic>.from(v),
            );
          }
        });
      } catch (_) {}
    }

    state = JlptProgressState(
      wrongCounts: parsedWrong,
      masteredIds: mastered.toSet(),
      paperResults: parsedPapers,
    );
  }

  Future<void> recordAnswer({
    required String questionId,
    required bool isCorrect,
  }) async {
    await recordBatchAnswers({questionId: isCorrect});
  }

  Future<void> recordBatchAnswers(Map<String, bool> results) async {
    if (results.isEmpty) return;
    final nextWrong = Map<String, int>.from(state.wrongCounts);
    final nextMastered = Set<String>.from(state.masteredIds);

    results.forEach((qid, isCorrect) {
      if (isCorrect) {
        nextWrong.remove(qid);
        nextMastered.add(qid);
      } else {
        nextWrong[qid] = (nextWrong[qid] ?? 0) + 1;
        nextMastered.remove(qid);
      }
    });

    state = state.copyWith(wrongCounts: nextWrong, masteredIds: nextMastered);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyWrongMap, jsonEncode(nextWrong));
    await prefs.setStringList(_keyMasteredIds, nextMastered.toList());
  }

  Future<void> recordPaperResult(JlptPaperResult result) async {
    final nextPapers = Map<String, JlptPaperResult>.from(state.paperResults);
    nextPapers[result.paperId] = result;
    state = state.copyWith(paperResults: nextPapers);

    final encoded = nextPapers.map((k, v) => MapEntry(k, v.toJson()));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyPaperResults, jsonEncode(encoded));
  }

  Future<void> removeWrong(String questionId) async {
    final nextWrong = Map<String, int>.from(state.wrongCounts)
      ..remove(questionId);
    state = state.copyWith(wrongCounts: nextWrong);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyWrongMap, jsonEncode(nextWrong));
  }
}

final jlptProgressProvider =
    NotifierProvider<JlptProgressNotifier, JlptProgressState>(
      JlptProgressNotifier.new,
    );

/// 题库状态（支持本地打包 assets/data/jlpt_bank.json + 远程 JSON 自动更新缓存）
class JlptBankState {
  final List<JlptQuestion> questions;
  final String version;
  final String remoteUrl;
  final DateTime? lastSyncedAt;
  final bool isSyncing;
  final String? syncMessage;

  const JlptBankState({
    required this.questions,
    this.version = '1.0.0',
    this.remoteUrl = '',
    this.lastSyncedAt,
    this.isSyncing = false,
    this.syncMessage,
  });

  JlptBankState copyWith({
    List<JlptQuestion>? questions,
    String? version,
    String? remoteUrl,
    DateTime? lastSyncedAt,
    bool? isSyncing,
    String? syncMessage,
  }) {
    return JlptBankState(
      questions: questions ?? this.questions,
      version: version ?? this.version,
      remoteUrl: remoteUrl ?? this.remoteUrl,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      isSyncing: isSyncing ?? this.isSyncing,
      syncMessage: syncMessage,
    );
  }

  int countForLevel(String level) =>
      questions.where((q) => q.level == level).length;

  /// 获取某级别下全部套卷（严格按 level 隔离，题序固定：词汇 -> 语法 -> 阅读 -> 听力）
  List<JlptPaperInfo> papersForLevel(String level) {
    final grouped = <String, List<JlptQuestion>>{};
    for (final q in questions) {
      if (q.level != level) continue;
      grouped.putIfAbsent(q.paperId, () => []).add(q);
    }

    final papers = grouped.entries.map((entry) {
      final list = List<JlptQuestion>.from(entry.value)
        ..sort((a, b) {
          final byCat = a.category.examOrder.compareTo(b.category.examOrder);
          if (byCat != 0) return byCat;
          return a.id.compareTo(b.id);
        });

      final counts = <JlptCategory, int>{
        for (final cat in JlptCategory.values) cat: 0,
      };
      var minutes = 0;
      for (final q in list) {
        counts[q.category] = (counts[q.category] ?? 0) + 1;
        minutes +=
            (q.category == JlptCategory.reading ||
                q.category == JlptCategory.listening)
            ? 2
            : 1;
      }

      return JlptPaperInfo(
        level: level,
        paperId: entry.key,
        title: list.first.examSession,
        questions: list,
        countsByCategory: counts,
        recommendedMinutes: minutes.clamp(10, 120),
      );
    }).toList();

    papers.sort((a, b) {
      final aIsMock = a.title.contains('模拟卷');
      final bIsMock = b.title.contains('模拟卷');
      if (aIsMock != bIsMock) return aIsMock ? -1 : 1;
      return a.title.compareTo(b.title);
    });
    return papers;
  }

  List<JlptQuestion> questionsForPaper({
    required String level,
    required String paperId,
  }) {
    final list = questions
        .where((q) => q.level == level && q.paperId == paperId)
        .toList();
    list.sort((a, b) {
      final byCat = a.category.examOrder.compareTo(b.category.examOrder);
      if (byCat != 0) return byCat;
      return a.id.compareTo(b.id);
    });
    return list;
  }

  List<JlptQuestion> questionsForLevelSection({
    required String level,
    required JlptCategory category,
    String? paperId,
  }) {
    final list = questions.where((q) {
      if (q.level != level) return false;
      if (q.category != category) return false;
      if (paperId != null && paperId.isNotEmpty && q.paperId != paperId) {
        return false;
      }
      return true;
    }).toList();
    list.sort((a, b) => a.id.compareTo(b.id));
    return list;
  }

  List<String> sessionsForLevel(String level) {
    final set = questions
        .where((q) => q.level == level)
        .map((q) => q.examSession)
        .toSet()
        .toList();
    set.sort((a, b) => b.compareTo(a));
    return set;
  }

  List<JlptQuestion> filter({
    required String level,
    String? examSession,
    String? paperId,
    JlptCategory? category,
    Set<String>? onlyIds,
  }) {
    return questions.where((q) {
      if (q.level != level) return false;
      if (paperId != null && paperId.isNotEmpty && q.paperId != paperId) {
        return false;
      }
      if (examSession != null &&
          examSession != '全部真题' &&
          examSession != '全部题组' &&
          q.examSession != examSession) {
        return false;
      }
      if (category != null && q.category != category) return false;
      if (onlyIds != null && !onlyIds.contains(q.id)) return false;
      return true;
    }).toList();
  }
}

class JlptBankNotifier extends Notifier<JlptBankState> {
  static const List<String> levels = ['N5', 'N4', 'N3', 'N2', 'N1'];
  static const String _assetBankPath = 'assets/data/jlpt_bank.json';
  static const String _keyCachedJson = 'jlpt_cached_bank_json_v1';
  static const String _keyVersion = 'jlpt_cached_bank_version_v1';
  static const String _keyRemoteUrl = 'jlpt_remote_bank_url_v1';
  static const String _keyLastSynced = 'jlpt_last_synced_ms_v1';

  List<JlptQuestion> _bundledQuestions = _seedQuestions;

  @override
  JlptBankState build() {
    _init();
    return const JlptBankState(questions: []);
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    final cachedRaw = prefs.getString(_keyCachedJson);
    var version = prefs.getString(_keyVersion) ?? '1.0.0';
    final remoteUrl = prefs.getString(_keyRemoteUrl) ?? '';
    final lastSyncedMs = prefs.getInt(_keyLastSynced);
    final lastSynced = lastSyncedMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(lastSyncedMs);

    // 1. 优先加载 assets/data/jlpt_bank.json；仅在其为空/缺失时回退内置兜底题（避免混入单题场次）
    final assetResult = await _loadAssetBank();
    _bundledQuestions = assetResult.questions.isNotEmpty
        ? assetResult.questions
        : _seedQuestions;
    if (assetResult.version != null &&
        assetResult.version!.isNotEmpty &&
        cachedRaw == null) {
      version = assetResult.version!;
    }

    // 2. 合并远程缓存题库
    var loaded = _bundledQuestions;
    if (cachedRaw != null && cachedRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(cachedRaw) as List<dynamic>;
        final remoteList = decoded
            .whereType()
            .map((e) => JlptQuestion.fromJson(Map<String, dynamic>.from(e)))
            .where((q) => q.id.isNotEmpty && q.options.isNotEmpty)
            .toList();
        loaded = _mergeQuestions(_bundledQuestions, remoteList);
      } catch (_) {}
    }

    state = state.copyWith(
      questions: loaded,
      version: version,
      remoteUrl: remoteUrl,
      lastSyncedAt: lastSynced,
    );

    if (remoteUrl.isNotEmpty) {
      final shouldAutoSync =
          lastSynced == null ||
          DateTime.now().difference(lastSynced).inHours >= 24;
      if (shouldAutoSync) {
        await syncFromRemote();
      }
    }
  }

  Future<({List<JlptQuestion> questions, String? version})>
  _loadAssetBank() async {
    try {
      final rawText = await rootBundle.loadString(_assetBankPath);
      if (rawText.trim().isEmpty) {
        return (questions: const <JlptQuestion>[], version: null);
      }
      final body = jsonDecode(rawText);
      String? assetVersion;
      List<dynamic> rawList;

      if (body is Map) {
        assetVersion = body['version']?.toString();
        rawList = (body['questions'] as List<dynamic>?) ?? const [];
      } else if (body is List) {
        rawList = body;
      } else {
        return (questions: const <JlptQuestion>[], version: null);
      }

      final parsed = rawList
          .whereType()
          .map((e) => JlptQuestion.fromJson(Map<String, dynamic>.from(e)))
          .where((q) => q.id.isNotEmpty && q.options.isNotEmpty)
          .toList();
      return (questions: parsed, version: assetVersion);
    } catch (_) {
      return (questions: const <JlptQuestion>[], version: null);
    }
  }

  Future<void> setRemoteUrl(String url) async {
    final trimmed = url.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyRemoteUrl, trimmed);
    state = state.copyWith(remoteUrl: trimmed);
  }

  Future<bool> syncFromRemote({String? overrideUrl}) async {
    final targetUrl = (overrideUrl ?? state.remoteUrl).trim();
    if (targetUrl.isEmpty) {
      state = state.copyWith(syncMessage: '请先设置远程题库 JSON 地址');
      return false;
    }

    state = state.copyWith(isSyncing: true, syncMessage: '正在检查最新题库...');
    try {
      final response = await http
          .get(Uri.parse(targetUrl))
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        state = state.copyWith(
          isSyncing: false,
          syncMessage: '更新失败（HTTP ${response.statusCode}）',
        );
        return false;
      }

      final body = jsonDecode(utf8.decode(response.bodyBytes));
      String nextVersion = state.version;
      List<dynamic> rawList;

      if (body is Map<String, dynamic>) {
        nextVersion = (body['version'] as String?) ?? nextVersion;
        rawList = (body['questions'] as List<dynamic>?) ?? const [];
      } else if (body is List<dynamic>) {
        rawList = body;
      } else {
        throw const FormatException('不支持的 JSON 结构');
      }

      final parsed = rawList
          .whereType()
          .map((e) => JlptQuestion.fromJson(Map<String, dynamic>.from(e)))
          .where((q) => q.id.isNotEmpty && q.options.isNotEmpty)
          .toList();
      final merged = _mergeQuestions(_bundledQuestions, parsed);
      final now = DateTime.now();

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _keyCachedJson,
        jsonEncode(parsed.map((e) => e.toJson()).toList()),
      );
      await prefs.setString(_keyVersion, nextVersion);
      await prefs.setString(_keyRemoteUrl, targetUrl);
      await prefs.setInt(_keyLastSynced, now.millisecondsSinceEpoch);

      state = state.copyWith(
        questions: merged,
        version: nextVersion,
        remoteUrl: targetUrl,
        lastSyncedAt: now,
        isSyncing: false,
        syncMessage: '已同步 ${parsed.length} 道远程题目（版本 $nextVersion）',
      );
      return true;
    } catch (e) {
      state = state.copyWith(isSyncing: false, syncMessage: '同步失败：$e');
      return false;
    }
  }

  List<JlptQuestion> _mergeQuestions(
    List<JlptQuestion> base,
    List<JlptQuestion> incoming,
  ) {
    final map = <String, JlptQuestion>{};
    for (final q in base) {
      map[q.id] = q;
    }
    for (final q in incoming) {
      map[q.id] = q;
    }
    return map.values.toList();
  }

  static const List<JlptQuestion> _seedQuestions = [
    JlptQuestion(
      id: 'n5_seed_v01',
      level: 'N5',
      paperId: 'n5_seed',
      examSession: '示例模拟卷',
      category: JlptCategory.vocab,
      prompt: 'まいあさ 7じに （  ）ます。',
      options: ['おき', 'ね', 'あるき', 'のみ'],
      correctIndex: 0,
      explanation: '「起きます（おきます）」表示“起床”。句意：每天早上7点起床。',
      grammarPoint: '起きます（おきます）',
      usage: '表示早上醒来起身，是一段动词（二类动词）。',
      exampleSentence: 'あしたは 6じに おきます。（明天6点起床。）',
    ),
    JlptQuestion(
      id: 'n3_seed_g01',
      level: 'N3',
      paperId: 'n3_seed',
      examSession: '示例模拟卷',
      category: JlptCategory.grammar,
      prompt: '日本に来てから、もう三年になる（  ）、まだ敬語がうまく使えない。',
      options: ['のに', 'ので', 'から', 'ため'],
      correctIndex: 0,
      explanation: '前后构成意外转折，“明明已经三年了却还用不好敬语”，选「のに」。',
      grammarPoint: '～のに',
      connection: '动词/い形容词普通形 + のに；な形容词词干/名词 + な + のに',
      usage: '表示与前项预期相反的结果。',
    ),
    JlptQuestion(
      id: 'n2_seed_g01',
      level: 'N2',
      paperId: 'n2_seed',
      examSession: '示例模拟卷',
      category: JlptCategory.grammar,
      prompt: '彼は忙しい（  ）、毎週欠かさずボランティア活動に参加している。',
      options: ['にもかかわらず', 'にあたって', 'に際して', 'をもとに'],
      correctIndex: 0,
      explanation: '「にもかかわらず」表示强烈的逆接“尽管……却……”。',
      grammarPoint: '～にもかかわらず',
    ),
  ];
}

final jlptBankProvider = NotifierProvider<JlptBankNotifier, JlptBankState>(
  JlptBankNotifier.new,
);