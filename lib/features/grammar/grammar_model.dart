import 'package:nihongo_evolution/features/vocab/vocab_model.dart';

/// 语法条目模型（对应 assets/data/grammar_n5.json ~ grammar_n1.json）
class GrammarItem {
  const GrammarItem({
    required this.id,
    required this.level,
    required this.pattern,
    required this.meaning,
    this.connection = '',
    this.nuance = '',
    this.exampleJp = '',
    this.exampleCn = '',
    this.memoryTip = '',
    this.exampleTokens = const [],
  });

  final int id;
  final String level;
  final String pattern;
  final String meaning;
  final String connection;
  final String nuance;
  final String exampleJp;
  final String exampleCn;
  final String memoryTip;
  final List<ExampleToken> exampleTokens;

  factory GrammarItem.fromJson(Map<String, dynamic> json) {
    return GrammarItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      level: (json['level'] ?? '').toString(),
      pattern: (json['pattern'] ?? '').toString(),
      meaning: (json['meaning'] ?? '').toString(),
      connection: (json['connection'] ?? '').toString(),
      nuance: (json['nuance'] ?? '').toString(),
      exampleJp: (json['exampleJp'] ?? '').toString(),
      exampleCn: (json['exampleCn'] ?? '').toString(),
      memoryTip: (json['memoryTip'] ?? '').toString(),
      exampleTokens: parseExampleTokens(json['exampleTokens']),
    );
  }
}
