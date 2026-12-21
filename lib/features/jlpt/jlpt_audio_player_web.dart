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