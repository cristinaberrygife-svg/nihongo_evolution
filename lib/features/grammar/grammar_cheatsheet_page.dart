import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

class GrammarCheatsheetPage extends StatefulWidget {
  const GrammarCheatsheetPage({super.key});

  @override
  State<GrammarCheatsheetPage> createState() => _GrammarCheatsheetPageState();
}

class _GrammarCheatsheetPageState extends State<GrammarCheatsheetPage> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String _adverbCategory = '全部';

  bool _loading = true;
  String? _error;

  List<dynamic> _specialVerbs = [];
  List<dynamic> _adverbs = [];
  List<dynamic> _confusables = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    try {
      final raw = await rootBundle.loadString(
        'assets/data/grammar_cheatsheet.json',
      );
      final decoded = jsonDecode(raw) as Map;
      if (!mounted) return;
      setState(() {
        _specialVerbs = List<dynamic>.from(
          decoded['specialGodanVerbs'] as List? ?? const [],
        );
        _adverbs = List<dynamic>.from(
          decoded['correlativeAdverbs'] as List? ?? const [],
        );
        _confusables = List<dynamic>.from(
          decoded['confusableGroups'] as List? ?? const [],
        );
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '速查数据加载失败：$e';
        _loading = false;
      });
    }
  }

  bool _matches(Iterable<Object?> fields) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    for (final f in fields) {
      if (f != null && f.toString().toLowerCase().contains(q)) {
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('语法速查专题'),
          bottom: const TabBar(
            tabs: [
              Tab(text: '特殊一类动词'),
              Tab(text: '呼应副词'),
              Tab(text: '易混辨析'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error!, textAlign: TextAlign.center),
                ),
              )
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                    child: TextField(
                      controller: _searchController,
                      onChanged: (v) => setState(() => _query = v),
                      decoration: InputDecoration(
                        hintText: '搜索词条、假名、句型或中文释义…',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _query.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.clear),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _query = '');
                                },
                              ),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        _buildSpecialVerbsTab(cs),
                        _buildAdverbsTab(cs),
                        _buildConfusablesTab(cs),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildSpecialVerbsTab(ColorScheme cs) {
    final filtered = _specialVerbs.where((raw) {
      final v = raw as Map;
      return _matches([
        v['word'],
        v['reading'],
        v['meaning'],
        v['masu'],
        v['te'],
        v['nai'],
        v['trap'],
        v['level'],
      ]);
    }).toList();

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
      itemCount: filtered.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Card(
            color: cs.primaryContainer,
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                '口诀：长着二类（一段）脸（词尾为 い段/え段 + る），却按一类（五段）变形（ます→ります，て→って，ない→らない）。共 ${filtered.length} 条。',
                style: TextStyle(color: cs.onPrimaryContainer, height: 1.4),
              ),
            ),
          );
        }

        final v = filtered[index - 1] as Map;
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '${v['word']}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '（${v['reading']}）',
                      style: TextStyle(color: cs.primary, fontSize: 14),
                    ),
                    const Spacer(),
                    _levelBadge(cs, '${v['level']}'),
                  ],
                ),
                const SizedBox(height: 4),
                Text('${v['meaning']}', style: const TextStyle(fontSize: 15)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _chip(cs, 'ます形: ${v['masu']}'),
                    _chip(cs, 'て形: ${v['te']}'),
                    _chip(cs, 'ない形: ${v['nai']}'),
                  ],
                ),
                if ((v['trap'] as String? ?? '').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    '避坑：${v['trap']}',
                    style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAdverbsTab(ColorScheme cs) {
    final categories = <String>['全部'];
    for (final raw in _adverbs) {
      final a = raw as Map;
      final cat = '${a['category']}';
      if (!categories.contains(cat)) categories.add(cat);
    }

    final filtered = _adverbs.where((raw) {
      final a = raw as Map;
      if (_adverbCategory != '全部' && a['category'] != _adverbCategory) {
        return false;
      }
      return _matches([
        a['category'],
        a['adverb'],
        a['ending'],
        a['meaning'],
        a['exampleJp'],
        a['exampleCn'],
        a['level'],
      ]);
    }).toList();

    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: categories.map((cat) {
              final selected = _adverbCategory == cat;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(cat),
                  selected: selected,
                  onSelected: (_) => setState(() => _adverbCategory = cat),
                ),
              );
            }).toList(),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
            itemCount: filtered.length,
            itemBuilder: (context, index) {
              final a = filtered[index] as Map;
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${a['adverb']}  +  ${a['ending']}',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: cs.primary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _levelBadge(cs, '${a['level']}'),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${a['meaning']}',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${a['exampleJp']}',
                              style: const TextStyle(fontSize: 14, height: 1.4),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${a['exampleCn']}',
                              style: TextStyle(
                                fontSize: 13,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildConfusablesTab(ColorScheme cs) {
    final filtered = _confusables.where((raw) {
      final g = raw as Map;
      final items = g['items'] as List? ?? const [];
      final flatFields = <Object?>[g['title'], g['level'], g['summary']];
      for (final it in items) {
        if (it is Map) {
          flatFields.addAll([it['form'], it['point'], it['example']]);
        }
      }
      return _matches(flatFields);
    }).toList();

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
      itemCount: filtered.length,
      itemBuilder: (context, index) {
        final g = filtered[index] as Map;
        final items = g['items'] as List? ?? const [];

        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            initiallyExpanded: index < 2 || _query.trim().isNotEmpty,
            title: Text(
              '${g['id']}. ${g['title']}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${g['summary']}',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
            ),
            trailing: _levelBadge(cs, '${g['level']}'),
            childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: items.map((raw) {
              final it = raw as Map;
              return Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${it['form']}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: cs.primary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${it['point']}',
                      style: const TextStyle(fontSize: 13.5, height: 1.4),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '例：${it['example']}',
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        );
      },
    );
  }

  Widget _levelBadge(ColorScheme cs, String level) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: cs.secondaryContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        level,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: cs.onSecondaryContainer,
        ),
      ),
    );
  }

  Widget _chip(ColorScheme cs, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(text, style: const TextStyle(fontSize: 12.5)),
    );
  }
}
