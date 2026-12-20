import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'grammar_model.dart';

final grammarRepositoryProvider = Provider<GrammarRepository>((ref) {
  return GrammarRepository();
});

class GrammarRepository {
  static const _masteredKeyPrefix = 'grammar_mastered_';

  final Map<String, List<GrammarItem>> _cache = {};

  Future<List<GrammarItem>> loadByLevel(String level) async {
    final normalized = level.toUpperCase();
    final cached = _cache[normalized];
    if (cached != null) return cached;

    try {
      final raw = await rootBundle.loadString(
        'assets/data/grammar_${normalized.toLowerCase()}.json',
      );
      final list = (jsonDecode(raw) as List<dynamic>)
          .whereType()
          .map((e) => GrammarItem.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.pattern.isNotEmpty)
          .toList(growable: false);
      _cache[normalized] = list;
      return list;
    } catch (_) {
      return const [];
    }
  }

  Future<Set<int>> getMasteredIds(String level) async {
    final prefs = await SharedPreferences.getInstance();
    final raw =
        prefs.getStringList('$_masteredKeyPrefix${level.toUpperCase()}') ??
        const [];
    return raw.map(int.tryParse).whereType<int>().toSet();
  }

  Future<void> setMastered(String level, int id, bool mastered) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_masteredKeyPrefix${level.toUpperCase()}';
    final ids = await getMasteredIds(level);
    if (mastered) {
      ids.add(id);
    } else {
      ids.remove(id);
    }
    await prefs.setStringList(key, ids.map((e) => e.toString()).toList());
  }

  Future<void> resetLevelProgress(String level) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_masteredKeyPrefix${level.toUpperCase()}');
  }
}
