import 'dart:js_interop';

import 'package:flutter/foundation.dart';

@JS('__nihongoEdgeTts.canSpeak')
external JSBoolean _jsCanSpeak(JSString text, JSString voice);

@JS('__nihongoEdgeTts.speak')
external JSPromise<JSBoolean> _jsSpeak(
  JSString text,
  JSString voice,
  JSNumber playbackRate,
  JSFunction? onStart,
  JSFunction? onProgress,
);

@JS('__nihongoEdgeTts.stop')
external void _jsStop();

bool canSpeakWithWebEdgeTts({
  required String text,
  required String voice,
}) {
  try {
    return _jsCanSpeak(text.toJS, voice.toJS).toDart;
  } catch (_) {
    return false;
  }
}

Future<bool> speakWithWebEdgeTts({
  required String text,
  required String voice,
  required double playbackRate,
  VoidCallback? onStart,
  void Function(int start, int end)? onProgress,
}) async {
  try {
    final JSFunction? jsOnStart = onStart != null
        ? (() {
            onStart();
          }).toJS
        : null;

    final JSFunction? jsOnProgress = onProgress != null
        ? ((JSNumber start, JSNumber end) {
            onProgress(start.toDartInt, end.toDartInt);
          }).toJS
        : null;

    final result = await _jsSpeak(
      text.toJS,
      voice.toJS,
      playbackRate.toJS,
      jsOnStart,
      jsOnProgress,
    ).toDart;
    return result.toDart;
  } catch (e) {
    if (kDebugMode) {
      debugPrint('[EdgeTTS] Web bridge 异常: $e');
    }
    return false;
  }
}

void stopWebEdgeTts() {
  try {
    _jsStop();
  } catch (_) {}
}