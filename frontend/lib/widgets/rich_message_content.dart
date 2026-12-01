import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:excellencecoachinghub/config/app_theme.dart';
import 'package:excellencecoachinghub/widgets/rich_content/chart_view.dart';
import 'package:excellencecoachinghub/widgets/rich_content/chem.dart';
import 'package:excellencecoachinghub/widgets/rich_content/content_blocks.dart';
import 'package:excellencecoachinghub/widgets/rich_content/diagram_view.dart';
import 'package:excellencecoachinghub/widgets/rich_content/sheet_view.dart';

/// Renders an AI reply so every kind of content reads well on phones,
/// tablets, desktop and web:
///  * Markdown prose (headings, lists, quotes, code, links)
///  * LaTeX maths in \( \), \[ \], $ $, $$ $$ and chemistry in \ce{..}
///  * tables in any form the AI writes (pipe, aligned, tab, ASCII box,
///    HTML, CSV) as sortable tables that open as live spreadsheets
///  * spreadsheets with formulas (```sheet / ```csv)
///  * charts and function graphs (```chart JSON, ```plot)
///  * flowcharts (```mermaid)
class RichMessageContent extends StatelessWidget {
  final String data;
  final Color textColor;
  final bool isDark;
  final double fontSize;

  /// Renders only inline Markdown/maths (used inside table cells).
  final bool inlineOnly;

  const RichMessageContent({
    super.key,
    required this.data,
    required this.textColor,
    required this.isDark,
    this.fontSize = 15,
    this.inlineOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    if (inlineOnly) {
      return _MarkdownPart(
        data: convertChemInText(data),
        textColor: textColor,
        isDark: isDark,
        fontSize: fontSize,
        inlineOnly: true,
      );
    }

    final blocks = parseContentBlocks(data);
    final children = <Widget>[];
    for (final b in blocks) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 10));
      children.add(switch (b) {
        MarkdownBlock(:final text) => _MarkdownPart(data: text, textColor: textColor, isDark: isDark, fontSize: fontSize),
        TableBlock(:final header, :final rows, :final align) => SheetView(
            grid: [header, ...rows],
            align: align,
            isDark: isDark,
            textColor: textColor,
            fontSize: fontSize - 1,
          ),
        SheetBlock(:final grid) => SheetView(
            grid: grid,
            spreadsheet: true,
            isDark: isDark,
            textColor: textColor,
            fontSize: fontSize - 1,
          ),
        ChartBlock(:final spec) => ChartView(spec: spec, isDark: isDark, textColor: textColor),
        DiagramBlock(:final source) => DiagramView(source: source, isDark: isDark, textColor: textColor),
      });
    }

    // Selection comes from SelectionArea: SelectableText cannot hold the
    // WidgetSpans that inline maths needs.
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

/// Markdown + maths for one prose block.
class _MarkdownPart extends StatelessWidget {
  final String data;
  final Color textColor;
  final bool isDark;
  final double fontSize;
  final bool inlineOnly;

  const _MarkdownPart({
    required this.data,
    required this.textColor,
    required this.isDark,
    required this.fontSize,
    this.inlineOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    final extracted = extractMath(data, inlineOnly: inlineOnly);
    final formulas = extracted.formulas;

    final accent = AppTheme.primary;
    final border = isDark ? Colors.white.withOpacity(0.14) : Colors.black.withOpacity(0.10);
    // Opaque, so the per-line highlight of the `code` style blends into the
    // code block background instead of drawing darker bands.
    final codeBg = isDark ? const Color(0xFF111827) : const Color(0xFFF3F4F6);
    final headBg = isDark ? accent.withOpacity(0.18) : accent.withOpacity(0.08);
    final base = TextStyle(color: textColor, fontSize: fontSize, height: 1.55);

    return MarkdownBody(
        data: extracted.text,
        selectable: false,
        fitContent: true,
        softLineBreak: true,
        extensionSet: md.ExtensionSet.gitHubFlavored,
        blockSyntaxes: [_MathBlockSyntax()],
        inlineSyntaxes: [_MathInlineSyntax()],
        builders: {
          'mathblock': _MathBuilder(formulas, display: true, textStyle: base),
          'mathinline': _MathBuilder(formulas, display: false, textStyle: base),
        },
        styleSheet: MarkdownStyleSheet(
          p: base,
          pPadding: const EdgeInsets.only(bottom: 2),
          h1: base.copyWith(fontSize: fontSize + 6, fontWeight: FontWeight.w800, height: 1.3),
          h2: base.copyWith(fontSize: fontSize + 4, fontWeight: FontWeight.w700, height: 1.3),
          h3: base.copyWith(fontSize: fontSize + 2, fontWeight: FontWeight.w700, color: accent, height: 1.35),
          h4: base.copyWith(fontWeight: FontWeight.w700),
          h5: base.copyWith(fontWeight: FontWeight.w700),
          h6: base.copyWith(fontWeight: FontWeight.w600),
          h1Padding: const EdgeInsets.only(top: 8, bottom: 2),
          h2Padding: const EdgeInsets.only(top: 8, bottom: 2),
          h3Padding: const EdgeInsets.only(top: 6, bottom: 2),
          blockSpacing: 10,
          strong: const TextStyle(fontWeight: FontWeight.w700),
          em: const TextStyle(fontStyle: FontStyle.italic),
          a: TextStyle(color: accent, decoration: TextDecoration.underline),
          listBullet: base.copyWith(color: accent, fontWeight: FontWeight.w700),
          listIndent: 22,
          code: TextStyle(
            fontFamily: 'monospace',
            fontSize: fontSize - 1.5,
            color: isDark ? const Color(0xFFFBBF24) : const Color(0xFFC2410C),
            backgroundColor: codeBg,
          ),
          codeblockPadding: const EdgeInsets.all(12),
          codeblockDecoration: BoxDecoration(
            color: codeBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: border),
          ),
          blockquote: base.copyWith(fontStyle: FontStyle.italic),
          blockquotePadding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
          blockquoteDecoration: BoxDecoration(
            color: accent.withOpacity(isDark ? 0.12 : 0.06),
            border: Border(left: BorderSide(color: accent, width: 4)),
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(8),
              bottomRight: Radius.circular(8),
            ),
          ),
          // Intrinsic widths let wide tables scroll sideways instead of
          // squeezing every column into a few characters.
          tableColumnWidth: const IntrinsicColumnWidth(),
          tableScrollbarThumbVisibility: true,
          tableHead: base.copyWith(fontWeight: FontWeight.w700, fontSize: fontSize - 1),
          tableBody: base.copyWith(fontSize: fontSize - 1, height: 1.4),
          tableHeadAlign: TextAlign.left,
          tableBorder: TableBorder.all(color: border, width: 1, borderRadius: BorderRadius.circular(8)),
          tableCellsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          tableHeadCellsDecoration: BoxDecoration(color: headBg),
          tablePadding: const EdgeInsets.only(bottom: 6),
          horizontalRuleDecoration: BoxDecoration(
            border: Border(top: BorderSide(color: border, width: 1)),
          ),
          checkbox: base.copyWith(color: accent),
        ),
    );
  }
}

/// Result of pulling math out of a message.
class ExtractedMath {
  final String text;
  final List<String> formulas;
  const ExtractedMath(this.text, this.formulas);
}

const String _phOpen = '\uE000';
const String _phClose = '\uE001';

// Fenced code, then inline code: math inside these stays literal.
final RegExp _codePattern = RegExp(r'```[\s\S]*?(?:```|$)|`[^`\n]+`');

/// Replaces every formula with a placeholder token. Display formulas are put
/// on a line of their own so the block syntax picks them up; with
/// [inlineOnly] (table cells) every formula renders inline.
ExtractedMath extractMath(String input, {bool inlineOnly = false}) {
  final formulas = <String>[];
  final out = StringBuffer();

  String replaceIn(String chunk) {
    return chunk.replaceAllMapped(mathPattern, (m) {
      final display = m.group(1) ?? m.group(2);
      final tex = (display ?? m.group(3) ?? m.group(4) ?? '').trim();
      if (tex.isEmpty) return m.group(0)!;
      formulas.add(tex);
      final id = formulas.length - 1;
      return display != null && !inlineOnly ? '\n${_phOpen}B$id$_phClose\n' : '${_phOpen}I$id$_phClose';
    });
  }

  var last = 0;
  for (final code in _codePattern.allMatches(input)) {
    out.write(replaceIn(input.substring(last, code.start)));
    out.write(code.group(0));
    last = code.end;
  }
  out.write(replaceIn(input.substring(last)));
  return ExtractedMath(out.toString(), formulas);
}

class _MathBlockSyntax extends md.BlockSyntax {
  @override
  RegExp get pattern => RegExp('^\\s*${_phOpen}B(\\d+)$_phClose\\s*\$');

  @override
  md.Node? parse(md.BlockParser parser) {
    final match = pattern.firstMatch(parser.current.content)!;
    parser.advance();
    return md.Element.empty('mathblock')..attributes['id'] = match.group(1)!;
  }
}

class _MathInlineSyntax extends md.InlineSyntax {
  // Also accepts a block token that ended up mid-line (e.g. inside a table).
  _MathInlineSyntax() : super('$_phOpen([IB])(\\d+)$_phClose');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.empty('mathinline')..attributes['id'] = match.group(2)!);
    return true;
  }
}

class _MathBuilder extends MarkdownElementBuilder {
  final List<String> formulas;
  final bool display;
  final TextStyle textStyle;

  _MathBuilder(this.formulas, {required this.display, required this.textStyle});

  @override
  bool isBlockElement() => display;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final id = int.tryParse(element.attributes['id'] ?? '');
    if (id == null || id >= formulas.length) return null;
    final tex = formulas[id];
    final style = textStyle.merge(parentStyle).copyWith(height: 1.0);

    Widget math(MathStyle mathStyle) => Math.tex(
          tex,
          mathStyle: mathStyle,
          textStyle: style,
          onErrorFallback: (_) => Text(
            tex,
            style: style.copyWith(fontFamily: 'monospace', fontSize: (style.fontSize ?? 15) - 1),
          ),
        );

    if (display) {
      // Centred when it fits, scrolls sideways when it is wider than the bubble.
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: math(MathStyle.display),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // A Text.rich holding a WidgetSpan is merged into the surrounding
    // paragraph, so inline math flows with the words around it.
    return Text.rich(
      WidgetSpan(
        // Not baseline: flutter_math's RenderLine has no dry-baseline support,
        // which tables (intrinsic column widths) require.
        alignment: PlaceholderAlignment.middle,
        child: math(MathStyle.text),
      ),
    );
  }
}

/// Plain-language version of a reply for text-to-speech: drops Markdown
/// symbols and turns common LaTeX into words instead of reading "backslash".
String speakableText(String input) {
  var s = convertChemInText(input);
  s = s.replaceAllMapped(RegExp(r'```\s*([\w-]*)[^\n]*\n[\s\S]*?(```|$)'), (m) {
    final lang = m.group(1)!.toLowerCase();
    if (const {'chart', 'graph', 'plot', 'function', 'functions'}.contains(lang)) return ' (see the chart) ';
    if (const {'mermaid', 'flowchart', 'diagram', 'flow'}.contains(lang)) return ' (see the diagram) ';
    if (const {'sheet', 'spreadsheet', 'excel', 'csv', 'tsv', 'table', 'data'}.contains(lang)) return ' (see the table) ';
    return ' (code example) ';
  });
  s = s.replaceAllMapped(mathPattern, (m) {
    final tex = m.group(1) ?? m.group(2) ?? m.group(3) ?? m.group(4) ?? '';
    return ' ${_texToWords(tex)} ';
  });
  s = s.replaceAll(RegExp(r'^\s*#{1,6}\s*', multiLine: true), '');
  s = s.replaceAll(RegExp(r'^\s*([-*_]\s*){3,}$', multiLine: true), '');
  s = s.replaceAll(RegExp(r'^\s*>\s?', multiLine: true), '');
  s = s.replaceAll(RegExp(r'^\s*\|?\s*:?-{2,}.*$', multiLine: true), '');
  s = s.replaceAll('|', ', ');
  s = s.replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m.group(1)!);
  s = s.replaceAll(RegExp(r'(\*\*|__|\*|`|~~)'), '');
  s = s.replaceAll(RegExp(r'^\s*[-+]\s+', multiLine: true), '');
  s = s.replaceAll(RegExp(r'[ \t]+'), ' ');
  s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return s.trim();
}

String _texToWords(String tex) {
  // Strip sizing/formatting commands first so e.g. \left is not read as \le.
  var s = tex.replaceAll(
      RegExp(r'\\(left|right|quad|qquad|text|mathrm|mathbf|operatorname|displaystyle)(?![a-zA-Z])'), ' ');
  const words = {
    r'\Longleftrightarrow': ' if and only if ',
    r'\Leftrightarrow': ' if and only if ',
    r'\iff': ' if and only if ',
    r'\Rightarrow': ' implies ',
    r'\implies': ' implies ',
    r'\rightarrow': ' to ',
    r'\to': ' to ',
    r'\times': ' times ',
    r'\cdot': ' times ',
    r'\div': ' divided by ',
    r'\pm': ' plus or minus ',
    r'\leq': ' less than or equal to ',
    r'\le': ' less than or equal to ',
    r'\geq': ' greater than or equal to ',
    r'\ge': ' greater than or equal to ',
    r'\neq': ' not equal to ',
    r'\approx': ' approximately ',
    r'\infty': ' infinity ',
    r'\pi': ' pi ',
    r'\theta': ' theta ',
    r'\alpha': ' alpha ',
    r'\beta': ' beta ',
    r'\in': ' in ',
    r'\mathbb{R}': ' the real numbers ',
    r'\mathbb{C}': ' the complex numbers ',
    r'\mathbb{N}': ' the natural numbers ',
    r'\mathbb{Z}': ' the integers ',
  };
  words.forEach((k, v) => s = s.replaceAll(RegExp('${RegExp.escape(k)}(?![a-zA-Z])'), v));
  s = s.replaceAllMapped(RegExp(r'\\sqrt\{([^}]*)\}'), (m) => ' square root of ${m.group(1)} ');
  s = s.replaceAllMapped(RegExp(r'\\frac\{([^}]*)\}\{([^}]*)\}'), (m) => ' ${m.group(1)} over ${m.group(2)} ');
  s = s.replaceAll(RegExp(r'\^\{?2\}?'), ' squared ');
  s = s.replaceAll(RegExp(r'\^\{?3\}?'), ' cubed ');
  s = s.replaceAllMapped(RegExp(r'\^\{([^}]*)\}|\^(\w)'), (m) => ' to the power ${m.group(1) ?? m.group(2)} ');
  s = s.replaceAll('=', ' equals ').replaceAll('+', ' plus ');
  s = s.replaceAll(RegExp(r'\\[,;!]'), ' ');
  s = s.replaceAll(RegExp(r'\\[a-zA-Z]+'), ' ');
  s = s.replaceAll(RegExp(r'[{}_\\]'), ' ');
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}
