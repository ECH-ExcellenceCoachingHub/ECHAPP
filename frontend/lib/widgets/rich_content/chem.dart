/// Converts mhchem notation (`\ce{...}`, `\pu{...}`) into plain LaTeX that
/// flutter_math_fork can draw, e.g.
///   \ce{2H2 + O2 -> 2H2O}         → 2\mathrm{H}_{2} + \mathrm{O}_{2} \rightarrow 2\mathrm{H}_{2}\mathrm{O}
///   \ce{SO4^2-}  \ce{Fe^{3+}}     → charges as superscripts
///   \ce{N2 + 3H2 <=>[Fe] 2NH3}    → equilibrium arrow with the catalyst above
///   \ce{CuSO4.5H2O}  \ce{CO2 ^}   → hydrate dot, gas arrow
library;

final RegExp _ceStart = RegExp(r'\\(ce|pu)\s*\{');

/// Replaces every \ce{..}/\pu{..} in [tex] (already inside math) with LaTeX.
String convertChemInMath(String tex) => _replaceCe(tex, wrap: false);

/// Replaces bare \ce{..}/\pu{..} in prose, wrapping each in inline math.
String convertChemInText(String text) => _replaceCe(text, wrap: true);

String _replaceCe(String s, {required bool wrap}) {
  if (!s.contains(r'\ce') && !s.contains(r'\pu')) return s;
  final out = StringBuffer();
  var i = 0;
  while (true) {
    final m = _ceStart.firstMatch(s.substring(i));
    if (m == null) break;
    final start = i + m.start;
    final open = i + m.end - 1;
    final close = _matchBrace(s, open);
    if (close < 0) break;
    out.write(s.substring(i, start));
    final body = s.substring(open + 1, close);
    final latex = m.group(1) == 'pu' ? _units(body) : chemToLatex(body);
    out.write(wrap ? '\\($latex\\)' : '{$latex}');
    i = close + 1;
  }
  out.write(s.substring(i));
  return out.toString();
}

int _matchBrace(String s, int open) {
  var depth = 0;
  for (var j = open; j < s.length; j++) {
    if (s[j] == '{') depth++;
    if (s[j] == '}') {
      depth--;
      if (depth == 0) return j;
    }
  }
  return -1;
}

String _units(String body) {
  // "123 kJ/mol" → 123\ \mathrm{kJ/mol}
  final m = RegExp(r'^\s*([-+]?[\d.,]+(?:[eE][-+]?\d+)?)\s*(.*)$').firstMatch(body);
  if (m == null) return '\\mathrm{${_escape(body)}}';
  final unit = m.group(2)!.trim();
  return unit.isEmpty ? m.group(1)! : '${m.group(1)}\\ \\mathrm{${_escape(unit).replaceAll(' ', '\\,')}}';
}

const _arrows = {
  '<=>>': r'\rightleftharpoons',
  '<<=>': r'\rightleftharpoons',
  '<=>': r'\rightleftharpoons',
  '<->': r'\leftrightarrow',
  '->': r'\rightarrow',
  '<-': r'\leftarrow',
  '=': '=',
};

/// Converts the body of a \ce{} to LaTeX.
String chemToLatex(String body) {
  final tokens = _tokenize(body.trim());
  final parts = <String>[];
  for (var t = 0; t < tokens.length; t++) {
    final tok = tokens[t];
    final arrow = _arrowToken(tok);
    if (arrow != null) {
      parts.add(arrow);
    } else if (tok == '+') {
      parts.add('+');
    } else if (tok == '^') {
      parts.add(r'\uparrow');
    } else if (tok == 'v') {
      parts.add(r'\downarrow');
    } else if (tok == '(v)') {
      parts.add(r'\downarrow');
    } else if (tok == '(^)') {
      parts.add(r'\uparrow');
    } else {
      parts.add(_species(tok));
    }
  }
  return parts.join(' ');
}

/// Splits on whitespace, but keeps `->[a][b]` conditions together.
List<String> _tokenize(String s) {
  final out = <String>[];
  var cur = StringBuffer();
  var bracket = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (c == '[') bracket++;
    if (c == ']') bracket--;
    if (c.trim().isEmpty && bracket <= 0) {
      if (cur.isNotEmpty) out.add(cur.toString());
      cur = StringBuffer();
    } else {
      cur.write(c);
    }
  }
  if (cur.isNotEmpty) out.add(cur.toString());
  return out;
}

String? _arrowToken(String tok) {
  for (final entry in _arrows.entries) {
    if (!tok.startsWith(entry.key)) continue;
    final rest = tok.substring(entry.key.length);
    if (entry.key == '=' && rest.isNotEmpty) return null;
    if (rest.isEmpty) return entry.value;
    final conds = RegExp(r'\[([^\]]*)\]').allMatches(rest).map((m) => m.group(1)!).toList();
    if (conds.isEmpty) return null;
    final above = _condition(conds[0]);
    final below = conds.length > 1 ? _condition(conds[1]) : '';
    if (entry.value == r'\rightarrow') {
      return below.isEmpty ? '\\xrightarrow{$above}' : '\\xrightarrow[$below]{$above}';
    }
    if (entry.value == r'\leftarrow') {
      return below.isEmpty ? '\\xleftarrow{$above}' : '\\xleftarrow[$below]{$above}';
    }
    if (entry.value == r'\rightleftharpoons') {
      return below.isEmpty ? '\\xrightleftharpoons{$above}' : '\\xrightleftharpoons[$below]{$above}';
    }
    final withAbove = '\\overset{$above}{${entry.value}}';
    return below.isEmpty ? withAbove : '\\underset{$below}{$withAbove}';
  }
  return null;
}

String _condition(String c) {
  final t = c.trim();
  if (t.isEmpty) return '';
  // Conditions are often formulas themselves ("Fe", "H2SO4") or words ("heat").
  if (RegExp(r'^[A-Z][A-Za-z0-9()+\-^.]*$').hasMatch(t)) return _species(t);
  return '\\text{${_escape(t)}}';
}

String _species(String tok) {
  var s = tok;
  final out = StringBuffer();

  // Leading stoichiometric coefficient: 2, 1/2, 0.5, n
  final coef = RegExp(r'^(\d+/\d+|\d*\.\d+|\d+|[a-z](?=[A-Z(]))').firstMatch(s);
  if (coef != null) {
    final c = coef.group(1)!;
    out.write(c.contains('/') ? '\\tfrac{${c.split('/')[0]}}{${c.split('/')[1]}}' : c);
    s = s.substring(c.length);
  }

  // Trailing state: (aq) (s) (l) (g)
  String? state;
  final st = RegExp(r'\((aq|s|l|g|ppt)\)$').firstMatch(s);
  if (st != null) {
    state = st.group(1);
    s = s.substring(0, st.start);
  }

  // Charge: explicit ^{..} / ^.. or a trailing +/- run.
  String? charge;
  final caret = RegExp(r'\^\{?([0-9]*[+\-]+|[+\-]?[0-9]*)\}?$').firstMatch(s);
  if (caret != null && caret.start > 0) {
    charge = caret.group(1);
    s = s.substring(0, caret.start);
  } else {
    final tail = RegExp(r'([0-9]*)([+\-]+)$').firstMatch(s);
    if (tail != null && tail.start > 0) {
      final digits = tail.group(1)!;
      final head = s.substring(0, tail.start);
      final singleElement = RegExp(r'^[A-Z][a-z]?$').hasMatch(head);
      if (digits.isNotEmpty && singleElement) {
        // Fe3+ → Fe^{3+}
        charge = '$digits${tail.group(2)}';
        s = head;
      } else {
        // NO3- → NO_3^-
        charge = tail.group(2);
        s = s.substring(0, tail.start + digits.length);
      }
    }
  }

  out.write(_formulaBody(s));
  if (charge != null && charge.isNotEmpty) {
    out.write('^{$charge}');
  }
  if (state != null) out.write('\\text{($state)}');
  return out.toString();
}

/// H2SO4 → \mathrm{H}_{2}\mathrm{S}\mathrm{O}_{4}; handles (), [], hydrates.
String _formulaBody(String s) {
  final out = StringBuffer();
  var i = 0;
  while (i < s.length) {
    final c = s[i];
    if (RegExp(r'[A-Z]').hasMatch(c)) {
      var j = i + 1;
      while (j < s.length && RegExp(r'[a-z]').hasMatch(s[j])) {
        j++;
      }
      out.write('\\mathrm{${s.substring(i, j)}}');
      i = j;
    } else if (RegExp(r'[0-9]').hasMatch(c)) {
      var j = i;
      while (j < s.length && RegExp(r'[0-9]').hasMatch(s[j])) {
        j++;
      }
      final prev = i > 0 ? s[i - 1] : '';
      final n = s.substring(i, j);
      // Digits after an element or bracket are subscripts; after a hydrate
      // dot they are a coefficient (CuSO4·5H2O).
      if (RegExp(r'[A-Za-z)\]]').hasMatch(prev)) {
        out.write('_{$n}');
      } else {
        out.write(n);
      }
      i = j;
    } else if (c == '.' || c == '*' || c == '·') {
      out.write(r'\cdot ');
      i++;
    } else if (c == '(' || c == ')' || c == '[' || c == ']') {
      out.write(c);
      i++;
    } else if (c == '{' || c == '}') {
      i++;
    } else if (RegExp(r'[a-z]').hasMatch(c)) {
      // lone lowercase (e.g. "e-" electron, "n" neutron)
      out.write('\\mathrm{$c}');
      i++;
    } else {
      out.write(c);
      i++;
    }
  }
  return out.toString();
}

String _escape(String s) => s.replaceAllMapped(RegExp(r'([#$%&_{}])'), (m) => '\\${m[1]}');
