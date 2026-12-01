import 'dart:convert';

import 'chem.dart';

/// One renderable piece of an AI reply.
sealed class ContentBlock {
  const ContentBlock();
}

/// Markdown prose (may contain math, code, lists...).
class MarkdownBlock extends ContentBlock {
  final String text;
  const MarkdownBlock(this.text);
}

/// A table of cells; cell text is inline Markdown/LaTeX.
class TableBlock extends ContentBlock {
  final List<String> header;
  final List<List<String>> rows;
  final List<String?> align; // 'left' | 'center' | 'right' | null
  const TableBlock(this.header, this.rows, this.align);
}

/// A spreadsheet (first row = header). Cells may hold formulas (`=SUM(B2:B4)`).
class SheetBlock extends ContentBlock {
  final List<List<String>> grid;
  final String? title;
  const SheetBlock(this.grid, {this.title});
}

/// A chart described by a JSON-like spec (see ChartView).
class ChartBlock extends ContentBlock {
  final Map<String, dynamic> spec;
  const ChartBlock(this.spec);
}

/// A flowchart in Mermaid syntax.
class DiagramBlock extends ContentBlock {
  final String source;
  const DiagramBlock(this.source);
}

// ── Shared patterns ──────────────────────────────────────────────────────

/// Math delimiters: $$..$$, \[..\], \(..\), $..$ (not prices).
final RegExp mathPattern = RegExp(
  r'\$\$([\s\S]+?)\$\$'
  r'|\\\[([\s\S]+?)\\\]'
  r'|\\\(([\s\S]+?)\\\)'
  r'|(?<![\\$\w])\$(?![\s$])([^$\n]+?)(?<!\s)\$(?![\d$])',
);

final RegExp _fenceOpen = RegExp(r'^\s{0,3}(`{3,}|~{3,})\s*([\w+#.-]*)[^\n]*$');

const _chartLangs = {'chart', 'graph', 'plot', 'function', 'functions', 'barchart', 'linechart', 'piechart', 'vega'};
const _sheetLangs = {'sheet', 'spreadsheet', 'excel', 'xlsx', 'csv', 'tsv', 'table', 'grid', 'data'};
const _diagramLangs = {'mermaid', 'flowchart', 'diagram', 'flow'};
const _plainLangs = {'', 'text', 'txt', 'plaintext', 'plain', 'output', 'console'};

/// Parses an AI reply into blocks. Never throws: anything it cannot
/// understand stays Markdown.
List<ContentBlock> parseContentBlocks(String raw) {
  var text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  text = _convertChemOutsideCode(text);
  text = _convertHtml(text);

  final blocks = <ContentBlock>[];
  final md = <String>[];
  void flushMd() {
    final s = md.join('\n');
    if (s.trim().isNotEmpty) blocks.add(MarkdownBlock(s));
    md.clear();
  }

  void addBlock(ContentBlock b) {
    flushMd();
    blocks.add(b);
  }

  final lines = text.split('\n');
  var i = 0;
  var inDisplayMath = false;
  while (i < lines.length) {
    final line = lines[i];

    // ── fenced code ──
    final fence = inDisplayMath ? null : _fenceOpen.firstMatch(line);
    if (fence != null) {
      final marker = fence.group(1)!;
      final lang = fence.group(2)!.toLowerCase();
      final body = <String>[];
      var j = i + 1;
      var closed = false;
      while (j < lines.length) {
        if (lines[j].trim().startsWith(marker[0] * 3) && lines[j].trim().replaceAll(marker[0], '').isEmpty) {
          closed = true;
          break;
        }
        body.add(lines[j]);
        j++;
      }
      final content = body.join('\n');
      final block = _fencedBlock(lang, content);
      if (block != null) {
        addBlock(block);
      } else {
        md.addAll(lines.sublist(i, closed ? j + 1 : j));
        if (!closed) md.add(marker); // close a truncated fence
      }
      i = closed ? j + 1 : j;
      continue;
    }

    // ── display math spanning lines (\[ .. \] or $$ .. $$): leave untouched,
    // so `a  &= b` rows are never mistaken for an aligned table ──
    final dollars = RegExp(r'\$\$').allMatches(line).length;
    final openBr = RegExp(r'\\\[').allMatches(line).length;
    final closeBr = RegExp(r'\\\]').allMatches(line).length;
    if (inDisplayMath) {
      md.add(line);
      if (closeBr > openBr || dollars.isOdd) inDisplayMath = false;
      i++;
      continue;
    }
    if (openBr > closeBr || dollars.isOdd) {
      inDisplayMath = true;
      md.add(line);
      i++;
      continue;
    }

    // ── tables ──
    final t = _tryTableAt(lines, i);
    if (t != null) {
      addBlock(t.$1);
      i = t.$2;
      continue;
    }

    md.add(line);
    i++;
  }
  flushMd();
  return blocks;
}

// ── \ce conversion (outside code) ────────────────────────────────────────

String _convertChemOutsideCode(String text) {
  if (!text.contains(r'\ce') && !text.contains(r'\pu')) return text;
  return _mapOutsideCode(text, (chunk) {
    // Inside math: convert in place. Outside: convert and wrap in \( \).
    final out = StringBuffer();
    var last = 0;
    for (final m in mathPattern.allMatches(chunk)) {
      out.write(convertChemInText(chunk.substring(last, m.start)));
      out.write(convertChemInMath(m.group(0)!));
      last = m.end;
    }
    out.write(convertChemInText(chunk.substring(last)));
    return out.toString();
  });
}

final RegExp _codeSpans = RegExp(r'(```|~~~)[\s\S]*?(\1|$)|`[^`\n]+`');

String _mapOutsideCode(String text, String Function(String) f) {
  final out = StringBuffer();
  var last = 0;
  for (final m in _codeSpans.allMatches(text)) {
    out.write(f(text.substring(last, m.start)));
    out.write(m.group(0));
    last = m.end;
  }
  out.write(f(text.substring(last)));
  return out.toString();
}

// ── HTML (tables and common inline tags) ─────────────────────────────────

String _convertHtml(String text) {
  if (!text.contains('<')) return text;
  return _mapOutsideCode(text, (chunk) {
    var s = chunk.replaceAllMapped(
      RegExp(r'<table[^>]*>([\s\S]*?)</table>', caseSensitive: false),
      (m) => '\n${_htmlTableToPipe(m.group(1)!)}\n',
    );
    s = s
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '  \n')
        .replaceAllMapped(RegExp(r'<(b|strong)>(.*?)</\1>', caseSensitive: false), (m) => '**${m[2]}**')
        .replaceAllMapped(RegExp(r'<(i|em)>(.*?)</\1>', caseSensitive: false), (m) => '*${m[2]}*')
        .replaceAllMapped(RegExp(r'<sub>(.*?)</sub>', caseSensitive: false), (m) => '\\(_{\\text{${m[1]}}}\\)')
        .replaceAllMapped(RegExp(r'<sup>(.*?)</sup>', caseSensitive: false), (m) => '\\(^{\\text{${m[1]}}}\\)')
        .replaceAllMapped(RegExp(r'<code>(.*?)</code>', caseSensitive: false), (m) => '`${m[1]}`')
        .replaceAll(RegExp(r'</?(p|div|span)[^>]*>', caseSensitive: false), '');
    return s;
  });
}

String _htmlTableToPipe(String inner) {
  final rows = <List<String>>[];
  var headerRows = 0;
  for (final tr in RegExp(r'<tr[^>]*>([\s\S]*?)</tr>', caseSensitive: false).allMatches(inner)) {
    final cells = <String>[];
    var isHead = false;
    for (final cell in RegExp(r'<(t[hd])[^>]*>([\s\S]*?)</\1>', caseSensitive: false).allMatches(tr.group(1)!)) {
      if (cell.group(1)!.toLowerCase() == 'th') isHead = true;
      cells.add(_stripTags(cell.group(2)!));
    }
    if (cells.isEmpty) continue;
    if (isHead && rows.length == headerRows) headerRows++;
    rows.add(cells);
  }
  if (rows.isEmpty) return _stripTags(inner);
  return _toPipe(rows);
}

String _stripTags(String s) => s
    .replaceAllMapped(RegExp(r'<(b|strong)>(.*?)</\1>', caseSensitive: false), (m) => '**${m[2]}**')
    .replaceAll(RegExp(r'<[^>]+>'), ' ')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll('|', r'\|')
    .trim();

String _toPipe(List<List<String>> rows) {
  final width = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
  String line(List<String> r) => '| ${[...r, for (var k = r.length; k < width; k++) ''].join(' | ')} |';
  return [line(rows.first), '|${List.filled(width, ' --- ').join('|')}|', ...rows.skip(1).map(line)].join('\n');
}

// ── Fenced blocks ────────────────────────────────────────────────────────

ContentBlock? _fencedBlock(String lang, String content) {
  if (content.trim().isEmpty) return null;
  if (_chartLangs.contains(lang)) return _chartFromText(content, lang);
  if (lang == 'json') {
    final spec = lenientJson(content);
    if (spec is Map<String, dynamic> && _looksLikeChart(spec)) return ChartBlock(spec);
    return null;
  }
  if (_diagramLangs.contains(lang)) {
    final pie = _mermaidPie(content);
    if (pie != null) return ChartBlock(pie);
    return DiagramBlock(content);
  }
  if (_sheetLangs.contains(lang)) {
    final grid = parseDelimited(content, lang == 'tsv' ? '\t' : null);
    if (grid != null && grid.isNotEmpty) return SheetBlock(grid);
    return null;
  }
  if (_plainLangs.contains(lang)) {
    // Models often put aligned/ASCII tables inside plain fences.
    final lines = content.split('\n').where((l) => l.trim().isNotEmpty).toList();
    final t = _tryTableAt(lines, 0);
    if (t != null && t.$2 >= lines.length) return t.$1;
    if (lang.isEmpty) {
      final mer = RegExp(r'^\s*(graph|flowchart)\s+(TD|TB|LR|RL|BT)\b').hasMatch(content);
      if (mer) return DiagramBlock(content);
    }
  }
  return null;
}

bool _looksLikeChart(Map<String, dynamic> m) =>
    m.containsKey('type') && (m.containsKey('data') || m.containsKey('series') || m.containsKey('functions') || m.containsKey('function') || m.containsKey('datasets'));

ContentBlock? _chartFromText(String content, String lang) {
  final json = lenientJson(content);
  if (json is Map<String, dynamic>) return ChartBlock(json);
  if (json is List) return ChartBlock({'type': 'bar', 'data': json});

  // Plain function list: "y = x^2", "sin(x)", optional "x: -5..5"
  final fns = <String>[];
  double? xMin, xMax;
  String? title;
  for (final l in content.split('\n')) {
    final line = l.trim();
    if (line.isEmpty) continue;
    final range = RegExp(r'^(?:x|range|domain)\s*[:=]?\s*\[?\s*(-?[\d.]+)\s*(?:\.\.|,|to)\s*(-?[\d.]+)\s*\]?$', caseSensitive: false)
        .firstMatch(line);
    if (range != null) {
      xMin = double.tryParse(range.group(1)!);
      xMax = double.tryParse(range.group(2)!);
      continue;
    }
    final t = RegExp(r'^title\s*:\s*(.+)$', caseSensitive: false).firstMatch(line);
    if (t != null) {
      title = t.group(1);
      continue;
    }
    fns.add(line.replaceFirst(RegExp(r'^[-*]\s*'), ''));
  }
  if (fns.isEmpty) return null;
  return ChartBlock({
    'type': 'function',
    'functions': fns,
    if (xMin != null) 'xMin': xMin,
    if (xMax != null) 'xMax': xMax,
    if (title != null) 'title': title,
  });
}

Map<String, dynamic>? _mermaidPie(String src) {
  final lines = src.trim().split('\n');
  if (lines.isEmpty || !lines.first.trim().toLowerCase().startsWith('pie')) return null;
  String? title = RegExp(r'title\s+(.+)$').firstMatch(lines.first)?.group(1);
  final labels = <String>[];
  final values = <double>[];
  for (final l in lines.skip(1)) {
    final t = RegExp(r'^\s*title\s+(.+)$').firstMatch(l);
    if (t != null) {
      title = t.group(1);
      continue;
    }
    final m = RegExp(r'^\s*"([^"]+)"\s*:\s*(-?[\d.]+)').firstMatch(l);
    if (m != null) {
      labels.add(m.group(1)!);
      values.add(double.parse(m.group(2)!));
    }
  }
  if (labels.isEmpty) return null;
  return {
    'type': 'pie',
    if (title != null) 'title': title,
    'labels': labels,
    'series': [
      {'data': values},
    ],
  };
}

/// JSON that tolerates comments, trailing commas and single quotes.
Object? lenientJson(String s) {
  var t = s.trim();
  if (!(t.startsWith('{') || t.startsWith('['))) return null;
  try {
    return jsonDecode(t);
  } catch (_) {}
  t = t
      .replaceAll(RegExp(r'//[^\n]*'), '')
      .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
      ;
  t = t.replaceAllMapped(RegExp(r',\s*([}\]])'), (m) => m[1]!);
  try {
    return jsonDecode(t);
  } catch (_) {}
  // Unquoted keys / single quotes.
  final fixed = t
      .replaceAllMapped(RegExp(r"'([^'\\]*)'"), (m) => '"${m[1]}"')
      .replaceAllMapped(RegExp(r'([{,]\s*)([A-Za-z_][A-Za-z0-9_]*)\s*:'), (m) => '${m[1]}"${m[2]}":');
  try {
    return jsonDecode(fixed);
  } catch (_) {
    return null;
  }
}

// ── Delimited data (CSV / TSV / pipes / aligned) ─────────────────────────

/// Parses CSV, TSV, semicolon or pipe-separated text into a grid.
List<List<String>>? parseDelimited(String content, [String? forced]) {
  final lines = content.split('\n').where((l) => l.trim().isNotEmpty).toList();
  if (lines.isEmpty) return null;

  // Pipe table inside a sheet fence.
  if (lines.first.trim().startsWith('|') || (lines.length > 1 && _isSeparatorRow(lines[1]))) {
    final rows = lines.where((l) => !_isSeparatorRow(l)).map(splitPipeRow).toList();
    return _pad(rows);
  }

  final delim = forced ??
      (lines.first.contains('\t')
          ? '\t'
          : lines.first.split(';').length > lines.first.split(',').length
              ? ';'
              : ',');
  final rows = <List<String>>[];
  if (delim == ',' || delim == ';') {
    // Proper CSV with quoted fields (may contain the delimiter).
    for (final l in lines) {
      rows.add(_csvRow(l, delim));
    }
  } else {
    for (final l in lines) {
      rows.add(l.split(delim).map((c) => c.trim()).toList());
    }
  }
  if (rows.every((r) => r.length < 2)) {
    // Not delimited: try whitespace alignment.
    final aligned = lines.map((l) => l.trim().split(RegExp(r'\s{2,}|\t'))).toList();
    if (aligned.every((r) => r.length >= 2)) return _pad(aligned);
  }
  return _pad(rows);
}

List<String> _csvRow(String line, String delim) {
  final out = <String>[];
  final cur = StringBuffer();
  var quoted = false;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (quoted) {
      if (c == '"' && i + 1 < line.length && line[i + 1] == '"') {
        cur.write('"');
        i++;
      } else if (c == '"') {
        quoted = false;
      } else {
        cur.write(c);
      }
    } else if (c == '"' && cur.toString().trim().isEmpty) {
      quoted = true;
      cur.clear();
    } else if (c == delim) {
      out.add(cur.toString().trim());
      cur.clear();
    } else {
      cur.write(c);
    }
  }
  out.add(cur.toString().trim());
  return out;
}

List<List<String>> _pad(List<List<String>> rows) {
  if (rows.isEmpty) return rows;
  final w = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
  return [
    for (final r in rows) [...r, for (var k = r.length; k < w; k++) ''],
  ];
}

// `:-:` (one dash between colons) is valid alignment syntax too.
final RegExp _sepRow = RegExp(r'^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$');
bool _isSeparatorRow(String l) => _sepRow.hasMatch(l) && l.contains('-');

/// Splits `| a | b |` respecting `\|`, code spans and inline math.
List<String> splitPipeRow(String line) {
  var s = line.trim();
  if (s.startsWith('|') || s.startsWith('│')) s = s.substring(1);
  if (s.endsWith('|') || s.endsWith('│')) s = s.substring(0, s.length - 1);
  final cells = <String>[];
  final cur = StringBuffer();
  var inCode = false;
  var inMath = false; // \( .. \)
  var inDollar = false;
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (c == '\\' && i + 1 < s.length) {
      final n = s[i + 1];
      if (n == '|' && !inMath && !inDollar) {
        cur.write('|');
        i++;
        continue;
      }
      if (n == '(') inMath = true;
      if (n == ')') inMath = false;
      cur.write(c);
      cur.write(n);
      i++;
      continue;
    }
    if (c == '`') inCode = !inCode;
    if (c == r'$' && !inCode) inDollar = !inDollar;
    if ((c == '|' || c == '│') && !inCode && !inMath && !inDollar) {
      cells.add(cur.toString().trim());
      cur.clear();
      continue;
    }
    cur.write(c);
  }
  cells.add(cur.toString().trim());
  return cells;
}

// ── Table detection in prose ─────────────────────────────────────────────

/// Returns (table, nextLineIndex) if a table starts at [start].
(ContentBlock, int)? _tryTableAt(List<String> lines, int start) {
  return _pipeTable(lines, start) ?? _boxTable(lines, start) ?? _alignedTable(lines, start);
}

(ContentBlock, int)? _pipeTable(List<String> lines, int start) {
  final first = lines[start];
  if (!first.contains('|')) return null;
  // The separator must contain a pipe, so "text with |x|" over a `---` rule
  // is not read as a table.
  final hasSep = start + 1 < lines.length &&
      _isSeparatorRow(lines[start + 1]) &&
      lines[start + 1].contains('|') &&
      splitPipeRow(first).length >= 2;
  final pipeLine = RegExp(r'^\s*\|.*\|\s*$');

  if (!hasSep) {
    // Pipe rows with no separator: at least two `| .. |` lines.
    if (!pipeLine.hasMatch(first)) return null;
    var j = start;
    while (j < lines.length && pipeLine.hasMatch(lines[j])) {
      j++;
    }
    if (j - start < 2) return null;
    final rows = lines.sublist(start, j).map(splitPipeRow).toList();
    if (rows.first.length < 2) return null;
    return (_tableFrom(rows, null), j);
  }

  final header = splitPipeRow(first);
  final align = splitPipeRow(lines[start + 1]).map((c) {
    final l = c.startsWith(':'), r = c.endsWith(':');
    return l && r ? 'center' : r ? 'right' : l ? 'left' : null;
  }).toList();
  var j = start + 2;
  final rows = <List<String>>[];
  while (j < lines.length && lines[j].contains('|') && lines[j].trim().isNotEmpty) {
    if (!_isSeparatorRow(lines[j])) rows.add(splitPipeRow(lines[j]));
    j++;
  }
  return (_tableFrom([header, ...rows], align), j);
}

final RegExp _boxBorder = RegExp(r'^\s*[+┌├└╔╠╚┏┣┗╭╰][-=─━═┬┼┴╤╪╧+┐┤┘╗╣╝┓┫┛╮╯\s]*$');

(ContentBlock, int)? _boxTable(List<String> lines, int start) {
  if (!_boxBorder.hasMatch(lines[start]) || !lines[start].contains(RegExp(r'[-─━═=]{2,}'))) return null;
  final rows = <List<String>>[];
  var j = start;
  while (j < lines.length) {
    final l = lines[j];
    if (_boxBorder.hasMatch(l)) {
      j++;
      continue;
    }
    if (RegExp(r'^\s*[|│┃║]').hasMatch(l)) {
      rows.add(splitPipeRow(l.replaceAll(RegExp(r'[│┃║]'), '|')));
      j++;
      continue;
    }
    break;
  }
  if (rows.length < 2) return null;
  return (_tableFrom(rows, null), j);
}

(ContentBlock, int)? _alignedTable(List<String> lines, int start) {
  final splitter = RegExp(r'\t+|\s{2,}');
  bool candidate(String l) {
    final t = l.trim();
    if (t.isEmpty || t.length > 180) return false;
    if (RegExp(r'^(#|>|[-*+]\s|\d+[.)]\s)').hasMatch(t)) return false;
    if (t.contains(r'\[') || t.contains(r'$$')) return false;
    return t.split(splitter).length >= 2;
  }

  if (!candidate(lines[start])) return null;
  final cols = lines[start].trim().split(splitter).length;
  final usesTab = lines[start].contains('\t');
  var j = start + 1;
  // Optional underline row after the header: "----  ------" or "====".
  var sawUnderline = false;
  if (j < lines.length && RegExp(r'^\s*[-=]{3,}([\s]+[-=]{3,})*\s*$').hasMatch(lines[j])) {
    sawUnderline = true;
    j++;
  }
  final rows = <List<String>>[lines[start].trim().split(splitter)];
  while (j < lines.length && candidate(lines[j]) && lines[j].trim().split(splitter).length == cols) {
    rows.add(lines[j].trim().split(splitter));
    j++;
  }
  final minRows = usesTab || sawUnderline ? 2 : 3;
  if (rows.length < minRows) return null;
  // Prose with double spaces is not a table: cells must be short.
  final cells = rows.expand((r) => r).toList();
  if (cells.any((c) => c.length > 60)) return null;
  final avg = cells.fold<int>(0, (a, c) => a + c.length) / cells.length;
  if (avg > 28) return null;
  return (_tableFrom(rows, null), j);
}

TableBlock _tableFrom(List<List<String>> rows, List<String?>? align) {
  final padded = _pad(rows);
  final width = padded.first.length;
  return TableBlock(
    padded.first,
    padded.skip(1).toList(),
    align == null ? List.filled(width, null) : [...align.take(width), for (var k = align.length; k < width; k++) null],
  );
}
