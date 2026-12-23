import 'package:flutter/material.dart';

import '../../core/theme.dart';

class MarkdownMessageText extends StatelessWidget {
  const MarkdownMessageText({
    super.key,
    required this.text,
    this.style,
    this.codeBackgroundColor,
    this.codeTextColor,
  });

  final String text;
  final TextStyle? style;
  final Color? codeBackgroundColor;
  final Color? codeTextColor;

  static final RegExp _bulletPattern = RegExp(r'^\s*[-*]\s+(.*)$');

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<JarvisTokens>();
    final effectiveBase =
        style ??
        Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: tokens?.textPrimary,
        ) ??
        const TextStyle();
    final effectiveCodeBg =
        codeBackgroundColor ??
        tokens?.bgSurfaceRaised ??
        Theme.of(context).colorScheme.surfaceContainerHighest;
    final effectiveCodeFg =
        codeTextColor ??
        tokens?.brandOnAccentContainer ??
        effectiveBase.color;

    final lines = text.replaceAll('\r\n', '\n').split('\n');
    if (lines.length == 1 && !_bulletPattern.hasMatch(lines.first)) {
      return Text.rich(
        TextSpan(
          style: effectiveBase,
          children: _parseInlineSpans(
            lines.first,
            effectiveBase,
            effectiveCodeBg,
            effectiveCodeFg,
          ),
        ),
      );
    }

    final children = <Widget>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (i > 0) {
        children.add(const SizedBox(height: 4));
      }
      if (line.isEmpty) {
        children.add(const SizedBox(height: 4));
        continue;
      }
      final bulletMatch = _bulletPattern.firstMatch(line);
      if (bulletMatch != null) {
        final content = bulletMatch.group(1) ?? '';
        children.add(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('• ', style: effectiveBase),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: effectiveBase,
                    children: _parseInlineSpans(
                      content,
                      effectiveBase,
                      effectiveCodeBg,
                      effectiveCodeFg,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      } else {
        children.add(
          Text.rich(
            TextSpan(
              style: effectiveBase,
              children: _parseInlineSpans(
                line,
                effectiveBase,
                effectiveCodeBg,
                effectiveCodeFg,
              ),
            ),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  List<InlineSpan> _parseInlineSpans(
    String line,
    TextStyle baseStyle,
    Color codeBg,
    Color? codeFg,
  ) {
    final spans = <InlineSpan>[];
    final plain = StringBuffer();

    void flushPlain() {
      if (plain.isNotEmpty) {
        spans.add(TextSpan(text: plain.toString()));
        plain.clear();
      }
    }

    final codeFontSize = baseStyle.fontSize != null
        ? (baseStyle.fontSize! * 0.92)
        : null;
    final codeStyle = baseStyle.copyWith(
      fontFamily: 'monospace',
      fontSize: codeFontSize,
      backgroundColor: codeBg,
      color: codeFg,
    );
    final boldStyle = baseStyle.copyWith(fontWeight: FontWeight.w700);

    var i = 0;
    while (i < line.length) {
      final ch = line[i];
      if (ch == '`') {
        final closeIdx = line.indexOf('`', i + 1);
        if (closeIdx > i + 1) {
          flushPlain();
          spans.add(
            TextSpan(
              text: line.substring(i + 1, closeIdx),
              style: codeStyle,
            ),
          );
          i = closeIdx + 1;
          continue;
        }
        plain.write(ch);
        i++;
        continue;
      }

      if (ch == '*' && i + 1 < line.length && line[i + 1] == '*') {
        final closeIdx = line.indexOf('**', i + 2);
        if (closeIdx > i + 2) {
          flushPlain();
          spans.add(
            TextSpan(
              text: line.substring(i + 2, closeIdx),
              style: boldStyle,
            ),
          );
          i = closeIdx + 2;
          continue;
        }
        plain.write(ch);
        i++;
        continue;
      }

      plain.write(ch);
      i++;
    }

    flushPlain();
    return spans;
  }
}
