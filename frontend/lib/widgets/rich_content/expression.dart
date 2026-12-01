import 'dart:math' as math;

/// Small spreadsheet/maths expression evaluator shared by the sheet view
/// (cell formulas like `=SUM(B2:B5)*2`) and function plots (`sin(x)+x^2`).
///
/// Values are `double`, `String` or `bool`; errors are [ExprError].
class ExprError implements Exception {
  final String code;
  const ExprError(this.code);
  @override
  String toString() => code;
}

/// Resolves a cell reference (0-based column/row) to its value.
typedef CellResolver = Object? Function(int col, int row);

class Expression {
  final String src;
  int _i = 0;
  final CellResolver? cells;
  final Map<String, double> vars;

  Expression._(this.src, this.cells, this.vars);

  /// Evaluates [source]. [cells] resolves A1 refs; [vars] supplies e.g. x.
  static Object evaluate(String source, {CellResolver? cells, Map<String, double> vars = const {}}) {
    final e = Expression._(source, cells, vars);
    final v = e._comparison();
    e._ws();
    if (e._i < e.src.length) throw const ExprError('#ERR!');
    return v;
  }

  /// Compiles a one-variable function for plotting; returns null if invalid.
  static double Function(double x)? compileFunction(String source) {
    var s = source.trim();
    s = s.replaceFirst(RegExp(r'^(y|f\s*\(\s*x\s*\))\s*=\s*'), '');
    s = _implicitMultiply(s);
    try {
      evaluate(s, vars: {'x': 1.234});
    } catch (_) {
      return null;
    }
    return (x) {
      try {
        return toNumber(evaluate(s, vars: {'x': x}));
      } catch (_) {
        return double.nan;
      }
    };
  }

  /// "2x", "3(x+1)", "x(x-1)", ")(": insert the `*` people leave out.
  static String _implicitMultiply(String s) {
    // Only standalone numbers: "log10(x)" must stay intact.
    s = s.replaceAllMapped(RegExp(r'(?<![A-Za-z_\d.])(\d+(?:\.\d+)?)\s*([a-zA-Z(])'), (m) => '${m[1]}*${m[2]}');
    s = s.replaceAllMapped(RegExp(r'\)\s*([a-zA-Z0-9(])'), (m) => ')*${m[1]}');
    s = s.replaceAllMapped(RegExp(r'\bx\s*\('), (m) => 'x*(');
    return s;
  }

  static double toNumber(Object? v) {
    if (v is double) return v;
    if (v is int) return v.toDouble();
    if (v is bool) return v ? 1 : 0;
    if (v == null) return 0;
    if (v is String) {
      if (v.trim().isEmpty) return 0;
      final n = parseNumber(v);
      if (n != null) return n;
    }
    if (v is ExprError) throw v;
    throw const ExprError('#VALUE!');
  }

  /// Parses "1,234.5", "45%", "$12", "-3" etc.
  static double? parseNumber(String raw) {
    var s = raw.trim().replaceAll(',', '').replaceAll(RegExp(r'^[$€£¥]|(RWF|FRW)\s*$'), '').trim();
    var pct = false;
    if (s.endsWith('%')) {
      pct = true;
      s = s.substring(0, s.length - 1);
    }
    final n = double.tryParse(s);
    if (n == null) return null;
    return pct ? n / 100 : n;
  }

  // ── Recursive descent ──────────────────────────────────────────────────

  void _ws() {
    while (_i < src.length && (src[_i] == ' ' || src[_i] == '\t')) {
      _i++;
    }
  }

  bool _eat(String t) {
    _ws();
    if (src.startsWith(t, _i)) {
      _i += t.length;
      return true;
    }
    return false;
  }

  Object _comparison() {
    var left = _concat();
    while (true) {
      _ws();
      String? op;
      for (final o in ['<=', '>=', '<>', '!=', '==', '<', '>', '=']) {
        if (src.startsWith(o, _i)) {
          op = o;
          break;
        }
      }
      if (op == null) return left;
      _i += op.length;
      final right = _concat();
      int cmp;
      if (left is String && right is String && parseNumber(left) == null) {
        cmp = left.toLowerCase().compareTo(right.toLowerCase());
      } else {
        cmp = toNumber(left).compareTo(toNumber(right));
      }
      left = switch (op) {
        '<' => cmp < 0,
        '>' => cmp > 0,
        '<=' => cmp <= 0,
        '>=' => cmp >= 0,
        '<>' || '!=' => cmp != 0,
        _ => cmp == 0,
      };
    }
  }

  Object _concat() {
    var left = _additive();
    while (_eat('&')) {
      left = '${display(left)}${display(_additive())}';
    }
    return left;
  }

  Object _additive() {
    var left = _term();
    while (true) {
      if (_eat('+')) {
        left = toNumber(left) + toNumber(_term());
      } else if (_eat('-')) {
        left = toNumber(left) - toNumber(_term());
      } else {
        return left;
      }
    }
  }

  Object _term() {
    var left = _power();
    while (true) {
      if (_eat('*') || _eat('×') || _eat('·')) {
        left = toNumber(left) * toNumber(_power());
      } else if (_eat('/') || _eat('÷')) {
        final d = toNumber(_power());
        if (d == 0) throw const ExprError('#DIV/0!');
        left = toNumber(left) / d;
      } else {
        return left;
      }
    }
  }

  Object _power() {
    final base = _unary();
    if (_eat('^') || _eat('**')) {
      // Right-associative: 2^3^2 = 2^9.
      return math.pow(toNumber(base), toNumber(_power())).toDouble();
    }
    return base;
  }

  Object _unary() {
    if (_eat('-') || _eat('−')) return -toNumber(_unary());
    if (_eat('+')) return toNumber(_unary());
    final v = _primary();
    if (_eat('%')) return toNumber(v) / 100;
    return v;
  }

  Object _primary() {
    _ws();
    if (_i >= src.length) throw const ExprError('#ERR!');
    final c = src[_i];

    if (c == '(') {
      _i++;
      final v = _comparison();
      if (!_eat(')')) throw const ExprError('#ERR!');
      return v;
    }
    if (c == '"') {
      final end = src.indexOf('"', _i + 1);
      if (end < 0) throw const ExprError('#ERR!');
      final s = src.substring(_i + 1, end);
      _i = end + 1;
      return s;
    }
    final num = RegExp(r'\d+(\.\d*)?([eE][-+]?\d+)?|\.\d+').matchAsPrefix(src, _i);
    if (num != null) {
      _i = num.end;
      return double.parse(num[0]!);
    }

    // Cell reference or range: A1, $B$2, A1:C3
    final ref = RegExp(r'\$?([A-Za-z]{1,2})\$?(\d+)(?::\$?([A-Za-z]{1,2})\$?(\d+))?')
        .matchAsPrefix(src, _i);
    if (ref != null && cells != null && !_followedByParen(ref.end)) {
      _i = ref.end;
      final c1 = _colIndex(ref[1]!), r1 = int.parse(ref[2]!) - 1;
      if (ref[3] == null) return cells!(c1, r1) ?? '';
      final c2 = _colIndex(ref[3]!), r2 = int.parse(ref[4]!) - 1;
      return _Range([
        for (var r = math.min(r1, r2); r <= math.max(r1, r2); r++)
          for (var cc = math.min(c1, c2); cc <= math.max(c1, c2); cc++) cells!(cc, r),
      ]);
    }

    final id = RegExp(r'[A-Za-z_][A-Za-z0-9_.]*').matchAsPrefix(src, _i);
    if (id != null) {
      _i = id.end;
      final name = id[0]!.toLowerCase();
      if (_eat('(')) {
        final args = <Object>[];
        if (!_eat(')')) {
          do {
            args.add(_comparison());
          } while (_eat(',') || _eat(';'));
          if (!_eat(')')) throw const ExprError('#ERR!');
        }
        return _call(name, args);
      }
      if (vars.containsKey(name)) return vars[name]!;
      switch (name) {
        case 'pi':
          return math.pi;
        case 'e':
          return math.e;
        case 'true':
          return true;
        case 'false':
          return false;
      }
      throw const ExprError('#NAME?');
    }
    if (c == 'π') {
      _i++;
      return math.pi;
    }
    throw const ExprError('#ERR!');
  }

  bool _followedByParen(int at) {
    var j = at;
    while (j < src.length && src[j] == ' ') {
      j++;
    }
    return j < src.length && src[j] == '(';
  }

  static int _colIndex(String letters) {
    var n = 0;
    for (final ch in letters.toUpperCase().codeUnits) {
      n = n * 26 + (ch - 64);
    }
    return n - 1;
  }

  /// Flattens args (ranges included) to numbers, skipping blanks and text
  /// like spreadsheets do.
  static List<double> _numbers(List<Object> args) {
    final out = <double>[];
    for (final a in args) {
      final items = a is _Range ? a.values : [a];
      for (final v in items) {
        if (v is ExprError) throw v;
        if (v is double) {
          out.add(v);
        } else if (v is bool) {
          out.add(v ? 1 : 0);
        } else if (v is String) {
          final n = parseNumber(v);
          if (n != null) out.add(n);
        }
      }
    }
    return out;
  }

  Object _call(String name, List<Object> args) {
    double arg(int i) {
      if (i >= args.length) throw const ExprError('#ERR!');
      final a = args[i];
      if (a is _Range) throw const ExprError('#VALUE!');
      return toNumber(a);
    }

    switch (name) {
      case 'sum':
        return _numbers(args).fold<double>(0, (a, b) => a + b);
      case 'average':
      case 'avg':
      case 'mean':
        final n = _numbers(args);
        if (n.isEmpty) throw const ExprError('#DIV/0!');
        return n.reduce((a, b) => a + b) / n.length;
      case 'min':
        final n = _numbers(args);
        return n.isEmpty ? 0.0 : n.reduce(math.min);
      case 'max':
        final n = _numbers(args);
        return n.isEmpty ? 0.0 : n.reduce(math.max);
      case 'count':
        return _numbers(args).length.toDouble();
      case 'counta':
        return args
            .expand((a) => a is _Range ? a.values : [a])
            .where((v) => v != null && v.toString().trim().isNotEmpty)
            .length
            .toDouble();
      case 'product':
        return _numbers(args).fold<double>(1, (a, b) => a * b);
      case 'median':
        final n = _numbers(args)..sort();
        if (n.isEmpty) throw const ExprError('#NUM!');
        final m = n.length ~/ 2;
        return n.length.isOdd ? n[m] : (n[m - 1] + n[m]) / 2;
      case 'stdev':
        final n = _numbers(args);
        if (n.length < 2) throw const ExprError('#DIV/0!');
        final mean = n.reduce((a, b) => a + b) / n.length;
        return math.sqrt(n.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) / (n.length - 1));
      case 'round':
        final p = args.length > 1 ? arg(1).toInt() : 0;
        final f = math.pow(10, p);
        return (arg(0) * f).roundToDouble() / f;
      case 'roundup':
        final f = math.pow(10, args.length > 1 ? arg(1).toInt() : 0);
        return (arg(0) * f).ceilToDouble() / f;
      case 'rounddown':
      case 'trunc':
        final f = math.pow(10, args.length > 1 ? arg(1).toInt() : 0);
        return (arg(0) * f).truncateToDouble() / f;
      case 'int':
      case 'floor':
        return arg(0).floorToDouble();
      case 'ceiling':
      case 'ceil':
        return arg(0).ceilToDouble();
      case 'abs':
        return arg(0).abs();
      case 'sqrt':
        final v = arg(0);
        if (v < 0) throw const ExprError('#NUM!');
        return math.sqrt(v);
      case 'power':
      case 'pow':
        return math.pow(arg(0), arg(1)).toDouble();
      case 'mod':
        return arg(0) % arg(1);
      case 'exp':
        return math.exp(arg(0));
      case 'ln':
        return math.log(arg(0));
      case 'log':
        return args.length > 1 ? math.log(arg(0)) / math.log(arg(1)) : math.log(arg(0)) / math.ln10;
      case 'log10':
        return math.log(arg(0)) / math.ln10;
      case 'sin':
        return math.sin(arg(0));
      case 'cos':
        return math.cos(arg(0));
      case 'tan':
        return math.tan(arg(0));
      case 'asin':
        return math.asin(arg(0));
      case 'acos':
        return math.acos(arg(0));
      case 'atan':
        return math.atan(arg(0));
      case 'radians':
        return arg(0) * math.pi / 180;
      case 'degrees':
        return arg(0) * 180 / math.pi;
      case 'pi':
        return math.pi;
      case 'if':
        final cond = args.isNotEmpty ? args[0] : false;
        final truthy = cond is bool ? cond : toNumber(cond) != 0;
        if (truthy) return args.length > 1 ? args[1] : true;
        return args.length > 2 ? args[2] : false;
      case 'and':
        return args.every((a) => a is bool ? a : toNumber(a) != 0);
      case 'or':
        return args.any((a) => a is bool ? a : toNumber(a) != 0);
      case 'not':
        final a = args.isEmpty ? false : args[0];
        return !(a is bool ? a : toNumber(a) != 0);
    }
    throw const ExprError('#NAME?');
  }

  /// How a computed value is shown in a cell.
  static String display(Object? v) {
    if (v == null) return '';
    if (v is bool) return v ? 'TRUE' : 'FALSE';
    if (v is double) {
      if (v.isNaN) return '#NUM!';
      if (v.isInfinite) return '#DIV/0!';
      if (v == v.roundToDouble() && v.abs() < 1e15) return v.toInt().toString();
      var s = v.toStringAsFixed(6);
      s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
      return s;
    }
    return v.toString();
  }
}

class _Range {
  final List<Object?> values;
  _Range(this.values);
  @override
  String toString() => '#VALUE!';
}
