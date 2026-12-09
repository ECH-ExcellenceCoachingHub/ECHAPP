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
    final data = normalizeMathText(this.data);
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
      final tex = cleanTex((display ?? m.group(3) ?? m.group(4) ?? '').trim());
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

    // If the renderer cannot parse a formula, show it with real symbols
    // (∪, ÷, √, ², π...) rather than the raw LaTeX code.
    Widget math(MathStyle mathStyle) => Math.tex(
          tex,
          mathStyle: mathStyle,
          textStyle: style,
          onErrorFallback: (_) => Text(
            texToSymbols(tex),
            style: style.copyWith(fontStyle: FontStyle.italic),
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

// ─── Maths clean-up ─────────────────────────────────────────────────────────
//
// AI notes do not always wrap maths in \( \): they write bare LaTeX in the
// middle of a sentence ("so A \cup B = ..."), plain powers ("x^2", "10^{-3}"),
// numeric fractions ("3/4"), or doubled backslashes from JSON ("\\frac").
// normalizeMathText finds those and wraps them so they are typeset.

/// LaTeX commands that mark a run of bare maths in prose.
const String _mathCmds =
    'd?t?frac|sqrt|cup|cap|bigcup|bigcap|subseteq|subset|supseteq|supset|notin|in|ni|emptyset|varnothing|'
    'times|div|cdot|pm|mp|leq?|geq?|neq?|approx|equiv|cong|sim|simeq|propto|infty|'
    'sum|prod|int|oint|lim|log|ln|exp|sin|cos|tan|sec|csc|cot|arcsin|arccos|arctan|'
    'alpha|beta|gamma|Gamma|delta|Delta|epsilon|varepsilon|zeta|eta|theta|Theta|iota|kappa|lambda|Lambda|'
    'mu|nu|xi|Xi|pi|Pi|rho|sigma|Sigma|tau|upsilon|phi|Phi|varphi|chi|psi|Psi|omega|Omega|'
    'angle|triangle|perp|parallel|degree|circ|prime|partial|nabla|'
    'rightarrow|leftarrow|leftrightarrow|Rightarrow|Leftarrow|Leftrightarrow|to|mapsto|implies|iff|'
    'forall|exists|setminus|neg|land|lor|oplus|otimes|ldots|cdots|dots|'
    'overline|underline|vec|hat|bar|dot|mathbb|mathrm|mathbf|text|left|right|lt|gt|%';

final RegExp _cmdRe = RegExp('\\\\(?:$_mathCmds)(?![a-zA-Z])');
final RegExp _numberRe = RegExp(r'\d+(?:\.\d+)?');
// No * or | : those are Markdown emphasis and table pipes.
final RegExp _opRe = RegExp(r"[=+\-/<>^_(),'!:]");

/// End of a balanced `{...}` or `[...]` group starting at [i], or -1.
int _groupEnd(String s, int i) {
  final open = s[i];
  final close = open == '{' ? '}' : (open == '[' ? ']' : '');
  if (close.isEmpty) return -1;
  var depth = 0;
  for (var j = i; j < s.length; j++) {
    if (s[j] == '\\') {
      j++;
      continue;
    }
    if (s[j] == open) depth++;
    if (s[j] == close && --depth == 0) return j + 1;
  }
  return -1;
}

bool _isLetter(String c) => RegExp(r'[A-Za-z]').hasMatch(c);

/// Length of one maths token at [i] (command with its arguments, single
/// letter, number, operator or brace group), or 0.
int _mathToken(String s, int i) {
  if (i >= s.length) return 0;
  final cmd = _cmdRe.matchAsPrefix(s, i);
  if (cmd != null) {
    var end = cmd.end;
    while (end < s.length && (s[end] == '{' || s[end] == '[')) {
      final g = _groupEnd(s, end);
      if (g < 0) break;
      end = g;
    }
    return end - i;
  }
  final c = s[i];
  if (c == '{') {
    final g = _groupEnd(s, i);
    return g < 0 ? 0 : g - i;
  }
  // Point names such as AB or ABC (geometry), not ordinary words.
  final points = RegExp(r'[A-Z]{2,3}(?![A-Za-z])').matchAsPrefix(s, i);
  if (points != null && (i == 0 || !_isLetter(s[i - 1]))) return points.end - i;
  if (_isLetter(c)) {
    // A lone letter (a variable), not part of a word.
    final before = i > 0 && _isLetter(s[i - 1]);
    final after = i + 1 < s.length && _isLetter(s[i + 1]);
    return before || after ? 0 : 1;
  }
  final n = _numberRe.matchAsPrefix(s, i);
  if (n != null) return n.end - i;
  if (_opRe.hasMatch(c)) return 1;
  return 0;
}

/// Wraps bare LaTeX runs in one prose segment (no code, no existing maths).
String _wrapBareMath(String s) {
  if (!s.contains('\\')) return s;
  final out = StringBuffer();
  var last = 0;
  var i = 0;
  while (i < s.length) {
    final m = _cmdRe.firstMatch(s.substring(i));
    if (m == null) break;
    final cmdStart = i + m.start;
    // Grow left over tokens: lone letters, numbers, operators, single spaces.
    var start = cmdStart;
    while (start > last) {
      final c = s[start - 1];
      if (c == ' ' && start - 2 >= last && s[start - 2] != ' ') {
        final prev = s[start - 2];
        if (_isLetter(prev) && start - 3 >= 0 && _isLetter(s[start - 3])) break;
        if (!_isLetter(prev) && !RegExp(r'[0-9)}\]=+\-/<>^]').hasMatch(prev)) break;
        start--;
        continue;
      }
      if (RegExp(r'[0-9.=+\-/<>^(]').hasMatch(c) || c == ')') {
        start--;
        continue;
      }
      if (_isLetter(c) && !(start - 2 >= 0 && _isLetter(s[start - 2]))) {
        start--;
        continue;
      }
      break;
    }
    // Grow right token by token, allowing one space between tokens.
    var end = cmdStart;
    while (true) {
      var p = end;
      if (p < s.length && s[p] == ' ' && p > cmdStart) p++;
      final len = _mathToken(s, p);
      if (len == 0) break;
      end = p + len;
    }
    // A list dash or quote marker at the start of a line is Markdown.
    final lineStart = start > 0 ? s.lastIndexOf('\n', start - 1) + 1 : 0;
    if (s.substring(lineStart, start).trim().isEmpty) {
      while (start < end && RegExp(r'[-+>\s]').hasMatch(s[start])) {
        start++;
      }
    }
    // Trim spaces and sentence punctuation from the edges.
    while (start < end && RegExp(r'[\s,.:!)]').hasMatch(s[start])) {
      if (s[start] == ')' && s.substring(start, end).contains('(')) break;
      start++;
    }
    while (end > start && RegExp(r"[\s,.:!'(]").hasMatch(s[end - 1])) {
      end--;
    }
    if (end <= start) {
      i = cmdStart + m.end - m.start;
      continue;
    }
    out.write(s.substring(last, start));
    out.write('\\(${s.substring(start, end)}\\)');
    last = end;
    i = end;
  }
  out.write(s.substring(last));
  return out.toString();
}

final RegExp _powerRe = RegExp(r'(?<![\w\\{}^])([A-Za-z]{1,3}|\d+(?:\.\d+)?)\^(\{[^{}\s]{1,12}\}|-?\d+(?:\.\d+)?|[A-Za-z])(?![\w^])');
final RegExp _fracRe = RegExp(r'(?<![\w/.\\])(\d{1,4})/(\d{1,4})(?![\w/.])');
final RegExp _subscriptRe = RegExp(r'(?<![\w\\])([A-Za-z])_(\{[^{}\s]{1,8}\}|\d{1,2})(?![\w])');

/// Prose segment: bare LaTeX, x^2, x_1 and 3/4 become typeset maths.
String _normalizeProse(String s) {
  s = _wrapBareMath(s);
  String outsideMath(String text, String Function(String) f) {
    final b = StringBuffer();
    var last = 0;
    for (final m in mathPattern.allMatches(text)) {
      b.write(f(text.substring(last, m.start)));
      b.write(m.group(0));
      last = m.end;
    }
    b.write(f(text.substring(last)));
    return b.toString();
  }

  return outsideMath(s, (t) {
    t = t.replaceAllMapped(_powerRe, (m) => '\\(${m.group(1)}^{${_unbrace(m.group(2)!)}}\\)');
    t = t.replaceAllMapped(_subscriptRe, (m) => '\\(${m.group(1)}_{${_unbrace(m.group(2)!)}}\\)');
    t = t.replaceAllMapped(_fracRe, (m) => '\\(\\frac{${m.group(1)}}{${m.group(2)}}\\)');
    return t;
  });
}

String _unbrace(String s) => s.startsWith('{') && s.endsWith('}') ? s.substring(1, s.length - 1) : s;

/// Makes the maths in a reply or note render: wraps bare LaTeX, powers,
/// subscripts and numeric fractions, and repairs doubled backslashes.
/// Code is left untouched; already-delimited maths is kept as it is.
String normalizeMathText(String input) {
  if (input.isEmpty) return input;
  // Un-double JSON-escaped delimiters first: \\( x \\) becomes \( x \).
  final undoubled = StringBuffer();
  var last = 0;
  for (final m in _codePattern.allMatches(input)) {
    undoubled.write(_undoubleDelimiters(input.substring(last, m.start)));
    undoubled.write(m.group(0));
    last = m.end;
  }
  undoubled.write(_undoubleDelimiters(input.substring(last)));
  final text = undoubled.toString();

  final out = StringBuffer();
  last = 0;
  for (final m in _protectedPattern.allMatches(text)) {
    out.write(_normalizeProse(text.substring(last, m.start)));
    out.write(m.group(0));
    last = m.end;
  }
  out.write(_normalizeProse(text.substring(last)));
  return out.toString();
}

final RegExp _protectedPattern = RegExp('${_codePattern.pattern}|${mathPattern.pattern}');

String _undoubleDelimiters(String s) =>
    s.replaceAllMapped(RegExp(r'\\\\([()\[\]])'), (m) => '\\${m.group(1)}');

/// Repairs a formula before typesetting: doubled backslashes from JSON and
/// commands the renderer does not know.
String cleanTex(String tex) {
  var t = tex.replaceAll(RegExp(r'\\\\(?=[a-zA-Z])'), r'\');
  const swaps = {
    r'\degree': r'^{\circ}',
    r'\textdegree': r'^{\circ}',
    r'\celsius': r'^{\circ}\mathrm{C}',
    r'\lt': '<',
    r'\gt': '>',
    r'\R': r'\mathbb{R}',
    r'\N': r'\mathbb{N}',
    r'\Z': r'\mathbb{Z}',
    r'\Q': r'\mathbb{Q}',
    r'\C': r'\mathbb{C}',
    r'\implies': r'\Rightarrow',
    r'\iff': r'\Leftrightarrow',
  };
  swaps.forEach((k, v) => t = t.replaceAll(RegExp('${RegExp.escape(k)}(?![a-zA-Z])'), v));
  // A degree sign typed as ° or º works in text, but not after ^.
  t = t.replaceAll(RegExp(r'\^\s*[°º]'), r'^{\circ}');
  return t;
}

/// A formula written with Unicode symbols, for when it cannot be typeset.
String texToSymbols(String tex) {
  var s = tex;
  const sup = {'0': '⁰', '1': '¹', '2': '²', '3': '³', '4': '⁴', '5': '⁵', '6': '⁶', '7': '⁷', '8': '⁸', '9': '⁹', '-': '⁻', '+': '⁺', 'n': 'ⁿ'};
  const sub = {'0': '₀', '1': '₁', '2': '₂', '3': '₃', '4': '₄', '5': '₅', '6': '₆', '7': '₇', '8': '₈', '9': '₉'};
  final frac = RegExp(r'\\[dt]?frac\s*\{([^{}]*)\}\s*\{([^{}]*)\}');
  for (var i = 0; i < 4 && frac.hasMatch(s); i++) {
    s = s.replaceAllMapped(frac, (m) {
      String wrap(String x) => x.length > 1 ? '($x)' : x;
      return '${wrap(m.group(1)!)}⁄${wrap(m.group(2)!)}';
    });
  }
  s = s.replaceAllMapped(RegExp(r'\\sqrt\s*\{([^{}]*)\}'), (m) => '√(${m.group(1)})');
  s = s.replaceAll(RegExp(r'\^\s*\{?\\circ\}?'), '°');
  const symbols = {
    r'\cup': '∪', r'\cap': '∩', r'\subseteq': '⊆', r'\subset': '⊂', r'\supseteq': '⊇', r'\supset': '⊃',
    r'\notin': '∉', r'\in': '∈', r'\emptyset': '∅', r'\varnothing': '∅', r'\setminus': '∖',
    r'\times': '×', r'\div': '÷', r'\cdot': '·', r'\pm': '±', r'\mp': '∓',
    r'\leq': '≤', r'\le': '≤', r'\geq': '≥', r'\ge': '≥', r'\neq': '≠', r'\ne': '≠',
    r'\approx': '≈', r'\equiv': '≡', r'\cong': '≅', r'\sim': '∼', r'\propto': '∝', r'\infty': '∞',
    r'\sum': '∑', r'\prod': '∏', r'\int': '∫', r'\partial': '∂', r'\nabla': '∇',
    r'\rightarrow': '→', r'\to': '→', r'\leftarrow': '←', r'\Rightarrow': '⇒', r'\Leftrightarrow': '⇔',
    r'\forall': '∀', r'\exists': '∃', r'\neg': '¬', r'\angle': '∠', r'\triangle': '△',
    r'\perp': '⊥', r'\parallel': '∥', r'\circ': '°', r'\ldots': '…', r'\cdots': '⋯', r'\dots': '…',
    r'\alpha': 'α', r'\beta': 'β', r'\gamma': 'γ', r'\Gamma': 'Γ', r'\delta': 'δ', r'\Delta': 'Δ',
    r'\epsilon': 'ε', r'\varepsilon': 'ε', r'\theta': 'θ', r'\Theta': 'Θ', r'\lambda': 'λ', r'\Lambda': 'Λ',
    r'\mu': 'μ', r'\pi': 'π', r'\Pi': 'Π', r'\rho': 'ρ', r'\sigma': 'σ', r'\Sigma': 'Σ', r'\tau': 'τ',
    r'\phi': 'φ', r'\Phi': 'Φ', r'\omega': 'ω', r'\Omega': 'Ω', r'\%': '%',
  };
  symbols.forEach((k, v) => s = s.replaceAll(RegExp('${RegExp.escape(k)}(?![a-zA-Z])'), v));
  s = s.replaceAllMapped(RegExp(r'\^\{([^{}]*)\}|\^(.)'), (m) {
    final e = m.group(1) ?? m.group(2)!;
    return e.split('').every(sup.containsKey) ? e.split('').map((c) => sup[c]).join() : '^($e)';
  });
  s = s.replaceAllMapped(RegExp(r'_\{([^{}]*)\}|_(.)'), (m) {
    final e = m.group(1) ?? m.group(2)!;
    return e.split('').every(sub.containsKey) ? e.split('').map((c) => sub[c]).join() : '_$e';
  });
  s = s.replaceAll(RegExp(r'\\(left|right|mathrm|mathbf|mathbb|text|displaystyle|,|;|!|quad|qquad)(?![a-zA-Z])'), '');
  s = s.replaceAll(RegExp(r'\\[a-zA-Z]+'), '');
  s = s.replaceAll(RegExp(r'[{}]'), '');
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Plain-language version of a reply for text-to-speech: drops Markdown
/// symbols and turns common LaTeX into words instead of reading "backslash".
String speakableText(String input) {
  var s = convertChemInText(normalizeMathText(input));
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
      RegExp(r'\\(left|right|big|Big|bigg|Bigg|quad|qquad|text|textbf|mathrm|mathbf|mathit|operatorname|displaystyle|limits)(?![a-zA-Z])'), ' ');
  s = s.replaceAll(RegExp(r'\^\s*\{?\\circ\}?|\\(text)?degree(?![a-zA-Z])|°'), ' degrees ');
  s = s.replaceAll(r'\%', ' percent ');
  // Fractions, innermost first, so \frac{\frac{a}{b}}{c} is read fully.
  final frac = RegExp(r'\\[dt]?frac\s*\{([^{}]*)\}\s*\{([^{}]*)\}');
  for (var i = 0; i < 4 && frac.hasMatch(s); i++) {
    s = s.replaceAllMapped(frac, (m) => ' ${m.group(1)} over ${m.group(2)} ');
  }
  s = s.replaceAllMapped(RegExp(r'\\[dt]?frac\s*(\w)\s*(\w)'), (m) => ' ${m.group(1)} over ${m.group(2)} ');
  s = s.replaceAllMapped(RegExp(r'\\sqrt\s*\[([^\]]*)\]\s*\{([^{}]*)\}'), (m) => ' root ${m.group(1)} of ${m.group(2)} ');
  const words = {
    r'\cup': ' union ',
    r'\cap': ' intersection ',
    r'\subseteq': ' is a subset of ',
    r'\subset': ' is a subset of ',
    r'\supseteq': ' is a superset of ',
    r'\supset': ' is a superset of ',
    r'\notin': ' is not in ',
    r'\setminus': ' minus ',
    r'\emptyset': ' the empty set ',
    r'\varnothing': ' the empty set ',
    r'\forall': ' for all ',
    r'\exists': ' there exists ',
    r'\cdots': ' and so on ',
    r'\ldots': ' and so on ',
    r'\dots': ' and so on ',
    r'\sum': ' the sum of ',
    r'\prod': ' the product of ',
    r'\int': ' the integral of ',
    r'\lim': ' the limit ',
    r'\log': ' log ',
    r'\ln': ' natural log ',
    r'\sin': ' sine ',
    r'\cos': ' cosine ',
    r'\tan': ' tangent ',
    r'\angle': ' angle ',
    r'\triangle': ' triangle ',
    r'\perp': ' is perpendicular to ',
    r'\parallel': ' is parallel to ',
    r'\propto': ' is proportional to ',
    r'\equiv': ' is equivalent to ',
    r'\sim': ' is similar to ',
    r'\lt': ' less than ',
    r'\gt': ' greater than ',
    r'\mp': ' minus or plus ',
    r'\Delta': ' delta ',
    r'\delta': ' delta ',
    r'\gamma': ' gamma ',
    r'\lambda': ' lambda ',
    r'\mu': ' mu ',
    r'\sigma': ' sigma ',
    r'\Sigma': ' sigma ',
    r'\omega': ' omega ',
    r'\Omega': ' omega ',
    r'\rho': ' rho ',
    r'\phi': ' phi ',
    r'\epsilon': ' epsilon ',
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
  s = s.replaceAllMapped(RegExp(r'_\{([^}]*)\}|_(\w)'), (m) => ' sub ${m.group(1) ?? m.group(2)} ');
  s = s.replaceAll('<=', ' less than or equal to ').replaceAll('>=', ' greater than or equal to ');
  s = s.replaceAll('<', ' less than ').replaceAll('>', ' greater than ');
  s = s.replaceAll('=', ' equals ').replaceAll('+', ' plus ');
  s = s.replaceAll(RegExp(r'(?<=[\w)}\s])-(?=[\s\w(\\{])'), ' minus ').replaceAll('-', ' negative ');
  s = s.replaceAll('/', ' over ');
  s = s.replaceAll(RegExp(r'[()\[\]]'), ' ');
  s = s.replaceAll(RegExp(r'\\[,;!]'), ' ');
  s = s.replaceAll(RegExp(r'\\[a-zA-Z]+'), ' ');
  s = s.replaceAll(RegExp(r'[{}_\\]'), ' ');
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}
