import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 学习与复习数量设置（本地持久化）
class StudySettings {
  /// 每日新学单词上限
  final int dailyNewLimit;

  /// 每日复习单词上限
  final int dailyReviewLimit;

  /// 单次学习/复习一组包含的单词数
  final int sessionBatchSize;

  const StudySettings({
    this.dailyNewLimit = 20,
    this.dailyReviewLimit = 60,
    this.sessionBatchSize = 15,
  });

  StudySettings copyWith({
    int? dailyNewLimit,
    int? dailyReviewLimit,
    int? sessionBatchSize,
  }) {
    return StudySettings(
      dailyNewLimit: dailyNewLimit ?? this.dailyNewLimit,
      dailyReviewLimit: dailyReviewLimit ?? this.dailyReviewLimit,
      sessionBatchSize: sessionBatchSize ?? this.sessionBatchSize,
    );
  }
}

class StudySettingsNotifier extends Notifier<StudySettings> {
  static const String _keyDailyNew = 'study_daily_new_limit';
  static const String _keyDailyReview = 'study_daily_review_limit';
  static const String _keySessionBatch = 'study_session_batch_size';

  @override
  StudySettings build() {
    _load();
    return const StudySettings();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final dailyNew = prefs.getInt(_keyDailyNew) ?? 20;
    final dailyReview = prefs.getInt(_keyDailyReview) ?? 60;
    final sessionBatch = prefs.getInt(_keySessionBatch) ?? 15;

    state = StudySettings(
      dailyNewLimit: dailyNew,
      dailyReviewLimit: dailyReview,
      sessionBatchSize: sessionBatch,
    );
  }

  Future<void> save({
    required int dailyNewLimit,
    required int dailyReviewLimit,
    required int sessionBatchSize,
  }) async {
    final clampedNew = dailyNewLimit.clamp(5, 200);
    final clampedReview = dailyReviewLimit.clamp(10, 500);
    final clampedBatch = sessionBatchSize.clamp(5, 50);

    state = StudySettings(
      dailyNewLimit: clampedNew,
      dailyReviewLimit: clampedReview,
      sessionBatchSize: clampedBatch,
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyDailyNew, clampedNew);
    await prefs.setInt(_keyDailyReview, clampedReview);
    await prefs.setInt(_keySessionBatch, clampedBatch);
  }
}

final studySettingsProvider =
    NotifierProvider<StudySettingsNotifier, StudySettings>(
  StudySettingsNotifier.new,
);