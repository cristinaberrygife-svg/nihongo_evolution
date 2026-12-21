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
    final k = key.trim().toLowerCase();
    if (k.contains('listen') || k.contains('聴') || k.contains('听')) {
      return JlptCategory.listening;
    }
    if (k.contains('read') || k.contains('読') || k.contains('阅')) {
      return JlptCategory.reading;
    }
    if (k.contains('gram') || k.contains('文') || k.contains('语')) {
      return JlptCategory.grammar;
    }
    if (k.contains('vocab') || k.contains('語') || k.contains('词')) {
      return JlptCategory.vocab;
    }
    return JlptCategory.values.firstWhere(
      (e) => e.name == k,
      orElse: () => JlptCategory.vocab,
    );
  }
}

class JlptAudioTurn {
  final String role; // male / female / narrator
  final String text;

  const JlptAudioTurn({required this.role, required this.text});

  factory JlptAudioTurn.fromJson(Map<String, dynamic> json) {
    final rawRole = (json['role'] ?? 'female').toString().trim().toLowerCase();
    final role = (rawRole == 'male' || rawRole.contains('男') || rawRole == 'b')
        ? 'male'
        : ((rawRole == 'narrator' ||
                  rawRole.contains('旁') ||
                  rawRole.contains('質') ||
                  rawRole.contains('問'))
              ? 'narrator'
              : 'female');
    return JlptAudioTurn(
      role: role,
      text: (json['text'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toJson() => {'role': role, 'text': text};
}

class JlptImportResult {
  final bool ok;
  final String message;
  final String? level;
  final String? paperId;
  final String? title;
  final int importedCount;
  final int skippedCount;
  final Map<JlptCategory, int> countsByCategory;

  const JlptImportResult({
    required this.ok,
    required this.message,
    this.level,
    this.paperId,
    this.title,
    this.importedCount = 0,
    this.skippedCount = 0,
    this.countsByCategory = const {},
  });
}

class JlptQuestion {
  static final RegExp _optionPrefixRe = RegExp(
    r'^[A-Da-d1-4]\s*[:：\.、\)]\s*',
  );
  static final RegExp _turnSplitRe = RegExp(
    r'(?=(?:男|女|男性|女性|男声|女声|質問|旁白|ナレーター|A|B)\s*[：:])',
  );
  static final RegExp _turnMatchRe = RegExp(r'^([^：:]+)[：:]\s*(.+)$');

  final String id;
  final String level; // N5, N4, N3, N2, N1
  final String paperId;
  final String examSession;
  final JlptCategory category;
  final String? subType;
  final String? passage;
  final String? audioScript;
  final List<JlptAudioTurn>? audioTurns;
  final String? audioUrl;
  final String prompt;
  final List<String> options;
  final int correctIndex;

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

  static List<JlptAudioTurn>? parseTurnsFromScript(String? script) {
    if (script == null || script.trim().isEmpty) return null;
    final parts = script
        .split(_turnSplitRe)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.isEmpty) return null;

    final turns = <JlptAudioTurn>[];
    for (final p in parts) {
      final m = _turnMatchRe.firstMatch(p);
      if (m != null) {
        final rawRole = m.group(1)!.trim();
        final txt = m.group(2)!.trim();
        if (txt.isEmpty) continue;
        final role = (rawRole.contains('男') || rawRole == 'B')
            ? 'male'
            : ((rawRole.contains('質') ||
                      rawRole.contains('旁') ||
                      rawRole.contains('ナレ'))
                  ? 'narrator'
                  : 'female');
        turns.add(JlptAudioTurn(role: role, text: txt));
      } else {
        turns.add(JlptAudioTurn(role: 'female', text: p));
      }
    }
    return turns.isEmpty ? null : turns;
  }

  static String? buildScriptFromTurns(List<JlptAudioTurn>? turns) {
    if (turns == null || turns.isEmpty) return null;
    return turns
        .map((t) {
          final label = t.role == 'male'
              ? '男'
              : (t.role == 'narrator' ? '質問' : '女');
          return '$label：${t.text}';
        })
        .join('\n');
  }

  static int parseCorrectIndex(dynamic raw, int optionCount) {
    if (optionCount <= 0) return 0;
    int idx = 0;
    if (raw is num) {
      idx = raw.toInt();
    } else if (raw is String) {
      final s = raw.trim().toUpperCase();
      final asInt = int.tryParse(s);
      if (asInt != null) {
        idx = asInt;
      } else if (s.startsWith('A')) {
        idx = 0;
      } else if (s.startsWith('B')) {
        idx = 1;
      } else if (s.startsWith('C')) {
        idx = 2;
      } else if (s.startsWith('D')) {
        idx = 3;
      }
    }
    return idx.clamp(0, optionCount - 1);
  }

  factory JlptQuestion.fromJson(Map<String, dynamic> json) {
    final level = (json['level'] ?? 'N5').toString().trim().toUpperCase();
    final examSession =
        ((json['examSession'] ?? json['paperTitle'] ?? json['title'])
                    as String? ??
                '精选模拟')
            .trim();
    final rawPaperId = json['paperId']?.toString().trim() ?? '';
    final effectivePaperId = rawPaperId.isNotEmpty
        ? rawPaperId
        : '${level.toLowerCase()}_$examSession';

    final rawOptions = (json['options'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim().replaceFirst(_optionPrefixRe, '').trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final safeIndex = parseCorrectIndex(
      json['correctIndex'] ?? json['answerIndex'] ?? json['answer'],
      rawOptions.length,
    );

    final rawTurns = json['audioTurns'] ?? json['audio_turns'];
    List<JlptAudioTurn>? parsedTurns = rawTurns is List
        ? rawTurns
              .whereType()
              .map((e) => JlptAudioTurn.fromJson(Map<String, dynamic>.from(e)))
              .where((t) => t.text.isNotEmpty)
              .toList()
        : null;
    if (parsedTurns != null && parsedTurns.isEmpty) parsedTurns = null;

    var script = (json['audioScript'] ?? json['audio_script']) as String?;
    if (script != null && script.trim().isEmpty) script = null;
    if (parsedTurns != null && script == null) {
      script = buildScriptFromTurns(parsedTurns);
    } else if (parsedTurns == null && script != null) {
      parsedTurns = parseTurnsFromScript(script);
    }

    final rawAudioUrl = (json['audioUrl'] ?? json['audio_url'])
        ?.toString()
        .trim();

    return JlptQuestion(
      id: (json['id'] ?? '').toString().trim(),
      level: level,
      paperId: effectivePaperId,
      examSession: examSession.isEmpty ? '精选模拟' : examSession,
      category: JlptCategory.fromKey(
        (json['category'] ?? 'vocab').toString(),
      ),
      subType: json['subType'] as String?,
      passage: json['passage'] as String?,
      audioScript: script,
      audioTurns: parsedTurns,
      audioUrl: (rawAudioUrl == null || rawAudioUrl.isEmpty)
          ? null
          : rawAudioUrl,
      prompt: (json['prompt'] ?? json['question'] ?? '').toString().trim(),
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

class JlptBankState {
  final List<JlptQuestion> questions;
  final List<JlptQuestion> localImportedQuestions;
  final Set<String> localImportedPaperIds;
  final String version;
  final String remoteUrl;
  final DateTime? lastSyncedAt;
  final bool isSyncing;
  final String? syncMessage;

  const JlptBankState({
    required this.questions,
    this.localImportedQuestions = const [],
    this.localImportedPaperIds = const {},
    this.version = '1.0.0',
    this.remoteUrl = '',
    this.lastSyncedAt,
    this.isSyncing = false,
    this.syncMessage,
  });

  JlptBankState copyWith({
    List<JlptQuestion>? questions,
    List<JlptQuestion>? localImportedQuestions,
    Set<String>? localImportedPaperIds,
    String? version,
    String? remoteUrl,
    DateTime? lastSyncedAt,
    bool? isSyncing,
    String? syncMessage,
  }) {
    return JlptBankState(
      questions: questions ?? this.questions,
      localImportedQuestions:
          localImportedQuestions ?? this.localImportedQuestions,
      localImportedPaperIds:
          localImportedPaperIds ?? this.localImportedPaperIds,
      version: version ?? this.version,
      remoteUrl: remoteUrl ?? this.remoteUrl,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      isSyncing: isSyncing ?? this.isSyncing,
      syncMessage: syncMessage,
    );
  }

  List<({String paperId, String level, String title, int count})>
  get importedPapers {
    final map = <String, ({String level, String title, int count})>{};
    for (final q in localImportedQuestions) {
      final prev = map[q.paperId];
      if (prev == null) {
        map[q.paperId] = (level: q.level, title: q.examSession, count: 1);
      } else {
        map[q.paperId] = (
          level: prev.level,
          title: prev.title,
          count: prev.count + 1,
        );
      }
    }
    final list = map.entries
        .map(
          (e) => (
            paperId: e.key,
            level: e.value.level,
            title: e.value.title,
            count: e.value.count,
          ),
        )
        .toList();
    list.sort((a, b) => b.title.compareTo(a.title));
    return list;
  }

  int countForLevel(String level) =>
      questions.where((q) => q.level == level).length;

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
      final aLocal = localImportedPaperIds.contains(a.paperId);
      final bLocal = localImportedPaperIds.contains(b.paperId);
      if (aLocal != bLocal) return aLocal ? -1 : 1;
      final aIsMock = a.title.contains('模拟卷') || a.title.contains('套卷');
      final bIsMock = b.title.contains('模拟卷') || b.title.contains('套卷');
      if (aIsMock != bIsMock) return aIsMock ? -1 : 1;
      return b.title.compareTo(a.title);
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
  static const String _keyLocalImportedJson = 'jlpt_local_imported_json_v1';
  static const String _keyVersion = 'jlpt_cached_bank_version_v1';
  static const String _keyRemoteUrl = 'jlpt_remote_bank_url_v1';
  static const String _keyLastSynced = 'jlpt_last_synced_ms_v1';

  List<JlptQuestion> _bundledQuestions = _seedQuestions;
  List<JlptQuestion> _remoteQuestions = const [];
  List<JlptQuestion> _localImportedQuestions = const [];

  @override
  JlptBankState build() {
    _init();
    return const JlptBankState(questions: []);
  }

  String _shortHash(String input) {
    var h = 5381;
    for (final code in utf8.encode(input)) {
      h = ((h * 33) ^ code) & 0x7fffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  void _rebuildMerged({
    String? version,
    String? remoteUrl,
    DateTime? lastSyncedAt,
    bool? isSyncing,
    String? syncMessage,
  }) {
    final afterRemote = _mergeQuestions(_bundledQuestions, _remoteQuestions);
    final merged = _mergeQuestions(afterRemote, _localImportedQuestions);
    final localPaperIds = _localImportedQuestions
        .map((q) => q.paperId)
        .toSet();

    state = state.copyWith(
      questions: merged,
      localImportedQuestions: List<JlptQuestion>.unmodifiable(
        _localImportedQuestions,
      ),
      localImportedPaperIds: Set<String>.unmodifiable(localPaperIds),
      version: version ?? state.version,
      remoteUrl: remoteUrl ?? state.remoteUrl,
      lastSyncedAt: lastSyncedAt ?? state.lastSyncedAt,
      isSyncing: isSyncing ?? state.isSyncing,
      syncMessage: syncMessage,
    );
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    final cachedRaw = prefs.getString(_keyCachedJson);
    final localRaw = prefs.getString(_keyLocalImportedJson);
    var version = prefs.getString(_keyVersion) ?? '1.0.0';
    final remoteUrl = prefs.getString(_keyRemoteUrl) ?? '';
    final lastSyncedMs = prefs.getInt(_keyLastSynced);
    final lastSynced = lastSyncedMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(lastSyncedMs);

    final assetResult = await _loadAssetBank();
    _bundledQuestions = assetResult.questions.isNotEmpty
        ? assetResult.questions
        : _seedQuestions;
    if (assetResult.version != null &&
        assetResult.version!.isNotEmpty &&
        cachedRaw == null) {
      version = assetResult.version!;
    }

    if (cachedRaw != null && cachedRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(cachedRaw) as List<dynamic>;
        _remoteQuestions = decoded
            .whereType()
            .map((e) => JlptQuestion.fromJson(Map<String, dynamic>.from(e)))
            .where((q) => q.id.isNotEmpty && q.options.isNotEmpty)
            .toList();
      } catch (_) {}
    }

    if (localRaw != null && localRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(localRaw) as List<dynamic>;
        _localImportedQuestions = decoded
            .whereType()
            .map((e) => JlptQuestion.fromJson(Map<String, dynamic>.from(e)))
            .where((q) => q.id.isNotEmpty && q.options.isNotEmpty)
            .toList();
      } catch (_) {}
    }

    _rebuildMerged(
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

  dynamic _extractJsonPayload(String rawText) {
    final cleaned = rawText.replaceAll('\uFEFF', '').trim();
    if (cleaned.isEmpty) {
      throw const FormatException('粘贴内容为空');
    }

    final candidates = <String>[];
    final fenceRe = RegExp(r'```(?:json)?\s*([\s\S]*?)\s*```', caseSensitive: false);
    for (final m in fenceRe.allMatches(cleaned)) {
      final body = (m.group(1) ?? '').trim();
      if (body.contains('{') || body.contains('[')) {
        candidates.add(body);
      }
    }
    candidates.sort((a, b) => b.length.compareTo(a.length));
    candidates.add(cleaned);

    for (final cand in candidates) {
      final objStart = cand.indexOf('{');
      final objEnd = cand.lastIndexOf('}');
      final arrStart = cand.indexOf('[');
      final arrEnd = cand.lastIndexOf(']');

      final slices = <String>[];
      if (objStart != -1 && objEnd > objStart) {
        slices.add(cand.substring(objStart, objEnd + 1));
      }
      if (arrStart != -1 && arrEnd > arrStart) {
        slices.add(cand.substring(arrStart, arrEnd + 1));
      }
      slices.sort((a, b) => b.length.compareTo(a.length));

      for (final s in slices) {
        try {
          return jsonDecode(s);
        } catch (_) {
          // 容错去除模型偶发的尾逗号
          final noTrailing = s.replaceAll(RegExp(r',\s*([}\]])'), r'$1');
          try {
            return jsonDecode(noTrailing);
          } catch (_) {}
        }
      }
    }
    throw const FormatException(
      '未识别到完整的 JSON，请确认 Gemini 回复没有中断，并完整复制后再粘贴。',
    );
  }

  Future<JlptImportResult> importFromRawText(
    String rawText, {
    String? overrideLevel,
    String? overrideTitle,
  }) async {
    dynamic payload;
    try {
      payload = _extractJsonPayload(rawText);
    } catch (e) {
      return JlptImportResult(
        ok: false,
        message: e is FormatException ? e.message : '解析失败：$e',
      );
    }

    String? metaLevel;
    String? metaTitle;
    String? metaPaperId;
    List<dynamic> rawList;

    if (payload is Map) {
      metaLevel = payload['level']?.toString().trim().toUpperCase();
      metaTitle = (payload['paperTitle'] ??
              payload['examSession'] ??
              payload['title'])
          ?.toString()
          .trim();
      metaPaperId = payload['paperId']?.toString().trim();
      rawList = (payload['questions'] as List<dynamic>?) ?? const [];
    } else if (payload is List) {
      rawList = payload;
    } else {
      return const JlptImportResult(ok: false, message: 'JSON 结构不支持，须为对象或题目数组。');
    }

    if (rawList.isEmpty) {
      return const JlptImportResult(
        ok: false,
        message: '未找到 questions 题目列表，请检查粘贴内容。',
      );
    }

    final now = DateTime.now();
    final mm = now.month.toString().padLeft(2, '0');
    final dd = now.day.toString().padLeft(2, '0');
    final hh = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');

    final userLevel = overrideLevel?.trim().toUpperCase();
    final effectiveLevel = (userLevel != null && levels.contains(userLevel))
        ? userLevel
        : ((metaLevel != null && levels.contains(metaLevel))
              ? metaLevel
              : 'N3');

    final userTitle = overrideTitle?.trim();
    final effectiveTitle = (userTitle != null && userTitle.isNotEmpty)
        ? userTitle
        : ((metaTitle != null && metaTitle.isNotEmpty)
              ? metaTitle
              : 'AI套卷 $mm-$dd $hh:$min');

    final effectivePaperId =
        (userTitle != null && userTitle.isNotEmpty) ||
            metaPaperId == null ||
            metaPaperId.isEmpty
        ? 'local_${effectiveLevel.toLowerCase()}_${_shortHash('$effectiveLevel|$effectiveTitle')}'
        : 'local_${metaPaperId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}';

    final imported = <JlptQuestion>[];
    final counts = <JlptCategory, int>{};
    var skipped = 0;

    for (final rawItem in rawList) {
      if (rawItem is! Map) {
        skipped++;
        continue;
      }
      final map = Map<String, dynamic>.from(rawItem);
      map['level'] = effectiveLevel;
      map['examSession'] = effectiveTitle;
      map['paperId'] = effectivePaperId;
      map['source'] = 'mobile_gemini';

      final q = JlptQuestion.fromJson(map);
      if (q.prompt.isEmpty || q.options.length < 2) {
        skipped++;
        continue;
      }

      // 基于题目内容生成稳定 ID，方便同卷名分批追加且自动去重
      final finalId =
          '${effectivePaperId}_${q.category.name[0]}_${_shortHash('${q.category.name}|${q.prompt}|${q.audioScript ?? ''}')}';
      final normalized = JlptQuestion(
        id: finalId,
        level: effectiveLevel,
        paperId: effectivePaperId,
        examSession: effectiveTitle,
        category: q.category,
        subType: q.subType,
        passage: q.passage,
        audioScript: q.audioScript,
        audioTurns: q.audioTurns,
        audioUrl: q.audioUrl,
        prompt: q.prompt,
        options: q.options,
        correctIndex: q.correctIndex,
        explanation: q.explanation,
        grammarPoint: q.grammarPoint,
        connection: q.connection,
        usage: q.usage,
        similarComparison: q.similarComparison,
        exampleSentence: q.exampleSentence,
        qaStatus: 'mobile_imported',
        source: 'mobile_gemini',
      );
      imported.add(normalized);
      counts[normalized.category] = (counts[normalized.category] ?? 0) + 1;
    }

    if (imported.isEmpty) {
      return JlptImportResult(
        ok: false,
        message: '识别到 ${rawList.length} 项，但没有包含有效题干和选项的题目。',
        skippedCount: skipped,
      );
    }

    _localImportedQuestions = _mergeQuestions(_localImportedQuestions, imported);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _keyLocalImportedJson,
      jsonEncode(_localImportedQuestions.map((e) => e.toJson()).toList()),
    );
    _rebuildMerged();

    final summary = JlptCategory.values
        .where((c) => (counts[c] ?? 0) > 0)
        .map((c) => '${c.label} ${counts[c]}')
        .join(' / ');
    final skipText = skipped > 0 ? '（跳过异常项 $skipped 条）' : '';

    return JlptImportResult(
      ok: true,
      message:
          '已导入 $effectiveLevel · $effectiveTitle（本次 ${imported.length} 题：$summary）$skipText',
      level: effectiveLevel,
      paperId: effectivePaperId,
      title: effectiveTitle,
      importedCount: imported.length,
      skippedCount: skipped,
      countsByCategory: counts,
    );
  }

  Future<void> deleteImportedPaper(String paperId) async {
    _localImportedQuestions = _localImportedQuestions
        .where((q) => q.paperId != paperId)
        .toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _keyLocalImportedJson,
      jsonEncode(_localImportedQuestions.map((e) => e.toJson()).toList()),
    );
    _rebuildMerged();
  }

  String exportLocalImportedJson() {
    return const JsonEncoder.withIndent('  ').convert({
      'version': DateTime.now().toIso8601String().substring(0, 10),
      'questions': _localImportedQuestions.map((e) => e.toJson()).toList(),
    });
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

      _remoteQuestions = rawList
          .whereType()
          .map((e) => JlptQuestion.fromJson(Map<String, dynamic>.from(e)))
          .where((q) => q.id.isNotEmpty && q.options.isNotEmpty)
          .toList();
      final now = DateTime.now();

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _keyCachedJson,
        jsonEncode(_remoteQuestions.map((e) => e.toJson()).toList()),
      );
      await prefs.setString(_keyVersion, nextVersion);
      await prefs.setString(_keyRemoteUrl, targetUrl);
      await prefs.setInt(_keyLastSynced, now.millisecondsSinceEpoch);

      _rebuildMerged(
        version: nextVersion,
        remoteUrl: targetUrl,
        lastSyncedAt: now,
        isSyncing: false,
        syncMessage: '已同步 ${_remoteQuestions.length} 道远程题目（版本 $nextVersion）',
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