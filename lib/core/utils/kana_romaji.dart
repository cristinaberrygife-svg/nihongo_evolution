/// 轻量级日语假名（平假名 / 片假名）转赫本式罗马音工具
class KanaRomaji {
  static const Map<String, String> _digraphs = {
    'きゃ': 'kya', 'きゅ': 'kyu', 'きょ': 'kyo',
    'しゃ': 'sha', 'しゅ': 'shu', 'しょ': 'sho',
    'ちゃ': 'cha', 'ちゅ': 'chu', 'ちょ': 'cho',
    'にゃ': 'nya', 'にゅ': 'nyu', 'にょ': 'nyo',
    'ひゃ': 'hya', 'ひゅ': 'hyu', 'ひょ': 'hyo',
    'みゃ': 'mya', 'みゅ': 'myu', 'みょ': 'myo',
    'りゃ': 'rya', 'りゅ': 'ryu', 'りょ': 'ryo',
    'ぎゃ': 'gya', 'ぎゅ': 'gyu', 'ぎょ': 'gyo',
    'じゃ': 'ja',  'じゅ': 'ju',  'じょ': 'jo',
    'びゃ': 'bya', 'びゅ': 'byu', 'びょ': 'byo',
    'ぴゃ': 'pya', 'ぴゅ': 'pyu', 'ぴょ': 'pyo',
    'ふぁ': 'fa',  'ふぃ': 'fi',  'ふぇ': 'fe', 'ふぉ': 'fo',
    'てぃ': 'ti',  'でぃ': 'di',
    'うぃ': 'wi',  'うぇ': 'we',  'うぉ': 'wo',
    'ゔぁ': 'va',  'ゔぃ': 'vi',  'ゔぇ': 've', 'ゔぉ': 'vo',
  };

  static const Map<String, String> _singles = {
    'あ': 'a',  'い': 'i',   'う': 'u',   'え': 'e',  'お': 'o',
    'か': 'ka', 'き': 'ki',  'く': 'ku',  'け': 'ke', 'こ': 'ko',
    'さ': 'sa', 'し': 'shi', 'す': 'su',  'せ': 'se', 'そ': 'so',
    'た': 'ta', 'ち': 'chi', 'つ': 'tsu', 'て': 'te', 'と': 'to',
    'な': 'na', 'に': 'ni',  'ぬ': 'nu',  'ね': 'ne', 'の': 'no',
    'は': 'ha', 'ひ': 'hi',  'ふ': 'fu',  'へ': 'he', 'ほ': 'ho',
    'ま': 'ma', 'み': 'mi',  'む': 'mu',  'め': 'me', 'も': 'mo',
    'や': 'ya', 'ゆ': 'yu',  'よ': 'yo',
    'ら': 'ra', 'り': 'ri',  'る': 'ru',  'れ': 're', 'ろ': 'ro',
    'わ': 'wa', 'を': 'o',   'ん': 'n',
    'が': 'ga', 'ぎ': 'gi',  'ぐ': 'gu',  'げ': 'ge', 'ご': 'go',
    'ざ': 'za', 'じ': 'ji',  'ず': 'zu',  'ぜ': 'ze', 'ぞ': 'zo',
    'だ': 'da', 'ぢ': 'ji',  'づ': 'zu',  'で': 'de', 'ど': 'do',
    'ば': 'ba', 'び': 'bi',  'ぶ': 'bu',  'べ': 'be', 'ぼ': 'bo',
    'ぱ': 'pa', 'ぴ': 'pi',  'ぷ': 'pu',  'ぺ': 'pe', 'ぽ': 'po',
    'ぁ': 'a',  'ぃ': 'i',   'ぅ': 'u',   'ぇ': 'e',  'ぉ': 'o',
    'ゃ': 'ya', 'ゅ': 'yu',  'ょ': 'yo',  'ゔ': 'vu',
  };

  /// 将平假名或片假名转换为罗马音（如：そうち -> souchi）
  static String toRomaji(String input) {
    final hira = _katakanaToHiragana(input.trim());
    final buffer = StringBuffer();
    var i = 0;

    while (i < hira.length) {
      final ch = hira[i];

      // 促音 っ：双写下一个音节的首辅音
      if (ch == 'っ' && i + 1 < hira.length) {
        final nextRomaji = _peekRomaji(hira, i + 1);
        if (nextRomaji != null && nextRomaji.isNotEmpty) {
          final first = nextRomaji[0];
          buffer.write(first == 'c' ? 't' : first);
          i++;
          continue;
        }
      }

      // 长音符号 ー：拉长前一个元音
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

      // 优先匹配双字符拗音
      if (i + 1 < hira.length) {
        final pair = hira.substring(i, i + 2);
        final mappedPair = _digraphs[pair];
        if (mappedPair != null) {
          buffer.write(mappedPair);
          i += 2;
          continue;
        }
      }

      // 单假名匹配，非假名字符原样保留
      buffer.write(_singles[ch] ?? ch);
      i++;
    }

    return buffer.toString();
  }

  static String? _peekRomaji(String text, int index) {
    if (index + 1 < text.length) {
      final pair = _digraphs[text.substring(index, index + 2)];
      if (pair != null) return pair;
    }
    return _singles[text[index]];
  }

  static String _katakanaToHiragana(String text) {
    final codes = text.codeUnits.map((unit) {
      if (unit >= 0x30A1 && unit <= 0x30F6) {
        return unit - 0x60;
      }
      return unit;
    });
    return String.fromCharCodes(codes);
  }
}