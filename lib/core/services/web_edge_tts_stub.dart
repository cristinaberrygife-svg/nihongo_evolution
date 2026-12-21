import 'package:flutter/foundation.dart';

bool canSpeakWithWebEdgeTts({
  required String text,
  required String voice,
}) => false;

Future<bool> speakWithWebEdgeTts({
  required String text,
  required String voice,
  required double playbackRate,
  VoidCallback? onStart,
  void Function(int start, int end)? onProgress,
}) async {
  return false;
}

void stopWebEdgeTts() {}