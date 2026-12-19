import 'package:nihongo_evolution/features/vocab/vocab_model.dart';

/// 用户的四档记忆反馈（对标 Anki / SM-2 标准）
enum ReviewRating {
  again, // 忘记（10 分钟后重来）
  hard, // 模糊（缩短下次间隔）
  good, // 认识（按标准遗忘曲线递增）
  easy, // 秒懂（大幅拉长下次间隔）
}

/// SM-2 间隔重复算法引擎
class SrsCalculator {
  static VocabProgress calculateNext(
    VocabProgress current,
    ReviewRating rating, {
    DateTime? now,
  }) {
    final nowTime = now ?? DateTime.now();
    final nowMs = nowTime.millisecondsSinceEpoch;

    // 忘记：重置连续答对次数，10 分钟后再次推送复习
    if (rating == ReviewRating.again) {
      final newEase = (current.easeFactor - 0.2).clamp(1.3, 3.0).toDouble();
      final nextMs =
          nowTime.add(const Duration(minutes: 10)).millisecondsSinceEpoch;

      return VocabProgress(
        vocabId: current.vocabId,
        status: 1,
        intervalDays: 0,
        easeFactor: newEase,
        repetitions: 0,
        nextReviewAt: nextMs,
        updatedAt: nowMs,
      );
    }

    // 将反馈映射为 SM-2 质量分（3=模糊, 4=认识, 5=秒懂）
    final int quality = switch (rating) {
      ReviewRating.hard => 3,
      ReviewRating.good => 4,
      ReviewRating.easy => 5,
      ReviewRating.again => 1,
    };

    // 动态调整简易度系数（Ease Factor），下限锁在 1.3 防止陷入死循环
    final double newEase = (current.easeFactor +
            (0.1 - (5 - quality) * (0.08 + (5 - quality) * 0.02)))
        .clamp(1.3, 3.0)
        .toDouble();

    // 计算下一次复习间隔（天）
    double newInterval;
    if (current.repetitions == 0) {
      newInterval = rating == ReviewRating.easy ? 4.0 : 1.0;
    } else if (current.repetitions == 1) {
      newInterval = switch (rating) {
        ReviewRating.hard => 3.0,
        ReviewRating.easy => 8.0,
        _ => 6.0,
      };
    } else {
      newInterval = current.intervalDays * newEase;
      if (rating == ReviewRating.hard) {
        newInterval *= 0.8;
      } else if (rating == ReviewRating.easy) {
        newInterval *= 1.3;
      }
    }

    // 保留 1 位小数，避免浮点数过长
    newInterval = double.parse(newInterval.toStringAsFixed(1));

    final int newRepetitions = current.repetitions + 1;
    final int newStatus = newInterval >= 21.0 ? 2 : 1;
    final int nextMs = nowTime
        .add(Duration(hours: (newInterval * 24).round()))
        .millisecondsSinceEpoch;

    return VocabProgress(
      vocabId: current.vocabId,
      status: newStatus,
      intervalDays: newInterval,
      easeFactor: double.parse(newEase.toStringAsFixed(2)),
      repetitions: newRepetitions,
      nextReviewAt: nextMs,
      updatedAt: nowMs,
    );
  }
}