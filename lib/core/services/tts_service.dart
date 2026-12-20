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
  final String? quality;
  final String? gender;
  final String? identifier;

  const _VoiceInfo({
    required this.name,
    required this.locale,
    this.quality,
    this.gender,
    this.identifier,
  });

  String get cacheKey {
    final id = identifier?.trim();
    if (id != null && id.isNotEmpty) return id;
    return name;
  }

  Map<String, String> toVoicePayload({required bool preferIdentifier}) {
    final id = identifier?.trim();
    if (preferIdentifier && id != null && id.isNotEmpty) {
      return <String, String>{'identifier': id, 'locale': locale};
    }
    return <String, String>{'name': name, 'locale': locale};
  }

  @override
  String toString() {
    return '_VoiceInfo(name: $name, locale: $locale, quality: $quality, '
        'gender: $gender, identifier: $identifier)';
  }
}

enum _SetVoiceStatus { confirmedSuccess, unconfirmedNull, failed }

/// 日语语音朗读服务：支持高质量声线识别、角色音色与精准起止/进度回调
class TtsService {
  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;
  List<_VoiceInfo> _jaVoices = const [];
  String? _activeVoiceKey;
  double? _currentRate;
  double? _currentPitch;

  int _speakSeq = 0;
  Completer<void>? _activeSpeakCompleter;
  VoidCallback? _onStartCallback;
  void Function(int start, int end)? _onProgressCallback;

  bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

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
      'otoya',
      'hattori',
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

  String? _safeStringField(Map<dynamic, dynamic> map, List<String> keys) {
    for (final key in keys) {
      if (!map.containsKey(key)) continue;
      final value = map[key];
      if (value == null) continue;
      final str = value.toString().trim();
      if (str.isNotEmpty) return str;
    }
    return null;
  }

  _VoiceInfo? _parseVoiceEntry(dynamic entry) {
    if (entry is Map) {
      final name = _safeStringField(entry, const ['name']) ?? '';
      final identifier = _safeStringField(entry, const ['identifier', 'id']);
      final locale =
          _safeStringField(entry, const ['locale', 'lang', 'language']) ??
          'ja-JP';
      final quality = _safeStringField(entry, const ['quality']);
      final gender = _safeStringField(entry, const ['gender']);

      final effectiveName = name.isNotEmpty ? name : (identifier ?? '');
      if (effectiveName.isEmpty) return null;

      return _VoiceInfo(
        name: effectiveName,
        locale: locale,
        quality: quality,
        gender: gender,
        identifier: identifier,
      );
    }

    if (entry is String) {
      final trimmed = entry.trim();
      if (trimmed.isEmpty) return null;
      return _VoiceInfo(name: trimmed, locale: 'ja-JP');
    }

    return null;
  }

  bool _isJapaneseVoice(_VoiceInfo voice) {
    final lowerLocale = voice.locale.toLowerCase();
    final lowerName = voice.name.toLowerCase();
    final lowerId = (voice.identifier ?? '').toLowerCase();

    return lowerLocale.startsWith('ja') ||
        lowerLocale.contains('jp') ||
        lowerId.contains('.ja-') ||
        lowerId.contains('ja_') ||
        lowerName.contains('japanese') ||
        lowerName.contains('japan') ||
        lowerName.contains('kyoko') ||
        lowerName.contains('otoya') ||
        lowerName.contains('hattori') ||
        lowerName.contains('nanami') ||
        lowerName.contains('keita') ||
        lowerName.contains('aoi') ||
        lowerName.contains('haruka') ||
        lowerName.contains('ayumi') ||
        lowerName.contains('ichiro') ||
        lowerName.contains('sayaka');
  }

  /// 仅保留原始 quality 值，不对未经验证的数字或未知字符串做等级假设。
  int _qualitySortHint(_VoiceInfo voice) {
    final rawQuality = voice.quality?.trim();
    if (rawQuality == null || rawQuality.isEmpty) return 0;

    final lower = rawQuality.toLowerCase();
    if (lower.contains('premium')) return 3;
    if (lower.contains('enhanced') || lower.contains('optimized')) return 2;
    if (lower.contains('default') || lower.contains('normal')) return 1;
    return 0;
  }

  int _voiceScore(_VoiceInfo voice) {
    var score = _qualitySortHint(voice) * 50;
    final n = voice.name.toLowerCase();
    final id = (voice.identifier ?? '').toLowerCase();

    if (n.contains('kyoko')) score += 120;
    if (n.contains('natural') || n.contains('neural')) score += 80;
    if (n.contains('premium') || n.contains('enhanced')) score += 50;
    if (id.contains('premium') || id.contains('enhanced')) score += 30;
    if (n.contains('otoya') ||
        n.contains('nanami') ||
        n.contains('keita') ||
        n.contains('aoi')) {
      score += 20;
    }
    if (n.contains('online')) score += 15;
    if (n.contains('desktop') || n.contains('haruka') || n.contains('ayumi')) {
      score -= 15;
    }
    return score;
  }

  /// 男女声判断优先依据实际返回的 gender 字段；缺失时再回退到 name 与 identifier。
  bool? _genderFromField(_VoiceInfo voice) {
    final g = voice.gender?.toLowerCase().trim();
    if (g == null || g.isEmpty) return null;

    if (g == 'male' || g == 'm' || g == '1' || g.startsWith('male')) {
      return true;
    }
    if (g == 'female' || g == 'f' || g == '2' || g.startsWith('female')) {
      return false;
    }
    return null;
  }

  bool _isMaleVoice(_VoiceInfo voice) {
    final fromField = _genderFromField(voice);
    if (fromField != null) return fromField;

    final combined = '${voice.name} ${voice.identifier ?? ''}'.toLowerCase();
    return combined.contains('otoya') ||
        combined.contains('hattori') ||
        combined.contains('keita') ||
        combined.contains('ichiro') ||
        combined.contains('naoki') ||
        combined.contains('daichi') ||
        combined.contains('male');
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
      try {
        rawVoices = await _tts.getVoices;
      } catch (e, st) {
        if (kDebugMode) {
          debugPrint('[TTS][Diag] getVoices 异常 (attempt=${attempt + 1}): $e');
          debugPrint('[TTS][Diag] stack: $st');
        }
        rawVoices = null;
      }
      if (rawVoices is List && rawVoices.isNotEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }

    if (rawVoices is! List || rawVoices.isEmpty) {
      if (kDebugMode) {
        debugPrint('[TTS][Diag] getVoices 未返回有效列表: $rawVoices');
      }
      return;
    }

    final voices = <_VoiceInfo>[];
    for (var i = 0; i < rawVoices.length; i++) {
      final entry = rawVoices[i];
      final parsed = _parseVoiceEntry(entry);
      if (parsed == null || !_isJapaneseVoice(parsed)) continue;

      voices.add(parsed);
      if (kDebugMode) {
        final rawMap = entry is Map
            ? Map<String, dynamic>.fromEntries(
                entry.entries.map((e) => MapEntry(e.key.toString(), e.value)),
              )
            : <String, dynamic>{'raw': entry};
        debugPrint(
          '[TTS][Diag] JA Voice[$i]: name=${parsed.name} | '
          'locale=${parsed.locale} | quality=${parsed.quality ?? '<null>'} | '
          'gender=${parsed.gender ?? '<null>'} | identifier=${parsed.identifier ?? '<null>'} | '
          'score=${_voiceScore(parsed)} | raw=$rawMap',
        );
      }
    }

    voices.sort((a, b) {
      final byScore = _voiceScore(b).compareTo(_voiceScore(a));
      if (byScore != 0) return byScore;
      return a.cacheKey.compareTo(b.cacheKey);
    });
    _jaVoices = voices;

    if (kDebugMode && _jaVoices.isNotEmpty) {
      debugPrint(
        '[TTS] 可用日语声线前 3 名: '
        '${_jaVoices.take(3).map((v) => '${v.name}(q=${v.quality ?? '<null>'},id=${v.identifier ?? '<null>'})').join(' | ')}',
      );
    }
  }

  /// flutter_tts 在部分平台/版本上 setVoice 可能返回 1/true 或 null（无法确认是否生效）。
  /// 仅在明确返回成功标识时视为 confirmedSuccess；返回 null 标记为 unconfirmedNull 且不写入缓存。
  _SetVoiceStatus _classifySetVoiceResult(dynamic result) {
    if (result == null) return _SetVoiceStatus.unconfirmedNull;
    if (result is bool) {
      return result ? _SetVoiceStatus.confirmedSuccess : _SetVoiceStatus.failed;
    }
    if (result is num) {
      return result != 0
          ? _SetVoiceStatus.confirmedSuccess
          : _SetVoiceStatus.failed;
    }
    final lower = result.toString().trim().toLowerCase();
    if (lower == 'true' || lower == 'ok' || lower == '1') {
      return _SetVoiceStatus.confirmedSuccess;
    }
    if (lower == 'false' || lower == '0' || lower.contains('error')) {
      return _SetVoiceStatus.failed;
    }
    return _SetVoiceStatus.unconfirmedNull;
  }

  Future<_SetVoiceStatus> _trySetVoice(
    _VoiceInfo voice, {
    required bool preferId,
  }) async {
    final payload = voice.toVoicePayload(preferIdentifier: preferId);
    try {
      final result = await _tts.setVoice(payload);
      final status = _classifySetVoiceResult(result);
      if (kDebugMode) {
        debugPrint(
          '[TTS][Diag] setVoice payload=$payload -> result=$result (status=$status)',
        );
      }
      if (status == _SetVoiceStatus.confirmedSuccess) {
        _activeVoiceKey = voice.cacheKey;
      } else if (status == _SetVoiceStatus.unconfirmedNull && kDebugMode) {
        debugPrint(
          '[TTS][Diag] setVoice 返回 null/无法确认生效，未写入缓存: ${voice.cacheKey}',
        );
      }
      return status;
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('[TTS][Diag] setVoice 异常 payload=$payload: $e');
        debugPrint('[TTS][Diag] stack: $st');
      }
      return _SetVoiceStatus.failed;
    }
  }

  Future<void> _applyVoiceForSpeaker(String? speaker) async {
    if (_jaVoices.isEmpty) return;

    final hasExplicitSpeaker = speaker != null && speaker.trim().isNotEmpty;
    final preferMale = _isMaleSpeaker(speaker);

    final _VoiceInfo chosen;
    if (!hasExplicitSpeaker) {
      chosen = _jaVoices.firstWhere(
        (v) => v.name.toLowerCase().contains('kyoko'),
        orElse: () => _jaVoices.first,
      );
    } else if (preferMale) {
      chosen = _jaVoices.firstWhere(
        (v) => _isMaleVoice(v),
        orElse: () => _jaVoices.first,
      );
    } else {
      chosen = _jaVoices.firstWhere(
        (v) {
          if (_isMaleVoice(v)) return false;
          return v.name.toLowerCase().contains('kyoko');
        },
        orElse: () => _jaVoices.firstWhere(
          (v) => _genderFromField(v) == false,
          orElse: () => _jaVoices.first,
        ),
      );
    }

    if (kDebugMode) {
      debugPrint(
        '[TTS][Diag] 最终选择声线: ${chosen.toString()} '
        '(cacheKey=${chosen.cacheKey}, speaker=$speaker, preferMale=$preferMale)',
      );
    }

    if (_activeVoiceKey == chosen.cacheKey) {
      return;
    }

    var status = _SetVoiceStatus.failed;
    if (_isIos) {
      final hasId =
          chosen.identifier != null && chosen.identifier!.trim().isNotEmpty;
      if (hasId) {
        status = await _trySetVoice(chosen, preferId: true);
      }
      if (status != _SetVoiceStatus.confirmedSuccess) {
        status = await _trySetVoice(chosen, preferId: false);
      }
    } else {
      status = await _trySetVoice(chosen, preferId: false);
    }

    if (status != _SetVoiceStatus.confirmedSuccess &&
        chosen.cacheKey != _jaVoices.first.cacheKey) {
      final fallback = _jaVoices.first;
      if (kDebugMode) {
        debugPrint(
          '[TTS][Diag] 主选声线未确认生效 (status=$status)，回退至候补声线: ${fallback.toString()}',
        );
      }
      var fallbackStatus = _SetVoiceStatus.failed;
      if (_isIos &&
          fallback.identifier != null &&
          fallback.identifier!.trim().isNotEmpty) {
        fallbackStatus = await _trySetVoice(fallback, preferId: true);
      }
      if (fallbackStatus != _SetVoiceStatus.confirmedSuccess) {
        fallbackStatus = await _trySetVoice(fallback, preferId: false);
      }
      if (fallbackStatus != _SetVoiceStatus.confirmedSuccess) {
        if (kDebugMode) {
          debugPrint(
            '[TTS][Diag] 回退声线设置失败 (status=$fallbackStatus)，不更新缓存: ${fallback.cacheKey}',
          );
        }
        return;
      }
      status = fallbackStatus;
    }

    if (kDebugMode && status == _SetVoiceStatus.confirmedSuccess) {
      debugPrint('[TTS] 当前已确认生效声线标识: $_activeVoiceKey');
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

    final maxWaitMs = (trimmed.length * (slow ? 600 : 420) + 4000).clamp(
      5000,
      25000,
    );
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
