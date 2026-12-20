import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nihongo_evolution/core/database/app_database.dart';
import 'package:nihongo_evolution/features/vocab/srs_calculator.dart';
import 'package:nihongo_evolution/features/vocab/vocab_model.dart';
import 'package:sqflite/sqflite.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef VocabList = List<VocabItem>;
typedef ProgressMap = Map<int, VocabProgress>;

/// 全局当前锁定的目标词书等级（默认 N5，会自动持久化到本地）
class TargetLevelNotifier extends Notifier<String> {
  static const String _prefKey = 'locked_target_level';

  @override
  String build() {
    _loadSavedLevel();
    return 'N5';
  }

  Future<void> _loadSavedLevel() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefKey);
    if (saved != null &&
        VocabRepository.allLevels.contains(saved) &&
        saved != state) {
      state = saved;
    }
  }

  Future<void> setLevel(String level) async {
    if (state != level) {
      state = level;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefKey, level);
  }
}

final targetLevelProvider = NotifierProvider<TargetLevelNotifier, String>(
  TargetLevelNotifier.new,
);

/// 单词仓库 Provider
final vocabRepositoryProvider = Provider<VocabRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return VocabRepository(db);
});

/// 词条 + 用户记忆进度的组合模型（供背词页面直接使用）
class VocabStudyCard {
  const VocabStudyCard({required this.item, required this.progress});

  final VocabItem item;
  final VocabProgress progress;

  bool get isNew => progress.status == 0;
}

/// 今日学习统计
class TodayStudyStats {
  const TodayStudyStats({
    required this.newWordsCount,
    required this.reviewCount,
  });

  final int newWordsCount;
  final int reviewCount;
}

/// 单本词书的进度摘要（供首页词书卡片与词单切换页使用）
class VocabDeckSummary {
  const VocabDeckSummary({
    required this.level,
    required this.title,
    required this.totalCount,
    required this.learnedCount,
    required this.dueReviewCount,
  });

  final String level;
  final String title;
  final int totalCount;
  final int learnedCount;
  final int dueReviewCount;

  double get progress =>
      totalCount == 0 ? 0.0 : (learnedCount / totalCount).clamp(0.0, 1.0);

  int get percent => (progress * 100).floor();
}

/// 单词数据仓库：按目标等级按需加载 n5.json ~ n1.json，并维护 SRS 进度
class VocabRepository {
  VocabRepository(this._db);

  final AppDatabase _db;

  static const List<String> allLevels = ['N5', 'N4', 'N3', 'N2', 'N1'];

  static const Map<String, String> deckTitles = {
    'N5': 'JLPT 历年 N5 词单',
    'N4': 'JLPT 历年 N4 词单',
    'N3': 'JLPT 历年 N3 词单',
    'N2': 'JLPT 历年 N2 词单',
    'N1': 'JLPT 历年 N1 词单',
  };

  static const String _webProgressPrefKey = 'web_vocab_progress_v1';
  static const String _webStatsPrefKey = 'web_study_logs_v1';

  final Map<String, VocabList> _levelCache = {};
  final ProgressMap _webProgressMap = {};
  final Map<String, TodayStudyStats> _webDailyStats = {};
  bool _webLoaded = false;

  String _normalizeLevel(String? jlptLevel) {
    if (jlptLevel != null) {
      final upper = jlptLevel.toUpperCase();
      if (allLevels.contains(upper)) {
        return upper;
      }
    }
    return 'N5';
  }

  /// Web 端首次访问时从 SharedPreferences (localStorage) 恢复进度与打卡统计
  Future<void> _ensureWebLoaded() async {
    if (!kIsWeb || _webLoaded) return;
    _webLoaded = true;

    final prefs = await SharedPreferences.getInstance();

    final rawProgress = prefs.getString(_webProgressPrefKey);
    if (rawProgress != null && rawProgress.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawProgress);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final vocabId = int.tryParse(entry.key.toString());
            if (vocabId == null || entry.value is! Map) continue;
            final map = Map<String, Object?>.from(entry.value as Map);
            _webProgressMap[vocabId] = VocabProgress.fromMap(map);
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[VocabRepository] Web 进度读取失败: $e');
        }
      }
    }

    final rawStats = prefs.getString(_webStatsPrefKey);
    if (rawStats != null && rawStats.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawStats);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            if (entry.value is! Map) continue;
            final val = entry.value as Map;
            _webDailyStats[entry.key.toString()] = TodayStudyStats(
              newWordsCount: (val['new_words_count'] as num?)?.toInt() ?? 0,
              reviewCount: (val['review_count'] as num?)?.toInt() ?? 0,
            );
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[VocabRepository] Web 统计读取失败: $e');
        }
      }
    }
  }

  Future<void> _saveWebData() async {
    final prefs = await SharedPreferences.getInstance();

    final progressJson = {
      for (final entry in _webProgressMap.entries)
        entry.key.toString(): entry.value.toMap(),
    };
    await prefs.setString(_webProgressPrefKey, jsonEncode(progressJson));

    final statsJson = {
      for (final entry in _webDailyStats.entries)
        entry.key: {
          'new_words_count': entry.value.newWordsCount,
          'review_count': entry.value.reviewCount,
        },
    };
    await prefs.setString(_webStatsPrefKey, jsonEncode(statsJson));
  }

  /// 按等级按需加载对应 JSON 词书（n5.json ~ n1.json）并缓存
  Future<VocabList> _loadVocabByLevel(String? jlptLevel) async {
    final levelKey = _normalizeLevel(jlptLevel);
    final cached = _levelCache[levelKey];
    if (cached != null) return cached;

    final fileName = levelKey.toLowerCase();
    final rawJson = await rootBundle.loadString('assets/data/$fileName.json');
    final decoded = jsonDecode(rawJson) as List<dynamic>;

    final VocabList items = [];
    for (final entry in decoded) {
      if (entry is Map) {
        items.add(
          VocabItem(
            id: entry['id'] as int,
            word: entry['word'] as String,
            reading: entry['reading'] as String,
            meaning: entry['meaning'] as String,
            jlptLevel: entry['jlptLevel'] as String,
            pitchAccent: entry['pitchAccent'] as String?,
            partOfSpeech: entry['partOfSpeech'] as String?,
            meaningJp: entry['meaningJp'] as String?,
            exampleJp: entry['exampleJp'] as String?,
            exampleTokens: parseExampleTokens(entry['exampleTokens']),
            exampleCn: entry['exampleCn'] as String?,
            memoryTip: entry['memoryTip'] as String?,
          ),
        );
      }
    }

    _levelCache[levelKey] = items;
    return items;
  }

  /// 统一读取用户全部词条的记忆进度
  Future<ProgressMap> _loadProgressMap() async {
    if (kIsWeb) {
      await _ensureWebLoaded();
      return _webProgressMap;
    }

    final userDb = await _db.userDb;
    final progressRows = await userDb.query('vocab_progress');
    return {
      for (final row in progressRows)
        row['vocab_id'] as int: VocabProgress.fromMap(row),
    };
  }

  /// 获取当前目标等级词书的总词数
  Future<int> getTotalWordCount(String jlptLevel) async {
    final items = await _loadVocabByLevel(jlptLevel);
    return items.length;
  }

  /// 获取单本词书的进度摘要（已学 / 总数 / 等待复习）
  Future<VocabDeckSummary> getDeckSummary(String jlptLevel) async {
    final levelKey = _normalizeLevel(jlptLevel);
    final items = await _loadVocabByLevel(levelKey);
    final progressMap = await _loadProgressMap();
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    int learnedCount = 0;
    int dueReviewCount = 0;

    for (final item in items) {
      final progress = progressMap[item.id];
      if (progress != null) {
        learnedCount++;
        if (progress.nextReviewAt == null || progress.nextReviewAt! <= nowMs) {
          dueReviewCount++;
        }
      }
    }

    return VocabDeckSummary(
      level: levelKey,
      title: deckTitles[levelKey] ?? 'JLPT $levelKey 词单',
      totalCount: items.length,
      learnedCount: learnedCount,
      dueReviewCount: dueReviewCount,
    );
  }

  /// 获取全部 N5–N1 词书的进度列表（供词单切换页展示）
  Future<List<VocabDeckSummary>> getAllDeckSummaries() async {
    final progressMap = await _loadProgressMap();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final List<VocabDeckSummary> summaries = [];

    for (final levelKey in allLevels) {
      final items = await _loadVocabByLevel(levelKey);
      int learnedCount = 0;
      int dueReviewCount = 0;

      for (final item in items) {
        final progress = progressMap[item.id];
        if (progress != null) {
          learnedCount++;
          if (progress.nextReviewAt == null ||
              progress.nextReviewAt! <= nowMs) {
            dueReviewCount++;
          }
        }
      }

      summaries.add(
        VocabDeckSummary(
          level: levelKey,
          title: deckTitles[levelKey] ?? 'JLPT $levelKey 词单',
          totalCount: items.length,
          learnedCount: learnedCount,
          dueReviewCount: dueReviewCount,
        ),
      );
    }

    return summaries;
  }

  /// 获取指定等级今日待学卡片（优先推送到期复习词，其次推送新词）
  Future<List<VocabStudyCard>> getTodayStudyCards({
    int limit = 20,
    String? jlptLevel,
  }) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final items = await _loadVocabByLevel(jlptLevel);
    final progressMap = await _loadProgressMap();

    return _buildStudyQueue(
      items: items,
      progressMap: progressMap,
      nowMs: nowMs,
      limit: limit,
    );
  }

  /// 提交一次记忆评分，更新 SRS 进度并累加今日打卡统计
  Future<VocabProgress> submitReview(
    VocabStudyCard card,
    ReviewRating rating,
  ) async {
    final nextProgress = SrsCalculator.calculateNext(card.progress, rating);
    final isFirstTime = card.isNew;
    final todayStr = _formatDate(DateTime.now());

    if (kIsWeb) {
      await _ensureWebLoaded();
      _webProgressMap[card.item.id] = nextProgress;
      final current =
          _webDailyStats[todayStr] ??
          const TodayStudyStats(newWordsCount: 0, reviewCount: 0);
      _webDailyStats[todayStr] = TodayStudyStats(
        newWordsCount: current.newWordsCount + (isFirstTime ? 1 : 0),
        reviewCount: current.reviewCount + (isFirstTime ? 0 : 1),
      );
      await _saveWebData();
      return nextProgress;
    }

    final userDb = await _db.userDb;

    // 1. 写入最新记忆曲线进度
    await userDb.insert(
      'vocab_progress',
      nextProgress.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    // 2. 累加今日学习打卡记录
    await userDb.rawInsert(
      '''
      INSERT INTO study_logs (study_date, new_words_count, review_count)
      VALUES (?, ?, ?)
      ON CONFLICT(study_date) DO UPDATE SET
        new_words_count = new_words_count + excluded.new_words_count,
        review_count = review_count + excluded.review_count
      ''',
      [todayStr, isFirstTime ? 1 : 0, isFirstTime ? 0 : 1],
    );

    return nextProgress;
  }

  /// 获取今日新学与复习数量统计
  Future<TodayStudyStats> getTodayStats() async {
    final todayStr = _formatDate(DateTime.now());

    if (kIsWeb) {
      await _ensureWebLoaded();
      return _webDailyStats[todayStr] ??
          const TodayStudyStats(newWordsCount: 0, reviewCount: 0);
    }

    final userDb = await _db.userDb;
    final rows = await userDb.query(
      'study_logs',
      where: 'study_date = ?',
      whereArgs: [todayStr],
      limit: 1,
    );

    if (rows.isEmpty) {
      return const TodayStudyStats(newWordsCount: 0, reviewCount: 0);
    }

    return TodayStudyStats(
      newWordsCount: rows.first['new_words_count'] as int,
      reviewCount: rows.first['review_count'] as int,
    );
  }

  List<VocabStudyCard> _buildStudyQueue({
    required VocabList items,
    required ProgressMap progressMap,
    required int nowMs,
    required int limit,
  }) {
    final List<VocabStudyCard> dueCards = [];
    final List<VocabStudyCard> newCards = [];

    for (final item in items) {
      final progress = progressMap[item.id];
      if (progress == null) {
        newCards.add(
          VocabStudyCard(item: item, progress: VocabProgress.initial(item.id)),
        );
      } else if (progress.nextReviewAt == null ||
          progress.nextReviewAt! <= nowMs) {
        dueCards.add(VocabStudyCard(item: item, progress: progress));
      }
    }

    return [...dueCards, ...newCards].take(limit).toList();
  }

  String _formatDate(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }
}
