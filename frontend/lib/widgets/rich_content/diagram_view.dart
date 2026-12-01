import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:excellencecoachinghub/config/app_theme.dart';

/// Native renderer for Mermaid flowcharts (`graph TD`, `flowchart LR`):
/// nodes with shapes, labelled/dotted/thick edges, `A & B --> C`, cycles.
/// Works the same on web, mobile and desktop (no WebView, no JS).

enum FlowShape { rect, round, stadium, circle, diamond, hexagon, cylinder, subroutine, parallelogram }

class FlowNode {
  final String id;
  String label;
  FlowShape shape;
  int layer = 0;
  double order = 0;
  Size size = Size.zero;
  Offset center = Offset.zero;
  FlowNode(this.id, this.label, this.shape);
}

class FlowEdge {
  final String from, to;
  final String? label;
  final bool dotted, thick, arrow;
  FlowEdge(this.from, this.to, {this.label, this.dotted = false, this.thick = false, this.arrow = true});
}

class FlowGraph {
  final bool horizontal;
  final bool reversed;
  final Map<String, FlowNode> nodes = {};
  final List<FlowEdge> edges = [];
  FlowGraph(this.horizontal, this.reversed);

  bool get isEmpty => nodes.isEmpty;

  /// Returns null when [src] is not a flowchart we can draw.
  static FlowGraph? parse(String src) {
    final lines = src.replaceAll('\r', '').split('\n');
    var first = 0;
    while (first < lines.length && (lines[first].trim().isEmpty || lines[first].trim().startsWith('%%'))) {
      first++;
    }
    if (first >= lines.length) return null;
    final head = RegExp(r'^\s*(graph|flowchart)\s*(TD|TB|LR|RL|BT)?\s*;?\s*(.*)$', caseSensitive: false).firstMatch(lines[first]);
    if (head == null) return null;
    final dir = (head.group(2) ?? 'TD').toUpperCase();
    final g = FlowGraph(dir == 'LR' || dir == 'RL', dir == 'RL' || dir == 'BT');
    final body = [if ((head.group(3) ?? '').isNotEmpty) head.group(3)!, ...lines.skip(first + 1)];
    for (final rawLine in body) {
      for (final stmt in _splitStatements(rawLine)) {
        g._statement(stmt.trim());
      }
    }
    return g.isEmpty ? null : g;
  }

  static List<String> _splitStatements(String line) {
    final out = <String>[];
    final cur = StringBuffer();
    var depth = 0;
    var quote = false;
    for (final ch in line.split('')) {
      if (ch == '"') quote = !quote;
      if (!quote && '[({'.contains(ch)) depth++;
      if (!quote && '])}'.contains(ch)) depth--;
      if (ch == ';' && depth <= 0 && !quote) {
        out.add(cur.toString());
        cur.clear();
      } else {
        cur.write(ch);
      }
    }
    out.add(cur.toString());
    return out;
  }

  static final _skip = RegExp(r'^(%%|style\s|classDef\s|class\s|click\s|linkStyle\s|direction\s|end$|subgraph\b)');

  void _statement(String s) {
    if (s.isEmpty || _skip.hasMatch(s)) return;
    _pendingEdge = null;
    var i = 0;
    List<String>? prev;
    while (i < s.length) {
      // Node group: A & B
      final group = <String>[];
      while (true) {
        final n = _parseNode(s, i);
        if (n == null) break;
        group.add(n.$1);
        i = n.$2;
        final amp = RegExp(r'\s*&\s*').matchAsPrefix(s, i);
        if (amp == null) break;
        i = amp.end;
      }
      if (group.isEmpty) return;
      if (prev != null && _pendingEdge != null) {
        for (final a in prev) {
          for (final b in group) {
            edges.add(FlowEdge(a, b,
                label: _pendingEdge!.label,
                dotted: _pendingEdge!.dotted,
                thick: _pendingEdge!.thick,
                arrow: _pendingEdge!.arrow));
          }
        }
      }
      prev = group;
      _pendingEdge = null;
      final e = _parseEdge(s, i);
      if (e == null) return;
      _pendingEdge = e.$1;
      i = e.$2;
    }
  }

  FlowEdge? _pendingEdge;

  static final _id = RegExp(r'\s*([A-Za-z0-9_][\w.]*)');
  static final _shapes = <(RegExp, FlowShape)>[
    (RegExp(r'\(\(\s*([\s\S]*?)\s*\)\)'), FlowShape.circle),
    (RegExp(r'\(\[\s*([\s\S]*?)\s*\]\)'), FlowShape.stadium),
    (RegExp(r'\[\[\s*([\s\S]*?)\s*\]\]'), FlowShape.subroutine),
    (RegExp(r'\[\(\s*([\s\S]*?)\s*\)\]'), FlowShape.cylinder),
    (RegExp(r'\{\{\s*([\s\S]*?)\s*\}\}'), FlowShape.hexagon),
    (RegExp(r'\[[/\\]\s*([\s\S]*?)\s*[/\\]\]'), FlowShape.parallelogram),
    (RegExp(r'\[\s*([\s\S]*?)\s*\]'), FlowShape.rect),
    (RegExp(r'\(\s*([\s\S]*?)\s*\)'), FlowShape.round),
    (RegExp(r'\{\s*([\s\S]*?)\s*\}'), FlowShape.diamond),
    (RegExp(r'>\s*([\s\S]*?)\s*\]'), FlowShape.parallelogram),
  ];

  (String, int)? _parseNode(String s, int at) {
    final m = _id.matchAsPrefix(s, at);
    if (m == null) return null;
    final id = m.group(1)!;
    var i = m.end;
    for (final (re, shape) in _shapes) {
      final sm = re.matchAsPrefix(s, i);
      if (sm != null) {
        final label = _cleanLabel(sm.group(1)!);
        final existing = nodes[id];
        if (existing == null) {
          nodes[id] = FlowNode(id, label, shape);
        } else {
          existing
            ..label = label
            ..shape = shape;
        }
        i = sm.end;
        break;
      }
    }
    nodes.putIfAbsent(id, () => FlowNode(id, id, FlowShape.rect));
    final cls = RegExp(r':::[\w-]+').matchAsPrefix(s, i);
    if (cls != null) i = cls.end;
    return (id, i);
  }

  static String _cleanLabel(String l) {
    var s = l.trim();
    if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) s = s.substring(1, s.length - 1);
    s = s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    s = s.replaceAll(RegExp(r'</?[a-z]+[^>]*>', caseSensitive: false), '');
    s = s.replaceAll('**', '').replaceAll('`', '');
    s = s.replaceAll('#quot;', '"').replaceAll('&quot;', '"').replaceAll('&amp;', '&');
    return s;
  }

  static final _edgeTextMid = RegExp(r'\s*(--|==|-\.)\s*([^\-=.>][^>]*?)\s*(-->|==>|\.->|---|===|-\.-)\s*');
  static final _edgePlain = RegExp(r'\s*<?(-{2,}>?|={2,}>?|-\.+->?|~{3})(\s*\|([^|]*)\|)?\s*');

  (FlowEdge, int)? _parseEdge(String s, int at) {
    final mid = _edgeTextMid.matchAsPrefix(s, at);
    if (mid != null) {
      final op = mid.group(3)!;
      return (
        FlowEdge('', '',
            label: _cleanLabel(mid.group(2)!),
            dotted: op.contains('.'),
            thick: op.contains('='),
            arrow: op.endsWith('>')),
        mid.end
      );
    }
    final m = _edgePlain.matchAsPrefix(s, at);
    if (m == null) return null;
    final op = m.group(1)!;
    final label = m.group(3);
    return (
      FlowEdge('', '',
          label: label == null || label.trim().isEmpty ? null : _cleanLabel(label),
          dotted: op.contains('.'),
          thick: op.contains('='),
          arrow: op.endsWith('>')),
      m.end
    );
  }

  // ── Layout ──────────────────────────────────────────────────────────────

  Size layout(TextStyle style, {double maxLabelWidth = 150}) {
    for (final n in nodes.values) {
      final tp = TextPainter(
        text: TextSpan(text: n.label, style: style),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout(maxWidth: maxLabelWidth);
      var w = tp.width + 28, h = tp.height + 18;
      switch (n.shape) {
        case FlowShape.diamond:
          w = w * 1.45 + 8;
          h = h * 1.6 + 6;
        case FlowShape.circle:
          final d = math.max(w, h) + 6;
          w = d;
          h = d;
        case FlowShape.hexagon:
        case FlowShape.parallelogram:
          w += 24;
        case FlowShape.cylinder:
          h += 12;
        default:
          break;
      }
      n.size = Size(math.max(w, 56), math.max(h, 36));
    }

    // Break cycles: edges that close a DFS loop are ignored for layering.
    final adj = <String, List<String>>{for (final id in nodes.keys) id: []};
    for (final e in edges) {
      adj[e.from]?.add(e.to);
    }
    final back = <FlowEdge>{};
    final state = <String, int>{};
    void dfs(String v) {
      state[v] = 1;
      for (final e in edges.where((e) => e.from == v)) {
        final s = state[e.to] ?? 0;
        if (s == 1) {
          back.add(e);
        } else if (s == 0) {
          dfs(e.to);
        }
      }
      state[v] = 2;
    }

    for (final id in nodes.keys) {
      if ((state[id] ?? 0) == 0) dfs(id);
    }
    final dag = edges.where((e) => !back.contains(e) && e.from != e.to).toList();

    // Longest-path layering.
    for (final n in nodes.values) {
      n.layer = 0;
    }
    for (var pass = 0; pass < nodes.length; pass++) {
      var changed = false;
      for (final e in dag) {
        final a = nodes[e.from]!, b = nodes[e.to]!;
        if (b.layer < a.layer + 1) {
          b.layer = a.layer + 1;
          changed = true;
        }
      }
      if (!changed) break;
    }

    final layerCount = nodes.values.map((n) => n.layer).fold(0, math.max) + 1;
    final layers = List.generate(layerCount, (_) => <FlowNode>[]);
    var idx = 0;
    for (final n in nodes.values) {
      n.order = (idx++).toDouble();
      layers[n.layer].add(n);
    }

    // Barycentre ordering to reduce crossings.
    void sweep(bool down) {
      final range = down ? List.generate(layerCount, (i) => i) : List.generate(layerCount, (i) => layerCount - 1 - i);
      for (final l in range) {
        for (final n in layers[l]) {
          final nbrs = dag
              .where((e) => down ? e.to == n.id : e.from == n.id)
              .map((e) => nodes[down ? e.from : e.to]!)
              .toList();
          if (nbrs.isNotEmpty) n.order = nbrs.map((x) => x.order).reduce((a, b) => a + b) / nbrs.length;
        }
        layers[l].sort((a, b) => a.order.compareTo(b.order));
        for (var k = 0; k < layers[l].length; k++) {
          layers[l][k].order = k.toDouble();
        }
      }
    }

    for (var k = 0; k < 4; k++) {
      sweep(true);
      sweep(false);
    }

    // Coordinates: "main" axis = between layers, "cross" axis = within one.
    const layerGap = 56.0, nodeGap = 28.0, margin = 16.0;
    double mainSize(FlowNode n) => horizontal ? n.size.width : n.size.height;
    double crossSize(FlowNode n) => horizontal ? n.size.height : n.size.width;

    final layerMain = [for (final l in layers) l.isEmpty ? 0.0 : l.map(mainSize).reduce(math.max)];
    final layerCross = [
      for (final l in layers) l.isEmpty ? 0.0 : l.map(crossSize).reduce((a, b) => a + b) + nodeGap * (l.length - 1),
    ];
    final maxCross = layerCross.fold(0.0, math.max);
    final hasBack = back.isNotEmpty || edges.any((e) => e.from == e.to);
    final sideRoom = hasBack ? 40.0 : 0.0;

    var mainPos = margin;
    for (var l = 0; l < layerCount; l++) {
      var crossPos = margin + (maxCross - layerCross[l]) / 2;
      for (final n in layers[l]) {
        final c = crossPos + crossSize(n) / 2;
        final m = mainPos + layerMain[l] / 2;
        n.center = horizontal ? Offset(m, c) : Offset(c, m);
        crossPos += crossSize(n) + nodeGap;
      }
      mainPos += layerMain[l] + layerGap;
    }
    final totalMain = mainPos - layerGap + margin;
    final totalCross = maxCross + margin * 2 + sideRoom;

    if (reversed) {
      for (final n in nodes.values) {
        n.center = horizontal ? Offset(totalMain - n.center.dx, n.center.dy) : Offset(n.center.dx, totalMain - n.center.dy);
      }
    }
    _backEdges = back;
    return horizontal ? Size(totalMain, totalCross) : Size(totalCross, totalMain);
  }

  Set<FlowEdge> _backEdges = {};
}

class _DiagramPainter extends CustomPainter {
  final FlowGraph g;
  final TextStyle textStyle;
  final bool dark;
  final Color lineColor;

  _DiagramPainter(this.g, this.textStyle, this.dark, this.lineColor);

  Color _fill(FlowShape s) => switch (s) {
        FlowShape.diamond => const Color(0xFFF59E0B),
        FlowShape.circle || FlowShape.stadium => const Color(0xFF8B5CF6),
        FlowShape.cylinder || FlowShape.parallelogram => const Color(0xFF3B82F6),
        FlowShape.hexagon => const Color(0xFFEC4899),
        _ => AppTheme.primary,
      };

  @override
  void paint(Canvas canvas, Size size) {
    for (final e in g.edges) {
      _paintEdge(canvas, e, size);
    }
    for (final n in g.nodes.values) {
      _paintNode(canvas, n);
    }
  }

  Path _shapePath(FlowNode n) {
    final r = Rect.fromCenter(center: n.center, width: n.size.width, height: n.size.height);
    switch (n.shape) {
      case FlowShape.diamond:
        return Path()
          ..moveTo(r.center.dx, r.top)
          ..lineTo(r.right, r.center.dy)
          ..lineTo(r.center.dx, r.bottom)
          ..lineTo(r.left, r.center.dy)
          ..close();
      case FlowShape.circle:
        return Path()..addOval(r);
      case FlowShape.stadium:
        return Path()..addRRect(RRect.fromRectAndRadius(r, Radius.circular(r.height / 2)));
      case FlowShape.round:
        return Path()..addRRect(RRect.fromRectAndRadius(r, const Radius.circular(14)));
      case FlowShape.hexagon:
        const k = 14.0;
        return Path()
          ..moveTo(r.left + k, r.top)
          ..lineTo(r.right - k, r.top)
          ..lineTo(r.right, r.center.dy)
          ..lineTo(r.right - k, r.bottom)
          ..lineTo(r.left + k, r.bottom)
          ..lineTo(r.left, r.center.dy)
          ..close();
      case FlowShape.parallelogram:
        const k = 12.0;
        return Path()
          ..moveTo(r.left + k, r.top)
          ..lineTo(r.right, r.top)
          ..lineTo(r.right - k, r.bottom)
          ..lineTo(r.left, r.bottom)
          ..close();
      case FlowShape.cylinder:
        return Path()..addRRect(RRect.fromRectAndCorners(r, topLeft: const Radius.elliptical(40, 8), topRight: const Radius.elliptical(40, 8), bottomLeft: const Radius.elliptical(40, 8), bottomRight: const Radius.elliptical(40, 8)));
      default:
        return Path()..addRRect(RRect.fromRectAndRadius(r, const Radius.circular(8)));
    }
  }

  void _paintNode(Canvas canvas, FlowNode n) {
    final color = _fill(n.shape);
    final path = _shapePath(n);
    canvas.drawShadow(path, Colors.black.withOpacity(0.5), 2, false);
    canvas.drawPath(path, Paint()..color = dark ? Color.alphaBlend(color.withOpacity(0.22), const Color(0xFF111827)) : Color.alphaBlend(color.withOpacity(0.12), Colors.white));
    canvas.drawPath(path, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6);
    if (n.shape == FlowShape.subroutine) {
      final r = Rect.fromCenter(center: n.center, width: n.size.width, height: n.size.height);
      final p = Paint()
        ..color = color
        ..strokeWidth = 1.2;
      canvas.drawLine(Offset(r.left + 7, r.top), Offset(r.left + 7, r.bottom), p);
      canvas.drawLine(Offset(r.right - 7, r.top), Offset(r.right - 7, r.bottom), p);
    }
    final tp = TextPainter(
      text: TextSpan(text: n.label, style: textStyle),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: 150);
    tp.paint(canvas, n.center - Offset(tp.width / 2, tp.height / 2));
  }

  /// Point where the ray from the node centre towards [toward] leaves its shape.
  Offset _boundary(FlowNode n, Offset toward) {
    final d = toward - n.center;
    if (d.distance == 0) return n.center;
    final hw = n.size.width / 2, hh = n.size.height / 2;
    double t;
    if (n.shape == FlowShape.diamond) {
      t = 1 / (d.dx.abs() / hw + d.dy.abs() / hh);
    } else if (n.shape == FlowShape.circle) {
      t = hw / d.distance;
    } else {
      t = math.min(d.dx == 0 ? double.infinity : hw / d.dx.abs(), d.dy == 0 ? double.infinity : hh / d.dy.abs());
    }
    return n.center + d * t;
  }

  void _paintEdge(Canvas canvas, FlowEdge e, Size size) {
    final a = g.nodes[e.from], b = g.nodes[e.to];
    if (a == null || b == null) return;
    final paint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = e.thick ? 2.6 : 1.5;

    final path = Path();
    Offset end, ctrl2, mid;
    final isBack = g._backEdges.contains(e) || a == b;
    if (isBack) {
      // Loop around the outside so it never cuts through other nodes.
      final h = g.horizontal;
      final start = h ? Offset(a.center.dx, a.center.dy + a.size.height / 2) : Offset(a.center.dx + a.size.width / 2, a.center.dy);
      end = h ? Offset(b.center.dx, b.center.dy + b.size.height / 2) : Offset(b.center.dx + b.size.width / 2, b.center.dy);
      final bulge = 40.0 + (a == b ? 10 : 0);
      final c1 = h ? start + Offset(0, bulge) : start + Offset(bulge, 0);
      ctrl2 = h ? end + Offset(0, bulge) : end + Offset(bulge, 0);
      path
        ..moveTo(start.dx, start.dy)
        ..cubicTo(c1.dx, c1.dy, ctrl2.dx, ctrl2.dy, end.dx, end.dy);
      mid = (c1 + ctrl2) / 2;
    } else {
      final start = _boundary(a, b.center);
      end = _boundary(b, a.center);
      final d = end - start;
      final c1 = g.horizontal ? start + Offset(d.dx / 2, 0) : start + Offset(0, d.dy / 2);
      ctrl2 = g.horizontal ? end - Offset(d.dx / 2, 0) : end - Offset(0, d.dy / 2);
      path
        ..moveTo(start.dx, start.dy)
        ..cubicTo(c1.dx, c1.dy, ctrl2.dx, ctrl2.dy, end.dx, end.dy);
      mid = (start + c1 * 3 + ctrl2 * 3 + end) / 8;
    }

    if (e.dotted) {
      for (final metric in path.computeMetrics()) {
        var dist = 0.0;
        while (dist < metric.length) {
          canvas.drawPath(metric.extractPath(dist, math.min(dist + 5, metric.length)), paint);
          dist += 9;
        }
      }
    } else {
      canvas.drawPath(path, paint);
    }

    if (e.arrow) {
      var dir = end - ctrl2;
      if (dir.distance < 0.01) dir = end - mid;
      final u = dir / dir.distance;
      final perp = Offset(-u.dy, u.dx);
      const len = 9.0, half = 4.5;
      final head = Path()
        ..moveTo(end.dx, end.dy)
        ..lineTo((end - u * len + perp * half).dx, (end - u * len + perp * half).dy)
        ..lineTo((end - u * len - perp * half).dx, (end - u * len - perp * half).dy)
        ..close();
      canvas.drawPath(head, Paint()..color = lineColor);
    }

    final label = e.label;
    if (label != null && label.isNotEmpty) {
      final tp = TextPainter(
        text: TextSpan(text: label, style: textStyle.copyWith(fontSize: (textStyle.fontSize ?? 13) - 1.5)),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout(maxWidth: 120);
      final rect = Rect.fromCenter(center: mid, width: tp.width + 10, height: tp.height + 4);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(6)), Paint()..color = dark ? const Color(0xFF1F2937) : Colors.white);
      canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(6)),
          Paint()
            ..color = lineColor.withOpacity(0.4)
            ..style = PaintingStyle.stroke);
      tp.paint(canvas, mid - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(_DiagramPainter old) => old.g != g || old.dark != dark;
}

class _DiagramCanvas extends StatelessWidget {
  final FlowGraph graph;
  final Size size;
  final TextStyle style;
  final bool dark;
  final Color lineColor;
  const _DiagramCanvas(this.graph, this.size, this.style, this.dark, this.lineColor);

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
        size: size,
        child: CustomPaint(painter: _DiagramPainter(graph, style, dark, lineColor)),
      );
}

/// A flowchart inside a chat message. Scales down to fit narrow screens;
/// tap the expand button for a full-screen pan & zoom view.
class DiagramView extends StatelessWidget {
  final String source;
  final bool isDark;
  final Color textColor;

  const DiagramView({super.key, required this.source, required this.isDark, required this.textColor});

  @override
  Widget build(BuildContext context) {
    final border = isDark ? Colors.white.withOpacity(0.14) : Colors.black.withOpacity(0.10);
    final muted = isDark ? Colors.white60 : Colors.black54;
    final graph = FlowGraph.parse(source);

    if (graph == null) {
      // A Mermaid type we do not draw (sequence, gantt...): show the source neatly.
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF111827) : const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: border),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Text(source.trim(), style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: textColor)),
        ),
      );
    }

    // Inherit the app font: TextPainter has no ambient DefaultTextStyle.
    final style = DefaultTextStyle.of(context)
        .style
        .merge(TextStyle(color: textColor, fontSize: 13, height: 1.25, fontWeight: FontWeight.w500, decoration: TextDecoration.none));
    final size = graph.layout(style);
    final lineColor = isDark ? Colors.white70 : const Color(0xFF475569);
    final canvas = _DiagramCanvas(graph, size, style, isDark, lineColor);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withOpacity(0.03) : Colors.black.withOpacity(0.015),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
            child: Row(
              children: [
                const Icon(Icons.account_tree_outlined, size: 16, color: AppTheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('Diagram', style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w600)),
                ),
                IconButton(
                  tooltip: 'Open full screen (zoom & pan)',
                  icon: Icon(Icons.open_in_full_rounded, size: 17, color: muted),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _openFull(context, canvas, size),
                ),
              ],
            ),
          ),
          LayoutBuilder(builder: (context, c) {
            final avail = c.maxWidth.isFinite ? c.maxWidth - 8 : size.width;
            final scale = math.min(1.0, avail / size.width);
            // Below ~55% labels get unreadable: keep that size and scroll.
            final s = math.max(scale, 0.55);
            final child = SizedBox(
              width: size.width * s,
              height: size.height * s,
              child: FittedBox(fit: BoxFit.fill, child: canvas),
            );
            return Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: s > scale
                  ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: child)
                  : Center(child: child),
            );
          }),
        ],
      ),
    );
  }

  void _openFull(BuildContext context, Widget canvas, Size size) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: isDark ? const Color(0xFF0B1220) : Colors.white,
        child: SafeArea(
          child: Stack(
            children: [
              Positioned.fill(
                child: InteractiveViewer(
                  constrained: false,
                  boundaryMargin: const EdgeInsets.all(400),
                  minScale: 0.3,
                  maxScale: 4,
                  child: Padding(padding: const EdgeInsets.all(24), child: canvas),
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton.filled(
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
              Positioned(
                left: 16,
                bottom: 12,
                child: Text('Pinch or scroll to zoom · drag to move',
                    style: TextStyle(color: isDark ? Colors.white60 : Colors.black54, fontSize: 12)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
