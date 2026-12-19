import 'package:flutter/foundation.dart';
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

/// 单词数据仓库：统一封装双 SQLite 读写与 Web 内存预览回退
class VocabRepository {
  VocabRepository(this._db);

  final AppDatabase _db;

  // Web 预览专用内存数据（仅在 kIsWeb 为 true 时使用）
  static const List<VocabItem> _webSampleVocab = [
    VocabItem(
      id: 1,
      word: '食べる',
      reading: 'たべる',
      meaning: '吃',
      jlptLevel: 'N5',
      exampleJp: '朝ごはんを食べる。',
      exampleCn: '吃早饭。',
    ),
    VocabItem(
      id: 2,
      word: '進化',
      reading: 'しんか',
      meaning: '进化',
      jlptLevel: 'N2',
      exampleJp: '毎日少しずつ進化する。',
      exampleCn: '每天进步一点点。',
    ),
    VocabItem(
      id: 3,
      word: '習慣',
      reading: 'しゅうかん',
      meaning: '习惯',
      jlptLevel: 'N4',
      exampleJp: '日本語を勉強する習慣をつける。',
      exampleCn: '养成学习日语的习惯。',
    ),
  ];

  final Map<int, VocabProgress> _webProgressMap = {};
  int _webNewCount = 0;
  int _webReviewCount = 0;

  /// 获取今日待学卡片（优先推送到期复习词，其次推送新词）
  Future<List<VocabStudyCard>> getTodayStudyCards({int limit = 20}) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    if (kIsWeb) {
      return _buildStudyQueue(
        items: _webSampleVocab,
        progressMap: _webProgressMap,
        nowMs: nowMs,
        limit: limit,
      );
    }

    final contentDb = await _db.contentDb;
    final userDb = await _db.userDb;

    final vocabRows = await contentDb.query('vocab', orderBy: 'id ASC');
    final progressRows = await userDb.query('vocab_progress');

    final items = vocabRows.map(VocabItem.fromMap).toList();
    final progressMap = <int, VocabProgress>{
      for (final row in progressRows)
        row['vocab_id'] as int: VocabProgress.fromMap(row),
    };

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
    final dueCards = <VocabStudyCard>[];
    final newCards = <VocabStudyCard>[];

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