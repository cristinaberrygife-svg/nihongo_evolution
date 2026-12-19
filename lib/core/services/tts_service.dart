import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// 全局日语语音朗读 Provider
final ttsServiceProvider = Provider<TtsService>((ref) {
  final service = TtsService();
  ref.onDispose(service.stop);
  return service;
});

class _VoiceInfo {
  final String name;
  final String locale;

  const _VoiceInfo({
    required this.name,
    required this.locale,
  });
}

/// 日语语音朗读服务：支持 Natural/Neural 拟真人声、角色音色与精准起止/进度回调
class TtsService {
  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;
  List<_VoiceInfo> _jaVoices = const [];
  String? _activeVoiceName;
  double? _currentRate;
  double? _currentPitch;

  int _speakSeq = 0;
  Completer<void>? _activeSpeakCompleter;
  VoidCallback? _onStartCallback;
  void Function(int start, int end)? _onProgressCallback;

  double _rateFor({required bool slow}) {
    if (kIsWeb) {
      return slow ? 0.68 : 0.98;
    }
    return slow ? 0.34 : 0.52;
  }

  bool _isMaleSpeaker(String? speaker) {
    if (speaker == null || speaker.isEmpty) return false;
    const maleHints = [
      '先生',
      '教授',
      '部長',
      '司会',
      'ケン',
      'ハル',
      '田中',
      '男',
      'keita',
      'ichiro',
      'naoki',
      'daichi',
    ];
    final lower = speaker.toLowerCase();
    return maleHints.any((h) => lower.contains(h.toLowerCase()));
  }

  double _pitchForSpeaker(String? speaker) {
    if (speaker == null || speaker.isEmpty) return 1.0;
    return _isMaleSpeaker(speaker) ? 0.92 : 1.05;
  }

  void _finishActiveSpeak() {
    final completer = _activeSpeakCompleter;
    _activeSpeakCompleter = null;
    _onStartCallback = null;
    _onProgressCallback = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  Future<void> _ensureInitialized() async {
    if (!_initialized) {
      await _tts.setLanguage('ja-JP');
      await _tts.setVolume(1.0);

      _tts.setStartHandler(() {
        _onStartCallback?.call();
      });
      _tts.setProgressHandler((String text, int start, int end, String word) {
        _onProgressCallback?.call(start, end);
      });
      _tts.setCompletionHandler(() {
        _finishActiveSpeak();
      });
      _tts.setCancelHandler(() {
        _finishActiveSpeak();
      });
      _tts.setErrorHandler((dynamic message) {
        if (kDebugMode) {
          debugPrint('[TTS] 朗读错误: $message');
        }
        _finishActiveSpeak();
      });

      _initialized = true;
    }

    if (_jaVoices.isEmpty) {
      await _loadJapaneseVoices();
    }
  }

  Future<void> _loadJapaneseVoices() async {
    dynamic rawVoices;
    for (var attempt = 0; attempt < 3; attempt++) {
      rawVoices = await _tts.getVoices;
      if (rawVoices is List && rawVoices.isNotEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }

    if (rawVoices is! List || rawVoices.isEmpty) return;

    final voices = <_VoiceInfo>[];
    for (final entry in rawVoices) {
      var name = '';
      var locale = '';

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
          lowerName.contains('nanami') ||
          lowerName.contains('keita') ||
          lowerName.contains('aoi') ||
          lowerName.contains('haruka') ||
          lowerName.contains('ayumi') ||
          lowerName.contains('ichiro') ||
          lowerName.contains('sayaka');

      if (isJapanese && name.isNotEmpty) {
        voices.add(
          _VoiceInfo(
            name: name,
            locale: locale.isNotEmpty ? locale : 'ja-JP',
          ),
        );
      }
    }

    voices.sort(
      (a, b) => _voiceScore(b.name).compareTo(_voiceScore(a.name)),
    );
    _jaVoices = voices;

    if (kDebugMode && _jaVoices.isNotEmpty) {
      debugPrint(
        '[TTS] 可用日语声线前 3 名: '
        '${_jaVoices.take(3).map((v) => v.name).join(' | ')}',
      );
    }
  }

  int _voiceScore(String name) {
    final n = name.toLowerCase();
    var score = 0;
    if (n.contains('natural') || n.contains('neural')) score += 100;
    if (n.contains('premium') || n.contains('enhanced')) score += 70;
    if (n.contains('nanami') || n.contains('keita') || n.contains('aoi')) {
      score += 40;
    }
    if (n.contains('online')) score += 25;
    if (n.contains('desktop') || n.contains('haruka') || n.contains('ayumi')) {
      score -= 15;
    }
    return score;
  }

  Future<void> _applyVoiceForSpeaker(String? speaker) async {
    if (_jaVoices.isEmpty) return;

    final preferMale = _isMaleSpeaker(speaker);
    final chosen = preferMale
        ? _jaVoices.firstWhere(
            (v) {
              final n = v.name.toLowerCase();
              return n.contains('keita') ||
                  n.contains('ichiro') ||
                  n.contains('naoki') ||
                  n.contains('daichi') ||
                  n.contains('male');
            },
            orElse: () => _jaVoices.first,
          )
        : _jaVoices.firstWhere(
            (v) {
              final n = v.name.toLowerCase();
              return n.contains('nanami') ||
                  n.contains('aoi') ||
                  n.contains('natural') ||
                  n.contains('neural');
            },
            orElse: () => _jaVoices.first,
          );

    if (_activeVoiceName != chosen.name) {
      await _tts.setVoice({
        'name': chosen.name,
        'locale': chosen.locale,
      });
      _activeVoiceName = chosen.name;
      if (kDebugMode) {
        debugPrint('[TTS] 当前选用声线: ${chosen.name}');
      }
    }
  }

  /// 朗读日语文本，并在语音真正播完时返回（支持实时起播与逐词位置回调）
  Future<void> speak(
    String text, {
    bool slow = false,
    String? speaker,
    VoidCallback? onStart,
    void Function(int start, int end)? onProgress,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    final seq = ++_speakSeq;
    final wasSpeaking =
        _activeSpeakCompleter != null && !_activeSpeakCompleter!.isCompleted;
    _finishActiveSpeak();

    await _ensureInitialized();
    if (_speakSeq != seq) return;

    await _applyVoiceForSpeaker(speaker);
    if (_speakSeq != seq) return;

    final targetRate = _rateFor(slow: slow);
    if (_currentRate != targetRate) {
      await _tts.setSpeechRate(targetRate);
      _currentRate = targetRate;
    }

    final targetPitch = _pitchForSpeaker(speaker);
    if (_currentPitch != targetPitch) {
      await _tts.setPitch(targetPitch);
      _currentPitch = targetPitch;
    }

    // 切句时先清空旧语音；Web 端留出 60ms 间隔防止触发 SpeechSynthesisErrorEvent
    if (wasSpeaking || !kIsWeb) {
      await _tts.stop();
      if (kIsWeb) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
    }
    if (_speakSeq != seq) return;

    final completer = Completer<void>();
    _activeSpeakCompleter = completer;
    _onStartCallback = onStart;
    _onProgressCallback = onProgress;

    await _tts.speak(trimmed);

    final maxWaitMs =
        (trimmed.length * (slow ? 600 : 420) + 4000).clamp(5000, 25000);
    await completer.future.timeout(
      Duration(milliseconds: maxWaitMs),
      onTimeout: () {},
    );

    if (_speakSeq == seq) {
      _finishActiveSpeak();
    }
  }

  /// 立即停止当前朗读
  Future<void> stop() async {
    _speakSeq++;
    _finishActiveSpeak();
    await _tts.stop();
  }
}