import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nihongo_evolution/core/database/app_database.dart';
import 'package:nihongo_evolution/features/vocab/srs_calculator.dart';
import 'package:nihongo_evolution/features/vocab/vocab_model.dart';
import 'package:sqflite/sqflite.dart';

/// 单词仓库 Provider
final vocabRepositoryProvider = Provider<VocabRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return VocabRepository(db);
});

/// 词条 + 用户记忆进度的组合模型（供背词页面直接使用）
class VocabStudyCard {
  const VocabStudyCard({
    required this.item,
    required this.progress,
  });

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

/// 单词数据仓库：统一从外置 JSON 加载 N5-N1 词库，并维护 SRS 进度
class VocabRepository {
  VocabRepository(this._db);

  final AppDatabase _db;

  List<VocabItem>? _cachedVocab;
  final Map<int, VocabProgress> _webProgressMap = {};
  int _webNewCount = 0;
  int _webReviewCount = 0;

  /// 从 assets/data/jlpt_vocab.json 加载并缓存词库
  Future<List<VocabItem>> _loadAllVocab() async {
    if (_cachedVocab != null) return _cachedVocab!;

    final rawJson = await rootBundle.loadString('assets/data/jlpt_vocab.json');
    final decoded = jsonDecode(rawJson) as List<dynamic>;

    final List<VocabItem> items = [];
    for (final entry in decoded) {
      if (entry is Map) {
        items.add(
          VocabItem(
            id: entry['id'] as int,
            word: entry['word'] as String,
            reading: entry['reading'] as String,
            meaning: entry['meaning'] as String,
            jlptLevel: entry['jlptLevel'] as String,
            exampleJp: entry['exampleJp'] as String?,
            exampleCn: entry['exampleCn'] as String?,
          ),
        );
      }
    }

    _cachedVocab = items;
    return items;
  }

  /// 获取今日待学卡片（支持按 JLPT 等级筛选：全部 / N5 / N4 / N3 / N2 / N1）
  Future<List<VocabStudyCard>> getTodayStudyCards({
    int limit = 20,
    String? jlptLevel,
  }) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final allItems = await _loadAllVocab();
    final filteredItems = (jlptLevel == null || jlptLevel == '全部')
        ? allItems
        : allItems.where((item) => item.jlptLevel == jlptLevel).toList();

    if (kIsWeb) {
      return _buildStudyQueue(
        items: filteredItems,
        progressMap: _webProgressMap,
        nowMs: nowMs,
        limit: limit,
      );
    }

    final userDb = await _db.userDb;
    final progressRows = await userDb.query('vocab_progress');

    final Map<int, VocabProgress> progressMap = {
      for (final row in progressRows)
        row['vocab_id'] as int: VocabProgress.fromMap(row),
    };

    return _buildStudyQueue(
      items: filteredItems,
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

    if (kIsWeb) {
      _webProgressMap[card.item.id] = nextProgress;
      if (isFirstTime) {
        _webNewCount++;
      } else {
        _webReviewCount++;
      }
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
    final todayStr = _formatDate(DateTime.now());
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
    if (kIsWeb) {
      return TodayStudyStats(
        newWordsCount: _webNewCount,
        reviewCount: _webReviewCount,
      );
    }

    final userDb = await _db.userDb;
    final todayStr = _formatDate(DateTime.now());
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
    required List<VocabItem> items,
    required Map<int, VocabProgress> progressMap,
    required int nowMs,
    required int limit,
  }) {
    final List<VocabStudyCard> dueCards = [];
    final List<VocabStudyCard> newCards = [];

    for (final item in items) {
      final progress = progressMap[item.id];
      if (progress == null) {
        newCards.add(
          VocabStudyCard(
            item: item,
            progress: VocabProgress.initial(item.id),
          ),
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