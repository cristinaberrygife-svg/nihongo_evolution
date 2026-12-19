import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'study_settings_service.dart';

/// 弹出学习与复习数量设置对话框，返回 true 表示用户点击了保存
Future<bool> showStudySettingsDialog(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => const _StudySettingsDialog(),
  );
  return result == true;
}

class _StudySettingsDialog extends ConsumerStatefulWidget {
  const _StudySettingsDialog();

  @override
  ConsumerState<_StudySettingsDialog> createState() =>
      _StudySettingsDialogState();
}

class _StudySettingsDialogState extends ConsumerState<_StudySettingsDialog> {
  late int _dailyNew;
  late int _dailyReview;
  late int _sessionBatch;

  @override
  void initState() {
    super.initState();
    final current = ref.read(studySettingsProvider);
    _dailyNew = current.dailyNewLimit;
    _dailyReview = current.dailyReviewLimit;
    _sessionBatch = current.sessionBatchSize;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('学习计划设置'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSliderRow(
              label: '每日新学上限',
              value: _dailyNew,
              min: 5,
              max: 200,
              divisions: 39,
              unit: '词',
              onChanged: (v) => setState(() => _dailyNew = v),
            ),
            const SizedBox(height: 12),
            _buildSliderRow(
              label: '每日复习上限',
              value: _dailyReview,
              min: 10,
              max: 500,
              divisions: 49,
              unit: '词',
              onChanged: (v) => setState(() => _dailyReview = v),
            ),
            const SizedBox(height: 12),
            _buildSliderRow(
              label: '单次复习数量',
              value: _sessionBatch,
              min: 5,
              max: 50,
              divisions: 9,
              unit: '词/组',
              onChanged: (v) => setState(() => _sessionBatch = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () async {
            await ref.read(studySettingsProvider.notifier).save(
                  dailyNewLimit: _dailyNew,
                  dailyReviewLimit: _dailyReview,
                  sessionBatchSize: _sessionBatch,
                );
            if (context.mounted) {
              Navigator.of(context).pop(true);
            }
          },
          child: const Text('保存'),
        ),
      ],
    );
  }

  Widget _buildSliderRow({
    required String label,
    required int value,
    required int min,
    required int max,
    required int divisions,
    required String unit,
    required ValueChanged<int> onChanged,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 14)),
            Text(
              '$value $unit',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colorScheme.primary,
              ),
            ),
          ],
        ),
        Slider(
          value: value.toDouble().clamp(min.toDouble(), max.toDouble()),
          min: min.toDouble(),
          max: max.toDouble(),
          divisions: divisions,
          onChanged: (v) => onChanged(v.round()),
        ),
      ],
    );
  }
}