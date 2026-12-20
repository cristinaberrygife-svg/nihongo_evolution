import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

enum JlptCategory {
  vocab('文字词汇'),
  grammar('语法'),
  reading('阅读'),
  listening('听力');

  final String label;
  const JlptCategory(this.label);

  static JlptCategory fromKey(String key) {
    return JlptCategory.values.firstWhere(
      (e) => e.name == key,
      orElse: () => JlptCategory.vocab,
    );
  }
}

class JlptQuestion {
  final String id;
  final String level; // N5, N4, N3, N2, N1
  final String examSession; // 如：2024年7月、精选模拟
  final JlptCategory category;
  final String? passage; // 阅读短文
  final String? audioScript; // 听力原文（可配合 TTS 朗读与错后查看）
  final String? audioUrl; // 预留远程真题音频链接
  final String prompt;
  final List<String> options;
  final int correctIndex;

  // 基础解析 + 语法/考点深度拆解
  final String explanation;
  final String? grammarPoint; // 核心考点 / 语法词条
  final String? connection; // 接续方法
  final String? usage; // 正确用途与语境
  final String? similarComparison; // 易混语法/词汇辨析
  final String? exampleSentence; // 典型例句

  const JlptQuestion({
    required this.id,
    required this.level,
    required this.examSession,
    required this.category,
    this.passage,
    this.audioScript,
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
  });

  factory JlptQuestion.fromJson(Map<String, dynamic> json) {
    final rawOptions = (json['options'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();
    final rawIndex = (json['correctIndex'] as num?)?.toInt() ?? 0;
    final safeIndex = rawOptions.isEmpty
        ? 0
        : rawIndex.clamp(0, rawOptions.length - 1);

    return JlptQuestion(
      id: (json['id'] ?? '').toString(),
      level: (json['level'] ?? 'N5').toString(),
      examSession: (json['examSession'] as String?) ?? '精选模拟',
      category: JlptCategory.fromKey((json['category'] as String?) ?? 'vocab'),
      passage: json['passage'] as String?,
      audioScript: json['audioScript'] as String?,
      audioUrl: json['audioUrl'] as String?,
      prompt: (json['prompt'] ?? '').toString(),
      options: rawOptions,
      correctIndex: safeIndex,
      explanation: (json['explanation'] as String?) ?? '',
      grammarPoint: json['grammarPoint'] as String?,
      connection: json['connection'] as String?,
      usage: json['usage'] as String?,
      similarComparison: json['similarComparison'] as String?,
      exampleSentence: json['exampleSentence'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'level': level,
      'examSession': examSession,
      'category': category.name,
      'passage': passage,
      'audioScript': audioScript,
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
    };
  }
}

/// 错题本与刷题进度（本地持久化）
class JlptProgressState {
  /// questionId -> 答错次数（>0 表示在错题本中）
  final Map<String, int> wrongCounts;

  /// 已做对掌握的题目 ID
  final Set<String> masteredIds;

  const JlptProgressState({
    this.wrongCounts = const {},
    this.masteredIds = const {},
  });

  Set<String> get wrongIds => wrongCounts.keys.toSet();

  JlptProgressState copyWith({
    Map<String, int>? wrongCounts,
    Set<String>? masteredIds,
  }) {
    return JlptProgressState(
      wrongCounts: wrongCounts ?? this.wrongCounts,
      masteredIds: masteredIds ?? this.masteredIds,
    );
  }
}

class JlptProgressNotifier extends Notifier<JlptProgressState> {
  static const String _keyWrongMap = 'jlpt_wrong_counts_v2';
  static const String _keyMasteredIds = 'jlpt_mastered_question_ids_v2';

  @override
  JlptProgressState build() {
    _load();
    return const JlptProgressState();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final rawMap = prefs.getString(_keyWrongMap);
    final mastered = prefs.getStringList(_keyMasteredIds) ?? const [];

    final parsedWrong = <String, int>{};
    if (rawMap != null && rawMap.isNotEmpty) {
      final decoded = jsonDecode(rawMap) as Map<String, dynamic>;
      decoded.forEach((k, v) {
        if (v is int && v > 0) parsedWrong[k] = v;
      });
    }

    state = JlptProgressState(
      wrongCounts: parsedWrong,
      masteredIds: mastered.toSet(),
    );
  }

  Future<void> recordAnswer({
    required String questionId,
    required bool isCorrect,
  }) async {
    final nextWrong = Map<String, int>.from(state.wrongCounts);
    final nextMastered = Set<String>.from(state.masteredIds);

    if (isCorrect) {
      nextWrong.remove(questionId);
      nextMastered.add(questionId);
    } else {
      nextWrong[questionId] = (nextWrong[questionId] ?? 0) + 1;
      nextMastered.remove(questionId);
    }

    state = state.copyWith(wrongCounts: nextWrong, masteredIds: nextMastered);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyWrongMap, jsonEncode(nextWrong));
    await prefs.setStringList(_keyMasteredIds, nextMastered.toList());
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

/// 题库状态（支持本地内置题 + assets/data/jlpt_bank.json + 远程 JSON 自动更新缓存）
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

  /// 获取某个级别下的全部套题/年份列表（按名称倒序）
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
    JlptCategory? category,
    Set<String>? onlyIds,
  }) {
    return questions.where((q) {
      if (q.level != level) return false;
      if (examSession != null &&
          examSession != '全部真题' &&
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
    return const JlptBankState(questions: _seedQuestions);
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

    // 1. 优先加载本地打包的 assets/data/jlpt_bank.json，并与内置种子题合并
    final assetResult = await _loadAssetBank();
    _bundledQuestions = _mergeQuestions(_seedQuestions, assetResult.questions);
    if (assetResult.version != null &&
        assetResult.version!.isNotEmpty &&
        cachedRaw == null) {
      version = assetResult.version!;
    }

    // 2. 合并已缓存的远程题库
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
      } catch (_) {
        // 缓存损坏时自动回退到本地题库
      }
    }

    state = state.copyWith(
      questions: loaded,
      version: version,
      remoteUrl: remoteUrl,
      lastSyncedAt: lastSynced,
    );

    // 3. 若配置了远程题库地址且距上次同步超过 24 小时，自动后台更新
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
      // 尚未生成 assets/data/jlpt_bank.json 时静默回退到内置种子题
      return (questions: const <JlptQuestion>[], version: null);
    }
  }

  Future<void> setRemoteUrl(String url) async {
    final trimmed = url.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyRemoteUrl, trimmed);
    state = state.copyWith(remoteUrl: trimmed);
  }

  /// 从远程 JSON 拉取并合并最新题库
  /// 远程 JSON 格式：{"version": "2026.12", "questions": [ ... ]}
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
      map[q.id] = q; // 同 ID 题目优先覆盖，支持在线勘误
    }
    return map.values.toList();
  }

  /// 内置种子题库（兜底题，完整题库由 assets/data/jlpt_bank.json 提供）
  static const List<JlptQuestion> _seedQuestions = [
    // ===== N5 =====
    JlptQuestion(
      id: 'n5_2024_07_v01',
      level: 'N5',
      examSession: '2024年7月',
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
      id: 'n5_2024_07_g01',
      level: 'N5',
      examSession: '2024年7月',
      category: JlptCategory.grammar,
      prompt: 'えき（  ）ともだちを まちます。',
      options: ['で', 'に', 'へ', 'を'],
      correctIndex: 0,
      explanation: '动作发生的场所用助词「で」。“在车站等朋友”应为「駅で」。',
      grammarPoint: '场所名词 + で',
      connection: '表示场所的名词 + で + 动作动词',
      usage: '提示具体动作进行的地点（吃、喝、等、学习、工作等动态行为）。',
      similarComparison: '「に」用于表示静态存在（います／あります）或移动目的地；「で」用于动态动作的发生地。',
      exampleSentence: 'としょかんで べんきょうします。（在图书馆学习。）',
    ),
    JlptQuestion(
      id: 'n5_2024_07_r01',
      level: 'N5',
      examSession: '2024年7月',
      category: JlptCategory.reading,
      passage: 'わたしは まいにち バスで がっこうへ いきます。うちから がっこうまで 30ぷん かかります。きのうは あめでしたから、ちちの くるまで いきました。',
      prompt: 'きのう、どうやって がっこうへ いきましたか。',
      options: ['バスで いきました', 'あるいて いきました', 'ちちの くるまで いきました', 'でんしゃで いきました'],
      correctIndex: 2,
      explanation: '文中明确写到「きのうは あめでしたから、ちちの くるまで いきました」。',
    ),
    JlptQuestion(
      id: 'n5_2024_07_l01',
      level: 'N5',
      examSession: '2024年7月',
      category: JlptCategory.listening,
      audioScript: 'おとこのひと：すみません、えきは どこですか。おんなのひと：まっすぐ いって、ふたつめの かどを みぎに まがってください。ひだりがわに あります。',
      prompt: 'えきは どこに ありますか。',
      options: [
        'ひとつめの かどを みぎ',
        'ふたつめの かどを みぎ、ひだりがわ',
        'ふたつめの かどを ひだり',
        'まっすぐ いって みぎがわ',
      ],
      correctIndex: 1,
      explanation: '听力关键信息：ふたつめの かどを みぎに まがる（第二个拐角右转）→ ひだりがわに あります（在左侧）。',
      grammarPoint: '～て、～てください',
      connection: '动词て形 + ください',
      usage: '用于礼貌地请求或指路说明先后动作。',
    ),

    // ===== N3 =====
    JlptQuestion(
      id: 'n3_2024_07_g01',
      level: 'N3',
      examSession: '2024年7月',
      category: JlptCategory.grammar,
      prompt: '日本に来てから、もう三年になる（  ）、まだ敬語がうまく使えない。',
      options: ['のに', 'ので', 'から', 'ため'],
      correctIndex: 0,
      explanation: '前后构成意外转折，“明明已经三年了却还用不好敬语”，选「のに」。',
      grammarPoint: '～のに',
      connection: '动词/い形容词普通形 + のに；な形容词词干/名词 + な + のに',
      usage: '表示与前项预期相反的结果，常带有说话人的惊讶、遗憾或不满情绪。',
      similarComparison: '「のに」后项一般不能接命令、请求、意志等主观表达；而「けど／が」限制较少。',
      exampleSentence: '約束したのに、彼は来なかった。（明明约好了，他却没来。）',
    ),
    JlptQuestion(
      id: 'n3_2023_12_l01',
      level: 'N3',
      examSession: '2023年12月',
      category: JlptCategory.listening,
      audioScript: '女：あしたの会議、午後二時からでしたよね。男：あ、さっき部長から連絡があって、三時に変更になったんです。資料のコピーはもう終わっています。',
      prompt: 'あしたの会議は何時から始まりますか。',
      options: ['午後一時', '午後二時', '午後三時', '午後四時'],
      correctIndex: 2,
      explanation: '原定2点，但部长刚通知改为3点（三時に変更になった）。',
    ),

    // ===== N2 =====
    JlptQuestion(
      id: 'n2_2024_07_g01',
      level: 'N2',
      examSession: '2024年7月',
      category: JlptCategory.grammar,
      prompt: '彼は忙しい（  ）、毎週欠かさずボランティア活動に参加している。',
      options: ['にもかかわらず', 'にあたって', 'に際して', 'をもとに'],
      correctIndex: 0,
      explanation: '「にもかかわらず」表示强烈的逆接“尽管……却……”。',
      grammarPoint: '～にもかかわらず',
      connection: '动词/い形容词普通形 + にもかかわらず；な形容词词干/名词（+ である）+ にもかかわらず',
      usage: '书面语色彩较强，表示不受前项不利条件限制，后项依然发生了出人意料的结果。',
      similarComparison: '比「のに」更正式、书面；和「～ても」不同，「にもかかわらず」前项通常是既成事实而非假设。',
      exampleSentence: '大雨にもかかわらず、大勢の観客が集まった。（尽管下着大雨，还是聚集了很多观众。）',
    ),
    JlptQuestion(
      id: 'n2_2023_12_v01',
      level: 'N2',
      examSession: '2023年12月',
      category: JlptCategory.vocab,
      prompt: '新しいシステムを導入したことで、作業効率が大幅に（  ）した。',
      options: ['向上', '低下', '停滞', '放棄'],
      correctIndex: 0,
      explanation: '「向上（こうじょう）」意为“提高、提升”。导入新系统后作业效率大幅提升。',
      grammarPoint: '向上（こうじょう）',
      usage: '常与「効率・品質・レベル・意識」搭配，表示水平或质量朝好的方向提升。',
    ),

    // ===== N1 =====
    JlptQuestion(
      id: 'n1_2024_07_g01',
      level: 'N1',
      examSession: '2024年7月',
      category: JlptCategory.grammar,
      prompt: 'どれほど困難な課題で（  ）、最後までやり抜く覚悟がある。',
      options: ['あろうと', 'あるまいし', 'あれども', 'ありつつ'],
      correctIndex: 0,
      explanation: '「どれほど～（で）あろうと」表示让步条件“无论多么……都……”。',
      grammarPoint: '～（よう）と / ～であろうと',
      connection: '动词意志形 + と；い形容词「～かろうと」；な形容词词干/名词 + であろうと',
      usage: '书面语，常与「どんなに・どれほど・たとえ」呼应，强调无论前项条件如何极端，后项结论或决心都不变。',
      similarComparison: '「～あるまいし」意为“又不是……（责备语气）”；「～あれども」表既定事实转折，不表极端假设。',
      exampleSentence: 'たとえ失敗しようと、挑戦する価値はある。（即使失败，也值得挑战。）',
    ),
  ];
}

final jlptBankProvider = NotifierProvider<JlptBankNotifier, JlptBankState>(
  JlptBankNotifier.new,
);
