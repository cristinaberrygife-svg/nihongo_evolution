import 'package:material_ui/material_ui.dart';

import '../features/vocab/vocab_model.dart';

/// 带振假名 + 点词弹窗查词的日语例句组件（背单词和语法模块通用）
class InteractiveExampleText extends StatelessWidget {
  const InteractiveExampleText({
    super.key,
    required this.fallbackText,
    required this.tokens,
    this.onSpeak,
    this.showFurigana = true,
    this.fontSize = 16,
  });

  final String fallbackText;
  final List<ExampleToken> tokens;
  final ValueChanged<String>? onSpeak;
  final bool showFurigana;
  final double fontSize;

  static final _punctRegExp = RegExp(r'^[。、！？「」『』（）…・,.!?()"\s]+$');

  void _showTokenSheet(BuildContext context, ExampleToken token) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (token.reading.isNotEmpty)
                            Text(
                              token.reading,
                              style: TextStyle(
                                fontSize: 14,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          Text(
                            token.surface,
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (onSpeak != null)
                      IconButton.filledTonal(
                        icon: const Icon(Icons.volume_up_rounded),
                        onPressed: () => onSpeak!(token.surface),
                        tooltip: '朗读单词',
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  token.meaning.isNotEmpty ? token.meaning : '暂无释义',
                  style: const TextStyle(fontSize: 16),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (tokens.isEmpty) {
      return Text(
        fallbackText,
        style: TextStyle(fontSize: fontSize, height: 1.5),
      );
    }

    return Wrap(
      spacing: 2,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: tokens.map((token) {
        final isPunct = _punctRegExp.hasMatch(token.surface);
        final hasReading = showFurigana && token.reading.isNotEmpty;

        final wordWidget = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (showFurigana)
              Text(
                hasReading ? token.reading : '',
                style: TextStyle(
                  fontSize: fontSize * 0.58,
                  height: 1.1,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            Text(
              token.surface,
              style: TextStyle(
                fontSize: fontSize,
                height: 1.25,
                decoration: isPunct ? null : TextDecoration.underline,
                decorationStyle: TextDecorationStyle.dotted,
                decorationColor: Colors.grey.withValues(alpha: 0.55),
              ),
            ),
          ],
        );

        if (isPunct) return wordWidget;

        return InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => _showTokenSheet(context, token),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1, vertical: 1),
            child: wordWidget,
          ),
        );
      }).toList(),
    );
  }
}
