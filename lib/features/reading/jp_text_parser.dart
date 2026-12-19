import 'reading_repository.dart';

/// 本地日语文本解析器：将任意粘贴的日语原文快速切分为可跟读、可练习的 ReadingArticle
class JpTextParser {
  static final RegExp _speakerLineRegex = RegExp(
    r'^([^\s：:「『（(]{1,12})[：:]\s*(.+)$',
  );
  static final RegExp _sentenceRegex = RegExp(
    r'[^。！？!?]+[。！？!?]*[」』）)"\x27]*',
  );
  static final RegExp _tokenRegex = RegExp(
    r'([一-龯々ヶ]+)[（(\[]([\u3040-\u309F\u30A0-\u30FFー]+)[）)\]]'
    r'|([一-龯々ヶ]+)'
    r'|([\u30A0-\u30FFー]+)'
    r'|([\u3040-\u309F]+)'
    r'|([A-Za-z0-9]+)'
    r'|([^\s一-龯々ヶ\u3040-\u309F\u30A0-\u30FFーA-Za-z0-9]+)',
  );
  static final RegExp _trailingPunctRegex = RegExp(
    r'^[。、！？!?,.」』）)\]]+$',
  );
  static final RegExp _pureKanaRegex = RegExp(
    r'^[\u3040-\u309F\u30A0-\u30FFー。、！？!?,.」』）)\s]+$',
  );
  static final RegExp _contentWordRegex = RegExp(
    r'[一-龯々ヶ\u30A0-\u30FF]',
  );

  /// 将任意日语原文转换为 ReadingArticle（可选附带按行对应的中文翻译）
  static ReadingArticle parseToArticle({
    required String rawText,
    String? title,
    String level = 'N3',
    ReadingContentType contentType = ReadingContentType.scenario,
    String? chineseText,
  }) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final articleId = 'custom_$nowMs';

    final cnLines = (chineseText ?? '')
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final rawLines = rawText
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    final sentences = <ReadingSentence>[];
    var sentenceSeq = 0;

    for (final line in rawLines) {
      var speaker = '朗读';
      var content = line;

      final speakerMatch = _speakerLineRegex.firstMatch(line);
      if (speakerMatch != null) {
        final candidate = speakerMatch.group(1)!.trim();
        final rest = speakerMatch.group(2)!.trim();
        if (!candidate.toLowerCase().startsWith('http') && rest.isNotEmpty) {
          speaker = candidate;
          content = rest;
        }
      }

      final parts = _sentenceRegex
          .allMatches(content)
          .map((m) => m.group(0)!.trim())
          .where((s) => s.isNotEmpty)
          .toList();

      if (parts.isEmpty) continue;

      for (final part in parts) {
        final tokens = _tokenizeSentence(part);
        if (tokens.isEmpty) continue;

        final blanks = _pickBlankIndices(tokens);
        final cn = sentenceSeq < cnLines.length ? cnLines[sentenceSeq] : '';

        sentences.add(
          ReadingSentence(
            id: '${articleId}_s${sentenceSeq + 1}',
            speaker: speaker,
            tokens: tokens,
            cn: cn,
            blankIndices: blanks,
          ),
        );
        sentenceSeq++;
      }
    }

    final resolvedTitle = _resolveTitle(title, sentences);
    final totalChars = sentences.fold<int>(0, (sum, s) => sum + s.jp.length);
    final durationSeconds = (totalChars * 0.24).round().clamp(15, 600);
    final summary = sentences.isEmpty
        ? '自定义导入的日语跟读素材'
        : sentences.take(2).map((s) => s.jp).join(' ');

    return ReadingArticle(
      id: articleId,
      level: level,
      subLevel: '自导',
      contentType: contentType,
      tags: const ['自定义'],
      title: resolvedTitle,
      summary: summary.length > 64 ? '${summary.substring(0, 64)}...' : summary,
      durationSeconds: durationSeconds,
      accentColorValue: 0xFF4F46E5,
      sentences: sentences,
    );
  }

  static String _resolveTitle(String? title, List<ReadingSentence> sentences) {
    final trimmed = (title ?? '').trim();
    if (trimmed.isNotEmpty) return trimmed;
    if (sentences.isEmpty) return '未命名跟读素材';
    final first = sentences.first.jp.trim();
    return first.length > 18 ? '${first.substring(0, 18)}...' : first;
  }

  static List<ReadingToken> _tokenizeSentence(String sentenceText) {
    final rawTokens = <ReadingToken>[];

    for (final match in _tokenRegex.allMatches(sentenceText)) {
      final rubyBase = match.group(1);
      final rubyKana = match.group(2);

      if (rubyBase != null && rubyKana != null) {
        rawTokens.add(
          ReadingToken(
            text: rubyBase,
            kana: rubyKana,
            romaji: kanaToRomaji(rubyKana),
          ),
        );
        continue;
      }

      final piece = match.group(0) ?? '';
      if (piece.isEmpty) continue;

      // 将句末或句中标点合并到前一个词块，避免孤立标点单独跳动
      if (_trailingPunctRegex.hasMatch(piece) && rawTokens.isNotEmpty) {
        final prev = rawTokens.removeLast();
        final punctRomaji = _punctToRomaji(piece);
        rawTokens.add(
          ReadingToken(
            text: '${prev.text}$piece',
            kana: prev.kana.isNotEmpty ? '${prev.kana}$piece' : '',
            romaji: prev.romaji.isNotEmpty
                ? '${prev.romaji}$punctRomaji'
                : '',
            isKey: prev.isKey,
          ),
        );
        continue;
      }

      // 较长的纯平假名片段切为 4 字左右，保证扫光动画流畅
      if (match.group(5) != null && piece.length > 6) {
        for (var i = 0; i < piece.length; i += 4) {
          final end = (i + 4 > piece.length) ? piece.length : i + 4;
          final sub = piece.substring(i, end);
          rawTokens.add(
            ReadingToken(
              text: sub,
              romaji: kanaToRomaji(sub),
            ),
          );
        }
        continue;
      }

      final romaji = _pureKanaRegex.hasMatch(piece) ? kanaToRomaji(piece) : '';
      rawTokens.add(
        ReadingToken(
          text: piece,
          romaji: romaji,
        ),
      );
    }

    // 标出最多 3 个实词（含汉字或片假名、长度 >= 2）作为重点高亮词
    var keyCount = 0;
    return rawTokens.map((t) {
      final pure = t.text.replaceAll(RegExp(r'[。、！？!?,.「」『』（）()\s]'), '');
      final shouldHighlight = keyCount < 3 &&
          pure.length >= 2 &&
          _contentWordRegex.hasMatch(pure);
      if (shouldHighlight) {
        keyCount++;
        return ReadingToken(
          text: t.text,
          kana: t.kana,
          romaji: t.romaji,
          isKey: true,
        );
      }
      return t;
    }).toList();
  }

  static List<int> _pickBlankIndices(List<ReadingToken> tokens) {
    final indices = <int>[];
    for (var i = 0; i < tokens.length; i++) {
      if (tokens[i].isKey) {
        indices.add(i);
        if (indices.length >= 2) break;
      }
    }
    if (indices.isEmpty && tokens.isNotEmpty) {
      indices.add(0);
    }
    return indices;
  }

  static String _punctToRomaji(String punct) {
    return punct
        .replaceAll('。', '.')
        .replaceAll('、', ',')
        .replaceAll('！', '!')
        .replaceAll('？', '?');
  }

  /// 将平假名/片假名转换为标准平文式罗马音
  static String kanaToRomaji(String input) {
    final hira = _toHiragana(input);
    final buffer = StringBuffer();
    var i = 0;

    while (i < hira.length) {
      final ch = hira[i];

      // 促音「っ」：双写后一个辅音
      if (ch == 'っ') {
        if (i + 1 < hira.length) {
          final next = _lookupRomaji(hira, i + 1);
          if (next.value.isNotEmpty) {
            final first = next.value[0];
            if (next.value.startsWith('ch')) {
              buffer.write('t');
            } else if (!'aeiou'.contains(first)) {
              buffer.write(first);
            }
          }
        }
        i++;
        continue;
      }

      // 长音符号「ー」：延续前一个元音
      if (ch == 'ー') {
        final current = buffer.toString();
        if (current.isNotEmpty) {
          final last = current[current.length - 1];
          if ('aeiou'.contains(last)) {
            buffer.write(last);
          }
        }
        i++;
        continue;
      }

      final hit = _lookupRomaji(hira, i);
      if (hit.consumed > 0) {
        buffer.write(hit.value);
        i += hit.consumed;
      } else {
        buffer.write(_punctToRomaji(ch));
        i++;
      }
    }

    return buffer.toString();
  }

  static String _toHiragana(String text) {
    final codes = <int>[];
    for (final unit in text.codeUnits) {
      if (unit >= 0x30A1 && unit <= 0x30F6) {
        codes.add(unit - 0x60);
      } else {
        codes.add(unit);
      }
    }
    return String.fromCharCodes(codes);
  }

  static ({String value, int consumed}) _lookupRomaji(String hira, int index) {
    if (index + 1 < hira.length) {
      final pair = hira.substring(index, index + 2);
      final pairVal = _digraphMap[pair];
      if (pairVal != null) {
        return (value: pairVal, consumed: 2);
      }
    }
    final single = hira[index];
    final singleVal = _singleMap[single];
    if (singleVal != null) {
      return (value: singleVal, consumed: 1);
    }
    return (value: '', consumed: 0);
  }

  static const Map<String, String> _digraphMap = {
    'きゃ': 'kya', 'きゅ': 'kyu', 'きょ': 'kyo',
    'しゃ': 'sha', 'しゅ': 'shu', 'しょ': 'sho',
    'ちゃ': 'cha', 'ちゅ': 'chu', 'ちょ': 'cho',
    'にゃ': 'nya', 'にゅ': 'nyu', 'にょ': 'nyo',
    'ひゃ': 'hya', 'ひゅ': 'hyu', 'ひょ': 'hyo',
    'みゃ': 'mya', 'みゅ': 'myu', 'みょ': 'myo',
    'りゃ': 'rya', 'りゅ': 'ryu', 'りょ': 'ryo',
    'ぎゃ': 'gya', 'ぎゅ': 'gyu', 'ぎょ': 'gyo',
    'じゃ': 'ja', 'じゅ': 'ju', 'じょ': 'jo',
    'びゃ': 'bya', 'びゅ': 'byu', 'びょ': 'byo',
    'ぴゃ': 'pya', 'ぴゅ': 'pyu', 'ぴょ': 'pyo',
    'ふぁ': 'fa', 'ふぃ': 'fi', 'ふぇ': 'fe', 'ふぉ': 'fo',
    'てぃ': 'ti', 'でぃ': 'di', 'うぃ': 'wi', 'うぇ': 'we',
    'ヴぁ': 'va', 'ヴぃ': 'vi', 'ヴぇ': 've', 'ヴぉ': 'vo',
  };

  static const Map<String, String> _singleMap = {
    'あ': 'a', 'い': 'i', 'う': 'u', 'え': 'e', 'お': 'o',
    'か': 'ka', 'き': 'ki', 'く': 'ku', 'け': 'ke', 'こ': 'ko',
    'さ': 'sa', 'し': 'shi', 'す': 'su', 'せ': 'se', 'そ': 'so',
    'た': 'ta', 'ち': 'chi', 'つ': 'tsu', 'て': 'te', 'と': 'to',
    'な': 'na', 'に': 'ni', 'ぬ': 'nu', 'ね': 'ne', 'の': 'no',
    'は': 'ha', 'ひ': 'hi', 'ふ': 'fu', 'へ': 'he', 'ほ': 'ho',
    'ま': 'ma', 'み': 'mi', 'む': 'mu', 'め': 'me', 'も': 'mo',
    'や': 'ya', 'ゆ': 'yu', 'よ': 'yo',
    'ら': 'ra', 'り': 'ri', 'る': 'ru', 'れ': 're', 'ろ': 'ro',
    'わ': 'wa', 'を': 'o', 'ん': 'n',
    'が': 'ga', 'ぎ': 'gi', 'ぐ': 'gu', 'げ': 'ge', 'ご': 'go',
    'ざ': 'za', 'じ': 'ji', 'ず': 'zu', 'ぜ': 'ze', 'ぞ': 'zo',
    'だ': 'da', 'ぢ': 'ji', 'づ': 'zu', 'で': 'de', 'ど': 'do',
    'ば': 'ba', 'び': 'bi', 'ぶ': 'bu', 'べ': 'be', 'ぼ': 'bo',
    'ぱ': 'pa', 'ぴ': 'pi', 'ぷ': 'pu', 'ぺ': 'pe', 'ぽ': 'po',
    'ぁ': 'a', 'ぃ': 'i', 'ぅ': 'u', 'ぇ': 'e', 'ぉ': 'o',
    'ゃ': 'ya', 'ゅ': 'yu', 'ょ': 'yo',
  };
}