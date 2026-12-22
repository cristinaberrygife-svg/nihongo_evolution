import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nihongo_evolution/core/services/tts_service.dart';
import 'package:nihongo_evolution/widgets/kumo_press.dart';

class GrammarCheatsheetPage extends ConsumerStatefulWidget {
  const GrammarCheatsheetPage({super.key});

  @override
  ConsumerState<GrammarCheatsheetPage> createState() =>
      _GrammarCheatsheetPageState();
}

class _GrammarCheatsheetPageState extends ConsumerState<GrammarCheatsheetPage> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String _adverbCategory = '全部';
  String _keigoCategory = '全部';

  bool _loading = true;
  String? _error;

  List<dynamic> _specialVerbs = [];
  List<dynamic> _adverbs = [];
  List<dynamic> _confusables = [];
  List<dynamic> _keigoList = [];
  List<dynamic> _counterList = [];

  VoidCallback? _stopTts;
  String? _speakingKey;
  int _speakTicket = 0;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _stopTts?.call();
    _searchController.dispose();
    super.dispose();
  }

  String _cleanSpeechText(String text) {
    return text
        .replaceAll(RegExp(r'（[^）]*）'), '')
        .replaceAll('／', '。')
        .replaceAll('—', '')
        .trim();
  }

  Future<void> _speak(String text, {String? key}) async {
    final cleaned = _cleanSpeechText(text);
    if (cleaned.isEmpty) return;

    final activeKey = key ?? cleaned;
    final ticket = ++_speakTicket;
    if (mounted) {
      setState(() => _speakingKey = activeKey);
    }

    final tts = ref.read(ttsServiceProvider);
    _stopTts = () => tts.stop();
    try {
      await tts.speak(cleaned);
    } finally {
      if (mounted && ticket == _speakTicket) {
        setState(() => _speakingKey = null);
      }
    }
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
        _keigoList = List<dynamic>.from(
          decoded['keigoTable'] as List? ?? const [],
        );
        _counterList = List<dynamic>.from(
          decoded['counterTable'] as List? ?? const [],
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
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('语法速查专题'),
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: '特殊一类动词'),
              Tab(text: '呼应副词'),
              Tab(text: '易混辨析'),
              Tab(text: '敬语速查'),
              Tab(text: '数量词音变'),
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
                        hintText: '搜索词条、假名、量词、敬语或中文…',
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
                        _KeepAliveTab(child: _buildSpecialVerbsTab(cs)),
                        _KeepAliveTab(child: _buildAdverbsTab(cs)),
                        _KeepAliveTab(child: _buildConfusablesTab(cs)),
                        _KeepAliveTab(child: _buildKeigoTab(cs)),
                        _KeepAliveTab(child: _buildCounterTab(cs)),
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
                '口诀：长着二类（一段）脸（词尾为 い段/え段 + る），却按一类（五段）变形（ます→ります，て→って，ない→らない）。点击喇叭或变形标签即可朗读，共 ${filtered.length} 条。',
                style: TextStyle(color: cs.onPrimaryContainer, height: 1.4),
              ),
            ),
          );
        }

        final v = filtered[index - 1] as Map;
        final word = '${v['word']}';
        final masu = '${v['masu']}';
        final te = '${v['te']}';
        final nai = '${v['nai']}';
        final wordKey = 'verb_word_$word';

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
                      word,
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
                    const SizedBox(width: 8),
                    KumoIconButton(
                      tooltip: '朗读单词',
                      icon: _speakingKey == wordKey
                          ? Icons.graphic_eq_rounded
                          : Icons.volume_up_rounded,
                      active: _speakingKey == wordKey,
                      size: 32,
                      iconSize: 17,
                      onTap: () => _speak(word, key: wordKey),
                    ),
                    const Spacer(),
                    _levelBadge(cs, '${v['level']}'),
                  ],
                ),
                const SizedBox(height: 4),
                Text('${v['meaning']}', style: const TextStyle(fontSize: 15)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _speakableChip(cs, 'ます形: $masu', masu, 'verb_m_$masu'),
                    _speakableChip(cs, 'て形: $te', te, 'verb_t_$te'),
                    _speakableChip(cs, 'ない形: $nai', nai, 'verb_n_$nai'),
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
              final exampleJp = '${a['exampleJp']}';
              final key = 'adv_${index}_$exampleJp';
              final active = _speakingKey == key;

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
                        padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    exampleJp,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      height: 1.4,
                                    ),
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
                            const SizedBox(width: 8),
                            KumoIconButton(
                              tooltip: '朗读例句',
                              icon: active
                                  ? Icons.graphic_eq_rounded
                                  : Icons.volume_up_rounded,
                              active: active,
                              onTap: () => _speak(exampleJp, key: key),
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
              final example = '${it['example']}';
              final key = 'conf_${g['id']}_$example';
              final active = _speakingKey == key;

              return Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.fromLTRB(10, 10, 8, 8),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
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
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text(
                        '${it['point']}',
                        style: const TextStyle(fontSize: 13.5, height: 1.4),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '例：$example',
                            style: TextStyle(
                              fontSize: 13,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        KumoIconButton(
                          tooltip: '朗读例句',
                          icon: active
                              ? Icons.graphic_eq_rounded
                              : Icons.volume_up_rounded,
                          active: active,
                          size: 34,
                          iconSize: 17,
                          onTap: () => _speak(example, key: key),
                        ),
                      ],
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

  Widget _buildKeigoTab(ColorScheme cs) {
    final categories = <String>['全部'];
    for (final raw in _keigoList) {
      final k = raw as Map;
      final cat = '${k['category']}';
      if (!categories.contains(cat)) categories.add(cat);
    }

    final filtered = _keigoList.where((raw) {
      final k = raw as Map;
      if (_keigoCategory != '全部' && k['category'] != _keigoCategory) {
        return false;
      }
      return _matches([
        k['category'],
        k['plain'],
        k['meaning'],
        k['sonkei'],
        k['kenjo'],
        k['exampleJp'],
        k['exampleCn'],
        k['tip'],
      ]);
    }).toList();

    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: categories.map((cat) {
              final selected = _keigoCategory == cat;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(cat),
                  selected: selected,
                  onSelected: (_) => setState(() => _keigoCategory = cat),
                ),
              );
            }).toList(),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
            itemCount: filtered.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Card(
                  color: cs.primaryContainer,
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      '通式速记：\n• 尊敬语（抬高对方）：お+Vます+になる ／ ご+サ变+になる ／ V被动形\n• 谦让语（放低自己）：お+Vます+する（いたす）／ ご+サ变+する（いたす）\n• 双重敬语雷区：× おっしゃられる、× ご覧になられる、× 召し上がられる',
                      style: TextStyle(
                        color: cs.onPrimaryContainer,
                        height: 1.45,
                        fontSize: 13,
                      ),
                    ),
                  ),
                );
              }

              final k = filtered[index - 1] as Map;
              final sonkei = '${k['sonkei']}';
              final kenjo = '${k['kenjo']}';
              final exampleJp = '${k['exampleJp']}';
              final exKey = 'keigo_ex_${index}_$exampleJp';
              final exActive = _speakingKey == exKey;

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
                            '${k['plain']}',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${k['meaning']}',
                            style: TextStyle(
                              fontSize: 14,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const Spacer(),
                          _levelBadge(cs, '${k['category']}'),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _keigoRow(
                        cs,
                        tag: '尊',
                        tagBg: cs.primaryContainer,
                        tagFg: cs.onPrimaryContainer,
                        text: sonkei,
                        speakKey: 'keigo_s_${index}_$sonkei',
                      ),
                      const SizedBox(height: 6),
                      _keigoRow(
                        cs,
                        tag: '谦',
                        tagBg: cs.tertiaryContainer,
                        tagFg: cs.onTertiaryContainer,
                        text: kenjo,
                        speakKey: 'keigo_k_${index}_$kenjo',
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    exampleJp,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      height: 1.4,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${k['exampleCn']}',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            KumoIconButton(
                              tooltip: '朗读例句',
                              icon: exActive
                                  ? Icons.graphic_eq_rounded
                                  : Icons.volume_up_rounded,
                              active: exActive,
                              size: 34,
                              iconSize: 17,
                              onTap: () => _speak(exampleJp, key: exKey),
                            ),
                          ],
                        ),
                      ),
                      if ((k['tip'] as String? ?? '').isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          '提示：${k['tip']}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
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

  Widget _keigoRow(
    ColorScheme cs, {
    required String tag,
    required Color tagBg,
    required Color tagFg,
    required String text,
    required String speakKey,
  }) {
    final canSpeak = text.trim().isNotEmpty && text.trim() != '—';
    final active = _speakingKey == speakKey;
    return Row(
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: tagBg,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            tag,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: tagFg,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: canSpeak ? FontWeight.w600 : FontWeight.normal,
              color: canSpeak ? null : cs.onSurfaceVariant,
            ),
          ),
        ),
        if (canSpeak)
          KumoIconButton(
            tooltip: '朗读敬语',
            icon: active ? Icons.graphic_eq_rounded : Icons.volume_up_rounded,
            active: active,
            size: 32,
            iconSize: 16,
            onTap: () => _speak(text, key: speakKey),
          ),
      ],
    );
  }

  Widget _buildCounterTab(ColorScheme cs) {
    final filtered = _counterList.where((raw) {
      final g = raw as Map;
      final counts = g['counts'] as List? ?? const [];
      final fields = <Object?>[g['counter'], g['usage'], g['rule']];
      for (final c in counts) {
        if (c is Map) {
          fields.addAll([c['k'], c['r']]);
        }
      }
      return _matches(fields);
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
                '音变总规律（高亮格为音变项，点击任意格子直接发音）：\n• は行（本/匹/杯）：1・6・8・10 促音+半浊，3・何 浊音（分除外：3・4・何 半浊）\n• か行（個/階/回）：1・6・8・10 促音（階的 3・何 浊音）\n• さ/た行（冊/歳/着）：仅 1・8・10 促音（6 不促音！）',
                style: TextStyle(
                  color: cs.onPrimaryContainer,
                  height: 1.45,
                  fontSize: 13,
                ),
              ),
            ),
          );
        }

        final g = filtered[index - 1] as Map;
        final counts = g['counts'] as List? ?? const [];

        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            initiallyExpanded: index <= 2 || _query.trim().isNotEmpty,
            title: Row(
              children: [
                Text(
                  '${g['counter']}',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15.5,
                    color: cs.primary,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${g['usage']}',
                    style: const TextStyle(fontSize: 13),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${g['rule']}',
                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
              ),
            ),
            childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: counts.map((raw) {
                    final c = raw as Map;
                    final kanji = '${c['k']}';
                    final reading = '${c['r']}';
                    final changed = c['c'] == true;
                    final key = 'cnt_${g['counter']}_$kanji';
                    final active = _speakingKey == key;

                    return KumoPress(
                      borderRadius: 10,
                      pressedScale: 0.94,
                      onTap: () => _speak(reading, key: key),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: active
                              ? cs.primaryContainer
                              : changed
                              ? cs.tertiaryContainer
                              : cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: active
                                ? cs.primary.withValues(alpha: 0.6)
                                : cs.outlineVariant.withValues(alpha: 0.45),
                            width: 0.8,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  kanji,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.bold,
                                    color: active
                                        ? cs.onPrimaryContainer
                                        : changed
                                        ? cs.onTertiaryContainer
                                        : null,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  active
                                      ? Icons.graphic_eq_rounded
                                      : Icons.volume_up_rounded,
                                  size: 13,
                                  color: active
                                      ? cs.onPrimaryContainer
                                      : changed
                                      ? cs.onTertiaryContainer
                                      : cs.onSurfaceVariant,
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              reading,
                              style: TextStyle(
                                fontSize: 12,
                                color: active
                                    ? cs.onPrimaryContainer
                                    : changed
                                    ? cs.onTertiaryContainer
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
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

  Widget _speakableChip(
    ColorScheme cs,
    String label,
    String speechText,
    String speakKey,
  ) {
    final active = _speakingKey == speakKey;
    return KumoPress(
      borderRadius: 9,
      pressedScale: 0.94,
      onTap: () => _speak(speechText, key: speakKey),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? cs.primaryContainer : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: active
                ? cs.primary.withValues(alpha: 0.55)
                : cs.outlineVariant.withValues(alpha: 0.5),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: active ? cs.onPrimaryContainer : null,
              ),
            ),
            const SizedBox(width: 5),
            Icon(
              active ? Icons.graphic_eq_rounded : Icons.volume_up_rounded,
              size: 14,
              color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _KeepAliveTab extends StatefulWidget {
  const _KeepAliveTab({required this.child});

  final Widget child;

  @override
  State<_KeepAliveTab> createState() => _KeepAliveTabState();
}

class _KeepAliveTabState extends State<_KeepAliveTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

