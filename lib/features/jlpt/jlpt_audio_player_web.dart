import 'dart:js_interop';

import 'package:flutter/foundation.dart';

@JS('__nihongoJlptAudio.play')
external JSPromise<JSBoolean> _jsPlay(
  JSString url,
  JSNumber playbackRate,
  JSFunction? onStart,
  JSFunction? onEnded,
);

@JS('__nihongoJlptAudio.stop')
external void _jsStop();

@JS('__nihongoEdgeTts.canSpeak')
external JSBoolean _jsEdgeCanSpeak(JSString text, JSString voice);

@JS('__nihongoEdgeTts.speak')
external JSPromise<JSBoolean> _jsEdgeSpeak(
  JSString text,
  JSString voice,
  JSNumber playbackRate,
  JSFunction? onStart,
  JSFunction? onProgress,
);

@JS('__nihongoEdgeTts.stop')
external void _jsEdgeStop();

String _voiceForRole(String role) {
  final r = role.trim().toLowerCase();
  if (r == 'male' || r.contains('男')) return 'ja-JP-KeitaNeural';
  return 'ja-JP-NanamiNeural';
}

Future<bool> playJlptUrlAudio({
  required String url,
  double playbackRate = 1.0,
  VoidCallback? onStart,
  VoidCallback? onEnded,
}) async {
  try {
    final JSFunction? jsOnStart = onStart != null
        ? (() {
            onStart();
          }).toJS
        : null;
    final JSFunction? jsOnEnded = onEnded != null
        ? (() {
            onEnded();
          }).toJS
        : null;

    final result = await _jsPlay(
      url.toJS,
      playbackRate.toJS,
      jsOnStart,
      jsOnEnded,
    ).toDart;
    return result.toDart;
  } catch (_) {
    return false;
  }
}

void stopJlptUrlAudio() {
  try {
    _jsStop();
  } catch (_) {}
}

bool canPlayLiveTtsTurn({
  required String text,
  required String role,
}) {
  try {
    return _jsEdgeCanSpeak(text.toJS, _voiceForRole(role).toJS).toDart;
  } catch (_) {
    return false;
  }
}

Future<bool> playLiveTtsTurn({
  required String text,
  required String role,
  double playbackRate = 1.0,
}) async {
  try {
    final result = await _jsEdgeSpeak(
      text.toJS,
      _voiceForRole(role).toJS,
      playbackRate.toJS,
      null,
      null,
    ).toDart;
    return result.toDart;
  } catch (_) {
    return false;
  }
}

void stopLiveTtsTurn() {
  try {
    _jsEdgeStop();
  } catch (_) {}
}