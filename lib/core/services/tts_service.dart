import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// 全局日语语音朗读 Provider
final ttsServiceProvider = Provider<TtsService>((ref) {
  final service = TtsService();
  ref.onDispose(service.stop);
  return service;
});

/// 日语语音朗读服务（兼容 iOS / Android 与 Edge Web 预览，支持正常/慢速）
class TtsService {
  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;
  bool _voiceSelected = false;
  double? _currentRate;

  double _rateFor({required bool slow}) {
    if (kIsWeb) {
      return slow ? 0.55 : 0.9;
    }
    return slow ? 0.28 : 0.45;
  }

  Future<void> _ensureInitialized() async {
    if (!_initialized) {
      await _tts.setLanguage('ja-JP');
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
      _initialized = true;
    }

    if (!_voiceSelected) {
      await _selectJapaneseVoice();
    }
  }

  Future<void> _selectJapaneseVoice() async {
    var rawVoices = await _tts.getVoices;

    if (rawVoices is! List || rawVoices.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      rawVoices = await _tts.getVoices;
    }

    final jaVoices = [{'name': '', 'locale': ''}]..clear();
    if (rawVoices is List) {
      for (final entry in rawVoices) {
        String name = '';
        String locale = '';

        if (entry is Map) {
          name = (entry['name'] ?? '').toString();
          locale = (entry['locale'] ?? entry['lang'] ?? '').toString();
        } else if (entry is String) {
          name = entry;
        }

        final lowerLocale = locale.toLowerCase();
        final lowerName = name.toLowerCase();
        final isJapanese = lowerLocale.startsWith('ja') ||
            lowerLocale.contains('jp') ||
            lowerName.contains('japanese') ||
            lowerName.contains('japan') ||
            lowerName.contains('haruka') ||
            lowerName.contains('ayumi') ||
            lowerName.contains('ichiro') ||
            lowerName.contains('sayaka');

        if (isJapanese && name.isNotEmpty) {
          jaVoices.add({
            'name': name,
            'locale': locale.isNotEmpty ? locale : 'ja-JP',
          });
        }
      }
    }

    if (jaVoices.isNotEmpty) {
      // 优先选择本地离线日语语音（如 Haruka / Ayumi），避免 Online 语音不稳定
      final offlineVoices = jaVoices
          .where((v) => !v['name']!.toLowerCase().contains('online'))
          .toList();
      final preferred =
          offlineVoices.isNotEmpty ? offlineVoices.first : jaVoices.first;

      await _tts.setVoice(preferred);
      _voiceSelected = true;
      return;
    }

    // Edge 网页端兜底：直接指定已确认存在的本地日语发音人
    if (kIsWeb) {
      await _tts.setVoice({
        'name': 'Microsoft Haruka - Japanese (Japan)',
        'locale': 'ja-JP',
      });
      _voiceSelected = true;
    }
  }

  /// 朗读日语文本（slow: true 时切换为慢速跟读语速）
  Future<void> speak(String text, {bool slow = false}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    await _ensureInitialized();

    final targetRate = _rateFor(slow: slow);
    if (_currentRate != targetRate) {
      await _tts.setSpeechRate(targetRate);
      _currentRate = targetRate;
    }

    // Web 端紧挨着调用 stop() 再 speak() 容易触发 SpeechSynthesisErrorEvent
    if (!kIsWeb) {
      await _tts.stop();
    }
    await _tts.speak(trimmed);
  }

  /// 立即停止当前朗读
  Future<void> stop() async {
    await _tts.stop();
  }
}