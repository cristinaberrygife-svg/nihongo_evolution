import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart' show rootBundle;

enum ReadingContentType {
  scenario('场景'),
  podcast('播客'),
  lecture('文化讲座');

  final String label;
  const ReadingContentType(this.label);

  static ReadingContentType fromKey(String key) {
    return ReadingContentType.values.firstWhere(
      (e) => e.name == key,
      orElse: () => ReadingContentType.scenario,
    );
  }
}

/// 词块级数据：支持 上行假名 + 中行原文 + 下行罗马音 + 重点词高亮
class ReadingToken {
  final String text; // 原文词块（如：使い方）
  final String kana; // 上方注音（纯假名或标点可为空字符串）
  final String romaji; // 下方罗马音
  final bool isKey; // 是否为核心高亮词

  const ReadingToken({
    required this.text,
    this.kana = '',
    this.romaji = '',
    this.isKey = false,
  });

  factory ReadingToken.fromJson(Map<String, dynamic> json) {
    return ReadingToken(
      text: (json['text'] as String?) ?? '',
      kana: (json['kana'] as String?) ?? '',
      romaji: (json['romaji'] as String?) ?? '',
      isKey: (json['isKey'] as bool?) ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'text': text,
        'kana': kana,
        'romaji': romaji,
        'isKey': isKey,
      };
}

class ReadingSentence {
  final String id;
  final String speaker; // 说话人角色名（如：先生、アンナ、店員）
  final List<ReadingToken> tokens; // 分词词块列表
  final String cn; // 中文翻译
  final String? note; // 精读语法/语感拆解
  final List<int> blankIndices; // 「练习」模式中挖空的词块下标

  const ReadingSentence({
    required this.id,
    required this.speaker,
    required this.tokens,
    required this.cn,
    this.note,
    this.blankIndices = const [],
  });

  String get jp => tokens.map((t) => t.text).join();

  factory ReadingSentence.fromJson(Map<String, dynamic> json) {
    return ReadingSentence(
      id: json['id'] as String,
      speaker: (json['speaker'] as String?) ?? '旁白',
      tokens: ((json['tokens'] as List<dynamic>?) ?? const [])
          .map((e) => ReadingToken.fromJson(e as Map<String, dynamic>))
          .toList(),
      cn: (json['cn'] as String?) ?? '',
      note: json['note'] as String?,
      blankIndices: ((json['blankIndices'] as List<dynamic>?) ?? const [])
          .map((e) => e as int)
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'speaker': speaker,
        'tokens': tokens.map((t) => t.toJson()).toList(),
        'cn': cn,
        'note': note,
        'blankIndices': blankIndices,
      };
}

class ReadingArticle {
  final String id;
  final String level; // N5, N4, N3, N2, N1
  final String subLevel; // 上 / 中 / 下
  final ReadingContentType contentType; // 场景 / 播客 / 文化讲座
  final List<String> tags; // 话题标签：初学者 / 生活 / 出行 / 留学行政 / 职场 / 文化
  final String title;
  final String summary;
  final int durationSeconds; // 预计跟读时长（秒）
  final int accentColorValue; // 封面主题色 ARGB
  final List<ReadingSentence> sentences;

  const ReadingArticle({
    required this.id,
    required this.level,
    required this.subLevel,
    required this.contentType,
    required this.tags,
    required this.title,
    required this.summary,
    required this.durationSeconds,
    required this.accentColorValue,
    required this.sentences,
  });

  String get levelBadge => '$level · $subLevel';

  factory ReadingArticle.fromJson(Map<String, dynamic> json) {
    return ReadingArticle(
      id: json['id'] as String,
      level: (json['level'] as String?) ?? 'N3',
      subLevel: (json['subLevel'] as String?) ?? '中',
      contentType: ReadingContentType.fromKey(
        (json['contentType'] as String?) ?? 'scenario',
      ),
      tags: ((json['tags'] as List<dynamic>?) ?? const []).cast<String>(),
      title: json['title'] as String,
      summary: (json['summary'] as String?) ?? '',
      durationSeconds: (json['durationSeconds'] as int?) ?? 60,
      accentColorValue: (json['accentColorValue'] as int?) ?? 0xFF5E4AE3,
      sentences: ((json['sentences'] as List<dynamic>?) ?? const [])
          .map((e) => ReadingSentence.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'level': level,
        'subLevel': subLevel,
        'contentType': contentType.name,
        'tags': tags,
        'title': title,
        'summary': summary,
        'durationSeconds': durationSeconds,
        'accentColorValue': accentColorValue,
        'sentences': sentences.map((s) => s.toJson()).toList(),
      };
}

/// 精读跟读进度、断点、收藏与学习偏好（本地持久化）
class ReadingProgressState {
  /// 学习偏好级别（'全部' 或 'N5'~'N1'）
  final String preferredLevel;

  /// articleId -> 当前学到第几句（从 0 开始）
  final Map<String, int> lastSentenceIndex;

  /// articleId -> 完整跟读完成次数
  final Map<String, int> completedCounts;

  /// 收藏的场景/文章 ID
  final Set<String> bookmarkedArticleIds;

  /// 最近学习记录（最新在最前面）
  final List<String> recentArticleIds;

  const ReadingProgressState({
    this.preferredLevel = '全部',
    this.lastSentenceIndex = const {},
    this.completedCounts = const {},
    this.bookmarkedArticleIds = const {},
    this.recentArticleIds = const [],
  });

  ReadingProgressState copyWith({
    String? preferredLevel,
    Map<String, int>? lastSentenceIndex,
    Map<String, int>? completedCounts,
    Set<String>? bookmarkedArticleIds,
    List<String>? recentArticleIds,
  }) {
    return ReadingProgressState(
      preferredLevel: preferredLevel ?? this.preferredLevel,
      lastSentenceIndex: lastSentenceIndex ?? this.lastSentenceIndex,
      completedCounts: completedCounts ?? this.completedCounts,
      bookmarkedArticleIds: bookmarkedArticleIds ?? this.bookmarkedArticleIds,
      recentArticleIds: recentArticleIds ?? this.recentArticleIds,
    );
  }
}

class ReadingProgressNotifier extends Notifier<ReadingProgressState> {
  static const String _keyPreferredLevel = 'reading_preferred_level_v2';
  static const String _keyLastSentenceMap = 'reading_last_sentence_v2';
  static const String _keyCompletedMap = 'reading_completed_counts_v2';
  static const String _keyBookmarks = 'reading_bookmarked_articles_v2';
  static const String _keyRecent = 'reading_recent_articles_v2';

  @override
  ReadingProgressState build() {
    _load();
    return const ReadingProgressState();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final preferredLevel = prefs.getString(_keyPreferredLevel) ?? '全部';
    final rawLast = prefs.getString(_keyLastSentenceMap);
    final rawCompleted = prefs.getString(_keyCompletedMap);
    final bookmarks = prefs.getStringList(_keyBookmarks) ?? const [];
    final recent = prefs.getStringList(_keyRecent) ?? const [];

    state = ReadingProgressState(
      preferredLevel: preferredLevel,
      lastSentenceIndex: _decodeIntMap(rawLast),
      completedCounts: _decodeIntMap(rawCompleted),
      bookmarkedArticleIds: bookmarks.toSet(),
      recentArticleIds: recent,
    );
  }

  Map<String, int> _decodeIntMap(String? raw) {
    final result = <String, int>{};
    if (raw == null || raw.isEmpty) return result;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      decoded.forEach((k, v) {
        if (v is int && v >= 0) result[k] = v;
      });
    } catch (_) {}
    return result;
  }

  Future<void> setPreferredLevel(String level) async {
    state = state.copyWith(preferredLevel: level);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyPreferredLevel, level);
  }

  Future<void> updateSentenceProgress(String articleId, int sentenceIndex) async {
    final nextLast = Map<String, int>.from(state.lastSentenceIndex)
      ..[articleId] = sentenceIndex;
    final nextRecent = [
      articleId,
      ...state.recentArticleIds.where((id) => id != articleId),
    ].take(20).toList();

    state = state.copyWith(
      lastSentenceIndex: nextLast,
      recentArticleIds: nextRecent,
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLastSentenceMap, jsonEncode(nextLast));
    await prefs.setStringList(_keyRecent, nextRecent);
  }

  Future<void> recordCompletion(String articleId) async {
    final nextCounts = Map<String, int>.from(state.completedCounts);
    nextCounts[articleId] = (nextCounts[articleId] ?? 0) + 1;
    state = state.copyWith(completedCounts: nextCounts);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyCompletedMap, jsonEncode(nextCounts));
  }

  Future<void> toggleBookmarkArticle(String articleId) async {
    final next = Set<String>.from(state.bookmarkedArticleIds);
    if (next.contains(articleId)) {
      next.remove(articleId);
    } else {
      next.add(articleId);
    }
    state = state.copyWith(bookmarkedArticleIds: next);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyBookmarks, next.toList());
  }
}

final readingProgressProvider =
    NotifierProvider<ReadingProgressNotifier, ReadingProgressState>(
  ReadingProgressNotifier.new,
);

/// 影子跟读素材库状态（内置多题材素材 + 远程 JSON 自动扩展）
class ReadingBankState {
  final List<ReadingArticle> articles;
  final String version;
  final String remoteUrl;
  final DateTime? lastSyncedAt;
  final bool isSyncing;
  final String? syncMessage;

  const ReadingBankState({
    required this.articles,
    this.version = '1.0.0',
    this.remoteUrl = '',
    this.lastSyncedAt,
    this.isSyncing = false,
    this.syncMessage,
  });

  ReadingBankState copyWith({
    List<ReadingArticle>? articles,
    String? version,
    String? remoteUrl,
    DateTime? lastSyncedAt,
    bool? isSyncing,
    String? syncMessage,
  }) {
    return ReadingBankState(
      articles: articles ?? this.articles,
      version: version ?? this.version,
      remoteUrl: remoteUrl ?? this.remoteUrl,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      isSyncing: isSyncing ?? this.isSyncing,
      syncMessage: syncMessage,
    );
  }

  List<ReadingArticle> filter({
    String? level,
    ReadingContentType? contentType,
    String? tag,
    String keyword = '',
    Set<String>? onlyIds,
  }) {
    final q = keyword.trim().toLowerCase();
    return articles.where((a) {
      if (level != null && level != '全部' && a.level != level) return false;
      if (contentType != null && a.contentType != contentType) return false;
      if (tag != null && tag != '全部' && !a.tags.contains(tag)) return false;
      if (onlyIds != null && !onlyIds.contains(a.id)) return false;
      if (q.isNotEmpty) {
        final matchTitle = a.title.toLowerCase().contains(q);
        final matchSummary = a.summary.toLowerCase().contains(q);
        final matchTag = a.tags.any((t) => t.toLowerCase().contains(q));
        if (!matchTitle && !matchSummary && !matchTag) return false;
      }
      return true;
    }).toList();
  }
}

class ReadingBankNotifier extends Notifier<ReadingBankState> {
  static const List<String> levels = ['全部', 'N5', 'N4', 'N3', 'N2', 'N1'];
  static const List<String> topicTags = [
    '全部',
    '自定义',
    '初学者',
    '生活',
    '出行',
    '留学行政',
    '职场',
    '文化',
  ];

  static const String _bundledAssetPath = 'assets/data/reading_bank.json';
  static const String _keyCachedJson = 'reading_cached_bank_json_v1';
  static const String _keyCustomJson = 'reading_custom_articles_json_v1';
  static const String _keyVersion = 'reading_cached_bank_version_v1';
  static const String _keyRemoteUrl = 'reading_remote_bank_url_v1';
  static const String _keyLastSynced = 'reading_last_synced_ms_v1';

  List<ReadingArticle> _bundledArticles = const [];
  List<ReadingArticle> _remoteArticles = const [];
  List<ReadingArticle> _customArticles = const [];
  String _bundledVersion = '1.0.0';

  @override
  ReadingBankState build() {
    _init();
    return const ReadingBankState(articles: _seedArticles);
  }

  List<ReadingArticle> _composeAllArticles() {
    final base = _mergeArticles(_seedArticles, _bundledArticles);
    final library = _mergeArticles(base, _remoteArticles);
    final customIds = _customArticles.map((a) => a.id).toSet();
    // 自定义导入素材置顶，方便随时打开跟读
    return [
      ..._customArticles,
      ...library.where((a) => !customIds.contains(a.id)),
    ];
  }

  Future<void> _loadBundledAssets() async {
    if (_bundledArticles.isNotEmpty) return;
    try {
      final raw = await rootBundle.loadString(_bundledAssetPath);
      final body = jsonDecode(raw);
      if (body is Map<String, dynamic>) {
        final v = body['version'];
        if (v is String && v.isNotEmpty) {
          _bundledVersion = v;
        }
        final rawList = (body['articles'] as List<dynamic>?) ?? const [];
        _bundledArticles = rawList
            .map((e) => ReadingArticle.fromJson(e as Map<String, dynamic>))
            .toList();
      } else if (body is List<dynamic>) {
        _bundledArticles = body
            .map((e) => ReadingArticle.fromJson(e as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {
      // 本地 JSON 读取异常时自动回退到内置示例素材
    }
  }

  Future<void> _init() async {
    await _loadBundledAssets();

    final prefs = await SharedPreferences.getInstance();
    final cachedRaw = prefs.getString(_keyCachedJson);
    final customRaw = prefs.getString(_keyCustomJson);
    final version = prefs.getString(_keyVersion) ?? _bundledVersion;
    final remoteUrl = prefs.getString(_keyRemoteUrl) ?? '';
    final lastSyncedMs = prefs.getInt(_keyLastSynced);
    final lastSynced = lastSyncedMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(lastSyncedMs);

    if (customRaw != null && customRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(customRaw) as List<dynamic>;
        _customArticles = decoded
            .map((e) => ReadingArticle.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {}
    }

    if (cachedRaw != null && cachedRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(cachedRaw) as List<dynamic>;
        _remoteArticles = decoded
            .map((e) => ReadingArticle.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {}
    }

    state = state.copyWith(
      articles: _composeAllArticles(),
      version: version,
      remoteUrl: remoteUrl,
      lastSyncedAt: lastSynced,
    );

    if (remoteUrl.isNotEmpty) {
      final shouldAutoSync = lastSynced == null ||
          DateTime.now().difference(lastSynced).inHours >= 24;
      if (shouldAutoSync) {
        await syncFromRemote();
      }
    }
  }

  /// 保存用户粘贴导入的任意日语素材（持久化到本地）
  Future<void> addCustomArticle(ReadingArticle article) async {
    _customArticles = [
      article,
      ..._customArticles.where((a) => a.id != article.id),
    ];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _keyCustomJson,
      jsonEncode(_customArticles.map((e) => e.toJson()).toList()),
    );
    state = state.copyWith(articles: _composeAllArticles());
  }

  /// 删除指定的自定义导入素材
  Future<void> removeCustomArticle(String articleId) async {
    _customArticles =
        _customArticles.where((a) => a.id != articleId).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _keyCustomJson,
      jsonEncode(_customArticles.map((e) => e.toJson()).toList()),
    );
    state = state.copyWith(articles: _composeAllArticles());
  }

  Future<void> setRemoteUrl(String url) async {
    final trimmed = url.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyRemoteUrl, trimmed);
    state = state.copyWith(remoteUrl: trimmed);
  }

  /// 从远程 JSON 同步扩展文本库
  /// 格式：{"version": "2026.12", "articles": [ ... ]}
  Future<bool> syncFromRemote({String? overrideUrl}) async {
    final targetUrl = (overrideUrl ?? state.remoteUrl).trim();
    if (targetUrl.isEmpty) {
      state = state.copyWith(syncMessage: '请先设置远程文本库 JSON 地址');
      return false;
    }

    state = state.copyWith(isSyncing: true, syncMessage: '正在拉取最新跟读素材...');
    try {
      final response = await http
          .get(Uri.parse(targetUrl))
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        state = state.copyWith(
          isSyncing: false,
          syncMessage: '同步失败（HTTP ${response.statusCode}）',
        );
        return false;
      }

      final body = jsonDecode(utf8.decode(response.bodyBytes));
      String nextVersion = state.version;
      List<dynamic> rawList;

      if (body is Map<String, dynamic>) {
        nextVersion = (body['version'] as String?) ?? nextVersion;
        rawList = (body['articles'] as List<dynamic>?) ?? const [];
      } else if (body is List<dynamic>) {
        rawList = body;
      } else {
        throw const FormatException('不支持的 JSON 结构');
      }

      await _loadBundledAssets();
      final parsed = rawList
          .map((e) => ReadingArticle.fromJson(e as Map<String, dynamic>))
          .toList();
      _remoteArticles = parsed;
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
        articles: _composeAllArticles(),
        version: nextVersion,
        remoteUrl: targetUrl,
        lastSyncedAt: now,
        isSyncing: false,
        syncMessage: '已同步 ${parsed.length} 篇跟读素材（版本 $nextVersion）',
      );
      return true;
    } catch (e) {
      state = state.copyWith(
        isSyncing: false,
        syncMessage: '同步失败：$e',
      );
      return false;
    }
  }

  List<ReadingArticle> _mergeArticles(
    List<ReadingArticle> base,
    List<ReadingArticle> incoming,
  ) {
    final map = <String, ReadingArticle>{};
    for (final a in base) {
      map[a.id] = a;
    }
    for (final a in incoming) {
      map[a.id] = a;
    }
    return map.values.toList();
  }

  /// 内置 N5~N1 多题材精选文本库（含词块注音、罗马音、重点高亮与挖空练习索引）
  static const List<ReadingArticle> _seedArticles = [
    // ===== 1. N3 文化讲座 =====
    ReadingArticle(
      id: 'lec_n3_ganbaru',
      level: 'N3',
      subLevel: '中',
      contentType: ReadingContentType.lecture,
      tags: ['文化', '生活'],
      title: '「努力」讲座：掌握「頑張る」的语感与注意点',
      summary: '从加油助威到职场体谅——弄懂什么时候不能对疲惫的对方说“加油”。',
      durationSeconds: 75,
      accentColorValue: 0xFF5E4AE3,
      sentences: [
        ReadingSentence(
          id: 'lec_n3_ganbaru_1',
          speaker: '先生',
          tokens: [
            ReadingToken(text: 'アンナ', romaji: 'anna'),
            ReadingToken(text: 'さん、', romaji: 'san,'),
            ReadingToken(text: '今日', kana: 'きょう', romaji: 'kyou'),
            ReadingToken(text: 'の', romaji: 'no'),
            ReadingToken(text: 'テーマ', romaji: 'teema', isKey: true),
            ReadingToken(text: 'は', romaji: 'wa'),
            ReadingToken(
              text: '「頑張る」',
              kana: 'がんばる',
              romaji: 'ganbaru',
              isKey: true,
            ),
            ReadingToken(text: 'です。', romaji: 'desu.'),
          ],
          cn: '安娜，今天的主题是“加油（Ganbaru）”。',
          note: '「テーマ」来自德语 Thema，意为主题、话题。',
          blankIndices: [4, 6],
        ),
        ReadingSentence(
          id: 'lec_n3_ganbaru_2',
          speaker: '先生',
          tokens: [
            ReadingToken(
              text: '使い方',
              kana: 'つかいかた',
              romaji: 'tsukaikata',
              isKey: true,
            ),
            ReadingToken(text: 'に', romaji: 'ni'),
            ReadingToken(text: 'よって', romaji: 'yotte', isKey: true),
            ReadingToken(text: 'は、', romaji: 'wa,'),
            ReadingToken(text: '相手', kana: 'あいて', romaji: 'aite'),
            ReadingToken(text: 'を', romaji: 'wo'),
            ReadingToken(
              text: '傷つける',
              kana: 'きずつける',
              romaji: 'kizutsukeru',
              isKey: true,
            ),
            ReadingToken(text: 'ことも', romaji: 'koto mo'),
            ReadingToken(text: 'あるんです。', romaji: 'aru n desu.'),
          ],
          cn: '根据使用方式不同，有时也会伤害到对方。',
          note: '「～によっては」表示“根据……情况不同，有时会……”；「～こともある」表示“也有……的情况”。',
          blankIndices: [0, 6],
        ),
        ReadingSentence(
          id: 'lec_n3_ganbaru_3',
          speaker: 'アンナ',
          tokens: [
            ReadingToken(
              text: '傷つける？',
              kana: 'きずつける？',
              romaji: 'kizutsukeru?',
            ),
            ReadingToken(
              text: '応援',
              kana: 'おうえん',
              romaji: 'ouen',
              isKey: true,
            ),
            ReadingToken(text: 'なのに', romaji: 'nanoni', isKey: true),
            ReadingToken(text: 'ですか？', romaji: 'desu ka?'),
          ],
          cn: '伤害？明明是加油助威吗？',
          note: '「なのに」接名词后表示意外反问：“明明是……却……吗？”。',
          blankIndices: [1, 2],
        ),
        ReadingSentence(
          id: 'lec_n3_ganbaru_4',
          speaker: '先生',
          tokens: [
            ReadingToken(text: 'はい。', romaji: 'hai.'),
            ReadingToken(text: '相手', kana: 'あいて', romaji: 'aite'),
            ReadingToken(text: 'が', romaji: 'ga'),
            ReadingToken(text: 'すでに', romaji: 'sudeni'),
            ReadingToken(
              text: '限界',
              kana: 'げんかい',
              romaji: 'genkai',
              isKey: true,
            ),
            ReadingToken(text: 'まで', romaji: 'made'),
            ReadingToken(
              text: '疲れている',
              kana: 'つかれている',
              romaji: 'tsukarete iru',
              isKey: true,
            ),
            ReadingToken(text: '時', kana: 'とき', romaji: 'toki'),
            ReadingToken(text: 'です。', romaji: 'desu.'),
          ],
          cn: '对。就在对方已经疲惫到极限的时候。',
          note: '「限界まで（げんかいまで）」表示“到了极限”；「疲れている」表示处于疲惫状态。',
          blankIndices: [4, 6],
        ),
        ReadingSentence(
          id: 'lec_n3_ganbaru_5',
          speaker: '先生',
          tokens: [
            ReadingToken(text: 'そんな', romaji: 'sonna'),
            ReadingToken(text: '時', kana: 'とき', romaji: 'toki'),
            ReadingToken(text: 'は', romaji: 'wa'),
            ReadingToken(
              text: '「無理しないでね」',
              kana: 'むりしないでね',
              romaji: 'muri shinaide ne',
              isKey: true,
            ),
            ReadingToken(text: 'と', romaji: 'to'),
            ReadingToken(
              text: '声をかける',
              kana: 'こえをかける',
              romaji: 'koe wo kakeru',
              isKey: true,
            ),
            ReadingToken(text: 'のが', romaji: 'no ga'),
            ReadingToken(text: '自然', kana: 'しぜん', romaji: 'shizen'),
            ReadingToken(text: 'です。', romaji: 'desu.'),
          ],
          cn: '那种时候对他说“别勉强自己哦”会更自然。',
          note: '「声をかける」意为“打招呼、出言关怀”；「無理しないでね」是体贴对方的常用表达。',
          blankIndices: [3, 5],
        ),
      ],
    ),

    // ===== 2. N5 生活场景 =====
    ReadingArticle(
      id: 'scn_n5_konbini',
      level: 'N5',
      subLevel: '上',
      contentType: ReadingContentType.scenario,
      tags: ['初学者', '生活'],
      title: '便利店结账：加热便当与塑料袋实战',
      summary: '赴日第一天就会用到的高频便利店对话，轻松听懂店员敬语。',
      durationSeconds: 45,
      accentColorValue: 0xFF0E9F6E,
      sentences: [
        ReadingSentence(
          id: 'scn_n5_konbini_1',
          speaker: '店員',
          tokens: [
            ReadingToken(text: 'いらっしゃいませ。', romaji: 'irasshaimase.'),
            ReadingToken(
              text: 'お弁当',
              kana: 'おべんとう',
              romaji: 'obentou',
              isKey: true,
            ),
            ReadingToken(text: 'は', romaji: 'wa'),
            ReadingToken(
              text: '温めます',
              kana: 'あたためます',
              romaji: 'atatamemasu',
              isKey: true,
            ),
            ReadingToken(text: 'か。', romaji: 'ka.'),
          ],
          cn: '欢迎光临。便当需要加热吗？',
          note: '「温める（あたためる）」是他动词“加热”，便利店收银台必听词。',
          blankIndices: [1, 3],
        ),
        ReadingSentence(
          id: 'scn_n5_konbini_2',
          speaker: 'ユイ',
          tokens: [
            ReadingToken(text: 'はい、', romaji: 'hai,'),
            ReadingToken(
              text: 'お願いします。',
              kana: 'おねがいします。',
              romaji: 'onegaishimasu.',
              isKey: true,
            ),
            ReadingToken(
              text: '袋',
              kana: 'ふくろ',
              romaji: 'fukuro',
              isKey: true,
            ),
            ReadingToken(text: 'も', romaji: 'mo'),
            ReadingToken(
              text: '一枚',
              kana: 'いちまい',
              romaji: 'ichimai',
              isKey: true,
            ),
            ReadingToken(text: 'ください。', romaji: 'kudasai.'),
          ],
          cn: '是的，麻烦了。也请给我一个袋子。',
          note: '薄平物品（纸张、袋子、衣服）量词用「枚（まい）」。',
          blankIndices: [2, 4],
        ),
        ReadingSentence(
          id: 'scn_n5_konbini_3',
          speaker: '店員',
          tokens: [
            ReadingToken(
              text: 'かしこまりました。',
              romaji: 'kashikomarimashita.',
              isKey: true,
            ),
            ReadingToken(text: '袋', kana: 'ふくろ', romaji: 'fukuro'),
            ReadingToken(text: 'は', romaji: 'wa'),
            ReadingToken(text: '五円', kana: 'ごえん', romaji: 'goen'),
            ReadingToken(text: 'に', romaji: 'ni'),
            ReadingToken(text: 'なります。', romaji: 'narimasu.', isKey: true),
          ],
          cn: '好的明白。塑料袋需要5日元。',
          note: '「かしこまりました」是服务业最高礼貌的“明白了”；报价常用「～になります」。',
          blankIndices: [0, 5],
        ),
        ReadingSentence(
          id: 'scn_n5_konbini_4',
          speaker: 'ユイ',
          tokens: [
            ReadingToken(
              text: '大丈夫',
              kana: 'だいじょうぶ',
              romaji: 'daijoubu',
              isKey: true,
            ),
            ReadingToken(text: 'です。', romaji: 'desu.'),
            ReadingToken(text: 'カード', romaji: 'kaado'),
            ReadingToken(text: 'で', romaji: 'de'),
            ReadingToken(
              text: '支払います。',
              kana: 'しはらいます。',
              romaji: 'shiharaimasu.',
              isKey: true,
            ),
          ],
          cn: '没关系。我用卡支付。',
          note: '助词「で」提示支付方式（カードで / 現金で / 交通系ICで）。',
          blankIndices: [0, 4],
        ),
      ],
    ),

    // ===== 3. N4 出行场景 =====
    ReadingArticle(
      id: 'scn_n4_lost_item',
      level: 'N4',
      subLevel: '中',
      contentType: ReadingContentType.scenario,
      tags: ['出行', '生活'],
      title: '坐电车遗落物品：向车站工作人员求助',
      summary: '模拟在电车上落了东西后，准确描述路线、车厢号与查询进度的对话。',
      durationSeconds: 65,
      accentColorValue: 0xFF2563EB,
      sentences: [
        ReadingSentence(
          id: 'scn_n4_lost_1',
          speaker: 'ケン',
          tokens: [
            ReadingToken(text: 'すみません、', romaji: 'sumimasen,'),
            ReadingToken(text: '電車', kana: 'でんしゃ', romaji: 'densha'),
            ReadingToken(text: 'に', romaji: 'ni'),
            ReadingToken(
              text: '傘',
              kana: 'かさ',
              romaji: 'kasa',
              isKey: true,
            ),
            ReadingToken(text: 'を', romaji: 'wo'),
            ReadingToken(
              text: '忘れて',
              kana: 'わすれて',
              romaji: 'wasurete',
              isKey: true,
            ),
            ReadingToken(text: 'しまいました。', romaji: 'shimaimashita.'),
          ],
          cn: '不好意思，我把伞忘在电车上了。',
          note: '「～てしまいました」带有“不小心做错了、感到懊恼”的语气。',
          blankIndices: [3, 5],
        ),
        ReadingSentence(
          id: 'scn_n4_lost_2',
          speaker: '駅員',
          tokens: [
            ReadingToken(text: '何時', kana: 'なんじ', romaji: 'nanji'),
            ReadingToken(text: 'ごろ、', romaji: 'goro,'),
            ReadingToken(text: 'どの', romaji: 'dono'),
            ReadingToken(
              text: '路線',
              kana: 'ろせん',
              romaji: 'rosen',
              isKey: true,
            ),
            ReadingToken(text: 'に', romaji: 'ni'),
            ReadingToken(
              text: '乗られました',
              kana: 'のられました',
              romaji: 'noraremashita',
              isKey: true,
            ),
            ReadingToken(text: 'か。', romaji: 'ka.'),
          ],
          cn: '请问您大概几点、乘坐的哪条线路呢？',
          note: '「乗られる」是「乗る」的尊敬语，站务员对乘客非常常用。',
          blankIndices: [3, 5],
        ),
        ReadingSentence(
          id: 'scn_n4_lost_3',
          speaker: 'ケン',
          tokens: [
            ReadingToken(
              text: '十分前',
              kana: 'じゅっぷんまえ',
              romaji: 'juppunmae',
            ),
            ReadingToken(text: 'に', romaji: 'ni'),
            ReadingToken(
              text: '山手線',
              kana: 'やまのてせん',
              romaji: 'yamanotesen',
              isKey: true,
            ),
            ReadingToken(text: 'の', romaji: 'no'),
            ReadingToken(
              text: '三号車',
              kana: 'さんごうしゃ',
              romaji: 'sangousha',
              isKey: true,
            ),
            ReadingToken(text: 'に', romaji: 'ni'),
            ReadingToken(
              text: '乗りました。',
              kana: 'のりました。',
              romaji: 'norimashita.',
            ),
          ],
          cn: '十分钟前坐了山手线的3号车厢。',
          note: '第几节车厢用「～号車（ごうしゃ）」，找失物时报出车厢号最有效。',
          blankIndices: [2, 4],
        ),
        ReadingSentence(
          id: 'scn_n4_lost_4',
          speaker: '駅員',
          tokens: [
            ReadingToken(
              text: '終点',
              kana: 'しゅうてん',
              romaji: 'shuuten',
              isKey: true,
            ),
            ReadingToken(text: 'の', romaji: 'no'),
            ReadingToken(text: '駅', kana: 'えき', romaji: 'eki'),
            ReadingToken(text: 'に', romaji: 'ni'),
            ReadingToken(
              text: '確認',
              kana: 'かくにん',
              romaji: 'kakunin',
              isKey: true,
            ),
            ReadingToken(text: 'します', romaji: 'shimasu'),
            ReadingToken(text: 'ので、', romaji: 'node,'),
            ReadingToken(text: '少々', kana: 'しょうしょう', romaji: 'shoushou'),
            ReadingToken(
              text: 'お待ちください。',
              kana: 'おまちください。',
              romaji: 'omachi kudasai.',
            ),
          ],
          cn: '我联系终点站确认一下，请您稍等片刻。',
          note: '「お＋ます形＋ください」是礼貌请求表达；「少々」比「ちょっと」更正式。',
          blankIndices: [0, 4],
        ),
      ],
    ),

    // ===== 4. N3 播客：留学打工冷知识 =====
    ReadingArticle(
      id: 'pod_n3_yukyu',
      level: 'N3',
      subLevel: '上',
      contentType: ReadingContentType.podcast,
      tags: ['留学行政', '生活'],
      title: '日本打工冷知识：兼职也有带薪假？',
      summary: '很多留学生以为“有休”是正社员特权，其实兼职满足条件同样可以申请！',
      durationSeconds: 58,
      accentColorValue: 0xFFEA580C,
      sentences: [
        ReadingSentence(
          id: 'pod_n3_yukyu_1',
          speaker: 'ハル',
          tokens: [
            ReadingToken(text: '実は、', kana: 'じつは、', romaji: 'jitsuwa,'),
            ReadingToken(text: 'アルバイト', romaji: 'arubaito'),
            ReadingToken(text: 'でも', romaji: 'demo'),
            ReadingToken(
              text: '有給休暇',
              kana: 'ゆうきゅうきゅうか',
              romaji: 'yuukyuu kyuuka',
              isKey: true,
            ),
            ReadingToken(text: 'が', romaji: 'ga'),
            ReadingToken(
              text: '取れる',
              kana: 'とれる',
              romaji: 'toreru',
              isKey: true,
            ),
            ReadingToken(text: 'って', romaji: 'tte'),
            ReadingToken(text: '知ってた？', kana: 'しってた？', romaji: 'shitteta?'),
          ],
          cn: '其实，你知道打工也能休带薪年假吗？',
          note: '「有給休暇」常简称「有休（ゆうきゅう）」；口语中「って」相当于引用助词「と」。',
          blankIndices: [3, 5],
        ),
        ReadingSentence(
          id: 'pod_n3_yukyu_2',
          speaker: 'ミナ',
          tokens: [
            ReadingToken(text: 'えっ、', romaji: 'e,'),
            ReadingToken(
              text: '正社員',
              kana: 'せいしゃいん',
              romaji: 'seishain',
              isKey: true,
            ),
            ReadingToken(text: 'だけ', romaji: 'dake'),
            ReadingToken(text: 'の', romaji: 'no'),
            ReadingToken(
              text: '特権',
              kana: 'とっけん',
              romaji: 'tokken',
              isKey: true,
            ),
            ReadingToken(text: 'だと', romaji: 'da to'),
            ReadingToken(
              text: '思っていました！',
              kana: 'おもっていました！',
              romaji: 'omotte imashita!',
            ),
          ],
          cn: '诶，我一直以为那是正式员工才有的特权呢！',
          note: '「～と思っていました」表示“过去一直那样以为（现在发现其实不是）”。',
          blankIndices: [1, 4],
        ),
        ReadingSentence(
          id: 'pod_n3_yukyu_3',
          speaker: 'ハル',
          tokens: [
            ReadingToken(
              text: '半年以上',
              kana: 'はんとし いじょう',
              romaji: 'hantoshi ijou',
              isKey: true,
            ),
            ReadingToken(text: '続けて', kana: 'つづけて', romaji: 'tsuzukete'),
            ReadingToken(
              text: '働いて、',
              kana: 'はたらいて、',
              romaji: 'hataraite,',
            ),
            ReadingToken(
              text: '出勤率',
              kana: 'しゅっきんりつ',
              romaji: 'shukkinritsu',
              isKey: true,
            ),
            ReadingToken(text: 'を', romaji: 'wo'),
            ReadingToken(text: '満たせば', kana: 'みたせば', romaji: 'mitaseba'),
            ReadingToken(text: '対象', kana: 'たいしょう', romaji: 'taishou'),
            ReadingToken(text: 'になるよ。', romaji: 'ni naru yo.'),
          ],
          cn: '只要连续工作满半年以上、达到规定出勤率就符合条件哦。',
          note: '「条件を満たす（みたす）」是固定搭配，表示“满足条件”。',
          blankIndices: [0, 3],
        ),
      ],
    ),

    // ===== 5. N2 职场场景 =====
    ReadingArticle(
      id: 'scn_n2_meeting',
      level: 'N2',
      subLevel: '中',
      contentType: ReadingContentType.scenario,
      tags: ['职场'],
      title: '职场沟通：临时调整会议时间与敬语表达',
      summary: '演练日企经典「报联商」场景，掌握得体提出改期请求的敬语。',
      durationSeconds: 60,
      accentColorValue: 0xFF0284C7,
      sentences: [
        ReadingSentence(
          id: 'scn_n2_meeting_1',
          speaker: '田中',
          tokens: [
            ReadingToken(text: '部長、', kana: 'ぶちょう、', romaji: 'buchou,'),
            ReadingToken(text: '明日', kana: 'あした', romaji: 'ashita'),
            ReadingToken(text: 'の', romaji: 'no'),
            ReadingToken(
              text: '定例会議',
              kana: 'ていれいかいぎ',
              romaji: 'teirei kaigi',
              isKey: true,
            ),
            ReadingToken(text: 'の', romaji: 'no'),
            ReadingToken(text: '件で', kana: 'けんで', romaji: 'ken de'),
            ReadingToken(
              text: 'ご相談',
              kana: 'ごそうだん',
              romaji: 'gosoudan',
              isKey: true,
            ),
            ReadingToken(text: 'が', romaji: 'ga'),
            ReadingToken(text: 'あります。', romaji: 'arimasu.'),
          ],
          cn: '部长，关于明天的例会，有件事想和您商量一下。',
          note: '「～の件で（けんで）」是商务场合切入话题的高频表达：“关于……一事”。',
          blankIndices: [3, 6],
        ),
        ReadingSentence(
          id: 'scn_n2_meeting_2',
          speaker: '佐藤部長',
          tokens: [
            ReadingToken(text: 'はい、', romaji: 'hai,'),
            ReadingToken(text: 'どうしましたか。', romaji: 'doushimashita ka.'),
            ReadingToken(text: '資料', kana: 'しりょう', romaji: 'shiryou'),
            ReadingToken(text: 'の', romaji: 'no'),
            ReadingToken(
              text: '準備',
              kana: 'じゅんび',
              romaji: 'junbi',
              isKey: true,
            ),
            ReadingToken(text: 'は', romaji: 'wa'),
            ReadingToken(
              text: '順調',
              kana: 'じゅんちょう',
              romaji: 'junchou',
              isKey: true,
            ),
            ReadingToken(text: 'ですか。', romaji: 'desu ka.'),
          ],
          cn: '好的，怎么了？资料准备还顺利吗？',
          note: '「順調（じゅんちょう）」な形容词，表示进展顺利。',
          blankIndices: [4, 6],
        ),
        ReadingSentence(
          id: 'scn_n2_meeting_3',
          speaker: '田中',
          tokens: [
            ReadingToken(text: '実は', kana: 'じつは', romaji: 'jitsuwa'),
            ReadingToken(
              text: '取引先',
              kana: 'とりひきさき',
              romaji: 'torihikisaki',
              isKey: true,
            ),
            ReadingToken(text: 'との', romaji: 'to no'),
            ReadingToken(text: '面談', kana: 'めんだん', romaji: 'mendan'),
            ReadingToken(text: 'が', romaji: 'ga'),
            ReadingToken(
              text: '重なって',
              kana: 'かさなって',
              romaji: 'kasanatte',
              isKey: true,
            ),
            ReadingToken(text: 'しまい、', romaji: 'shimai,'),
            ReadingToken(text: '開始', kana: 'かいし', romaji: 'kaishi'),
            ReadingToken(text: 'を', romaji: 'wo'),
            ReadingToken(text: '一時間', kana: 'いちじかん', romaji: 'ichijikan'),
            ReadingToken(
              text: '遅らせても',
              kana: 'おくらせても',
              romaji: 'okurasete mo',
            ),
            ReadingToken(
              text: 'よろしいでしょうか。',
              romaji: 'yoroshii deshou ka.',
            ),
          ],
          cn: '其实和客户的面谈时间撞车了，把开始时间推迟一小时可以吗？',
          note: '「～てもよろしいでしょうか」是「～てもいいですか」的郑重商务版；「重なる」指日程冲突。',
          blankIndices: [1, 5],
        ),
      ],
    ),

    // ===== 6. N1 深度播客 =====
    ReadingArticle(
      id: 'pod_n1_ai_lang',
      level: 'N1',
      subLevel: '上',
      contentType: ReadingContentType.podcast,
      tags: ['文化', '职场'],
      title: '深度对谈：AI 翻译时代为什么还要学外语？',
      summary: '高阶长句断句与书面表达训练，攻克 N1 级别播客听读节奏。',
      durationSeconds: 70,
      accentColorValue: 0xFF7C3AED,
      sentences: [
        ReadingSentence(
          id: 'pod_n1_ai_1',
          speaker: '司会',
          tokens: [
            ReadingToken(
              text: '翻訳ツール',
              kana: 'ほんやくつーる',
              romaji: 'honyaku tsuuru',
            ),
            ReadingToken(text: 'の', romaji: 'no'),
            ReadingToken(text: '精度', kana: 'せいど', romaji: 'seido'),
            ReadingToken(text: 'が', romaji: 'ga'),
            ReadingToken(
              text: '飛躍的に',
              kana: 'ひやくてきに',
              romaji: 'hiyakuteki ni',
              isKey: true,
            ),
            ReadingToken(text: '高まる', kana: 'たかまる', romaji: 'takamaru'),
            ReadingToken(text: '中、', kana: 'なか、', romaji: 'naka,'),
            ReadingToken(
              text: '外国語',
              kana: 'がいこくご',
              romaji: 'gaikokugo',
            ),
            ReadingToken(text: 'を', romaji: 'wo'),
            ReadingToken(text: '学ぶ', kana: 'まなぶ', romaji: 'manabu'),
            ReadingToken(
              text: '意義',
              kana: 'いぎ',
              romaji: 'igi',
              isKey: true,
            ),
            ReadingToken(text: 'は', romaji: 'wa'),
            ReadingToken(
              text: 'どこにあるでしょうか。',
              romaji: 'doko ni aru deshou ka.',
            ),
          ],
          cn: '在翻译工具精度飞跃式提升的当下，学习外语的意义究竟在哪里呢？',
          note: '「～中（なか）」接动词连体形表示大背景“在……的趋势/环境中”；「飛躍的」意为飞跃式的。',
          blankIndices: [4, 10],
        ),
        ReadingSentence(
          id: 'pod_n1_ai_2',
          speaker: '教授',
          tokens: [
            ReadingToken(text: '言葉', kana: 'ことば', romaji: 'kotoba'),
            ReadingToken(text: 'は', romaji: 'wa'),
            ReadingToken(text: '単なる', kana: 'たんなる', romaji: 'tannaru'),
            ReadingToken(
              text: '情報伝達',
              kana: 'じょうほうでんたつ',
              romaji: 'jouhou dentatsu',
            ),
            ReadingToken(text: 'の', romaji: 'no'),
            ReadingToken(text: '手段', kana: 'しゅだん', romaji: 'shudan'),
            ReadingToken(
              text: 'にとどまらず、',
              romaji: 'ni todomarazu,',
              isKey: true,
            ),
            ReadingToken(text: 'その', romaji: 'sono'),
            ReadingToken(text: '文化', kana: 'ぶんか', romaji: 'bunka'),
            ReadingToken(text: '独自の', kana: 'どくじの', romaji: 'dokuji no'),
            ReadingToken(
              text: '思考の枠組み',
              kana: 'しこうのわくぐみ',
              romaji: 'shikou no wakugumi',
              isKey: true,
            ),
            ReadingToken(text: 'を', romaji: 'wo'),
            ReadingToken(
              text: '映し出します。',
              kana: 'うつしだします。',
              romaji: 'utsushidashimasu.',
            ),
          ],
          cn: '语言绝不仅限于信息传递的工具，它映照着那种文化独特的思维框架。',
          note: '「～にとどまらず」为 N1 核心书面语法，意为“不仅限于……、不止于……”。',
          blankIndices: [6, 10],
        ),
        ReadingSentence(
          id: 'pod_n1_ai_3',
          speaker: '教授',
          tokens: [
            ReadingToken(text: '機械', kana: 'きかい', romaji: 'kikai'),
            ReadingToken(text: 'を', romaji: 'wo'),
            ReadingToken(text: '通さず', kana: 'とおさず', romaji: 'toosazu'),
            ReadingToken(
              text: '自らの',
              kana: 'みずからの',
              romaji: 'mizukara no',
            ),
            ReadingToken(text: '言葉', kana: 'ことば', romaji: 'kotoba'),
            ReadingToken(text: 'で', romaji: 'de'),
            ReadingToken(
              text: 'やり取りしてこそ、',
              kana: 'やりとりしてこそ、',
              romaji: 'yaritori shite koso,',
              isKey: true,
            ),
            ReadingToken(text: '深い', kana: 'ふかい', romaji: 'fukai'),
            ReadingToken(
              text: '信頼関係',
              kana: 'しんらいかんけい',
              romaji: 'shinrai kankei',
              isKey: true,
            ),
            ReadingToken(text: 'が', romaji: 'ga'),
            ReadingToken(text: '築ける', kana: 'きずける', romaji: 'kizukeru'),
            ReadingToken(text: 'のです。', romaji: 'no desu.'),
          ],
          cn: '正是不借助机器、用自己的语言直接交流，才能建立起深厚的信任关系。',
          note: '「～てこそ」表示“正是因为做了……才……”；「信頼関係を築く（きずく）」为高频书面搭配。',
          blankIndices: [6, 8],
        ),
      ],
    ),
  ];
}

final readingBankProvider =
    NotifierProvider<ReadingBankNotifier, ReadingBankState>(
  ReadingBankNotifier.new,
);