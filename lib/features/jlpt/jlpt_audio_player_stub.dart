import 'package:flutter/foundation.dart';

Future<bool> playJlptUrlAudio({
  required String url,
  double playbackRate = 1.0,
  VoidCallback? onStart,
  VoidCallback? onEnded,
}) async {
  return false;
}

void stopJlptUrlAudio() {}

bool canPlayLiveTtsTurn({
  required String text,
  required String role,
}) => false;

Future<bool> playLiveTtsTurn({
  required String text,
  required String role,
  double playbackRate = 1.0,
}) async {
  return false;
}

void stopLiveTtsTurn() {}