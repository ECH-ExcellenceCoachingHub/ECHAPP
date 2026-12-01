import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:excellencecoachinghub/config/app_theme.dart';
import 'expression.dart';

/// Series colours, readable on both the light and dark chat bubbles.
const chartPalette = <Color>[
  Color(0xFF10B981), // emerald (brand)
  Color(0xFF3B82F6), // blue
  Color(0xFFF59E0B), // amber
  Color(0xFFEC4899), // pink
  Color(0xFF8B5CF6), // violet
  Color(0xFF06B6D4), // cyan
  Color(0xFFF97316), // orange
  Color(0xFFEF4444), // red
];

class ChartSeries {
  final String name;
  final List<Offset> points; // x = category index for category charts
  ChartSeries(this.name, this.points);
}

/// Normalised chart description built from whatever shape the AI wrote.
class ChartData {
  String type; // bar | line | area | pie | scatter | function
  String? title, xLabel, yLabel;
  List<String>? categories;
  final List<ChartSeries> series = [];
  double? xMin, xMax, yMin, yMax;

  ChartData(this.type);

  bool get isCategory => categories != null;

  static ChartData? fromSpec(Map<String, dynamic> spec) {
    try {
      return _parse(spec);
    } catch (_) {
      return null;
    }
  }

  static double? _num(Object? v) {
    if (v is num) return v.toDouble();
    if (v is String) return Expression.parseNumber(v);
    return null;
  }

  static String? _str(Object? v) => v?.toString();

  static ChartData? _parse(Map<String, dynamic> spec) {
    var type = (_str(spec['type']) ?? _str(spec['kind']) ?? 'bar').toLowerCase();
    type = switch (type) {
      'column' || 'bars' || 'histogram' || 'horizontalbar' => 'bar',
      'lines' || 'linechart' || 'spline' => 'line',
      'doughnut' || 'donut' || 'piechart' => 'pie',
      'points' || 'xy' => 'scatter',
      'functions' || 'plot' || 'graph' => 'function',
      _ => type,
    };
    final d = ChartData(type)
      ..title = _str(spec['title'])
      ..xLabel = _str(spec['xLabel'] ?? spec['xlabel'] ?? spec['x_label'] ?? _axisTitle(spec['xAxis']))
      ..yLabel = _str(spec['yLabel'] ?? spec['ylabel'] ?? spec['y_label'] ?? _axisTitle(spec['yAxis']))
      ..xMin = _num(spec['xMin'] ?? spec['xmin'])
      ..xMax = _num(spec['xMax'] ?? spec['xmax'])
      ..yMin = _num(spec['yMin'] ?? spec['ymin'])
      ..yMax = _num(spec['yMax'] ?? spec['ymax']);

    // Function plots.
    final fns = spec['functions'] ?? spec['function'] ?? spec['expressions'] ?? spec['expression'];
    if (type == 'function' || fns != null) {
      d.type = 'function';
      final list = fns is List ? fns.map((e) => e is Map ? (e['expr'] ?? e['fn'] ?? e['y']).toString() : e.toString()).toList() : [fns.toString()];
      final range = spec['range'] ?? spec['domain'];
      if (range is List && range.length == 2) {
        d.xMin ??= _num(range[0]);
        d.xMax ??= _num(range[1]);
      }
      d._sampleFunctions(list);
      return d.series.isEmpty ? null : d;
    }

    // Chart.js style: data: {labels, datasets:[{label,data}]}
    var data = spec['data'];
    var labels = spec['labels'] ?? spec['categories'] ?? spec['x'];
    var series = spec['series'] ?? spec['datasets'];
    if (data is Map && (data.containsKey('datasets') || data.containsKey('labels'))) {
      labels ??= data['labels'];
      series ??= data['datasets'];
      data = null;
    }

    // data as {"A": 3, "B": 5}
    if (data is Map) {
      labels = data.keys.map((k) => k.toString()).toList();
      series = [
        {'name': spec['name'] ?? '', 'data': data.values.toList()},
      ];
      data = null;
    }

    // data as [{"label":"A","value":3}] or [["A",3]] or [[x,y]] or [1,2,3]
    if (data is List && series == null) {
      if (data.isNotEmpty && data.first is Map) {
        final first = data.first as Map;
        final labelKey = ['label', 'name', 'category', 'x'].firstWhere(first.containsKey, orElse: () => '');
        final valueKeys = first.keys.where((k) => k != labelKey && _num(first[k]) != null).toList();
        final xNumeric = labelKey == 'x' && data.every((e) => _num((e as Map)['x']) != null);
        if (xNumeric && (type == 'scatter' || type == 'line')) {
          series = [
            for (final vk in valueKeys) {'name': vk == 'y' ? '' : vk, 'data': data.map((e) => [(e as Map)['x'], e[vk]]).toList()},
          ];
        } else {
          labels = data.map((e) => (e as Map)[labelKey]?.toString() ?? '').toList();
          series = [
            for (final vk in valueKeys) {'name': vk == 'value' || vk == 'y' ? '' : vk.toString(), 'data': data.map((e) => (e as Map)[vk]).toList()},
          ];
        }
      } else if (data.isNotEmpty && data.first is List && (data.first as List).length >= 2) {
        final pairs = data.cast<List>();
        if (_num(pairs.first[0]) == null) {
          labels = pairs.map((p) => p[0].toString()).toList();
          series = [
            {'name': '', 'data': pairs.map((p) => p[1]).toList()},
          ];
        } else {
          series = [
            {'name': '', 'data': pairs},
          ];
        }
      } else {
        series = [
          {'name': '', 'data': data},
        ];
      }
    }

    // x / y arrays
    if (series == null && spec['y'] is List) {
      series = [
        {'name': '', 'data': spec['y']},
      ];
    }
    if (series is Map) series = [series];
    if (series is! List || series.isEmpty) return null;

    final labelList = labels is List ? labels.map((e) => e.toString()).toList() : null;
    final numericX = labelList != null && labelList.every((l) => Expression.parseNumber(l) != null) && (type == 'line' || type == 'scatter');

    for (var i = 0; i < series.length; i++) {
      final s = series[i];
      final name = s is Map ? (s['name'] ?? s['label'] ?? '').toString() : '';
      final values = s is Map ? (s['data'] ?? s['values'] ?? s['y']) : s;
      if (values is! List) continue;
      final pts = <Offset>[];
      for (var k = 0; k < values.length; k++) {
        final v = values[k];
        if (v is List && v.length >= 2) {
          final x = _num(v[0]), y = _num(v[1]);
          if (x != null && y != null) pts.add(Offset(x, y));
        } else if (v is Map && v.containsKey('x')) {
          final x = _num(v['x']), y = _num(v['y']);
          if (x != null && y != null) pts.add(Offset(x, y));
        } else {
          final y = _num(v);
          if (y == null) continue;
          final x = numericX && k < labelList.length ? Expression.parseNumber(labelList[k])! : k.toDouble();
          pts.add(Offset(x, y));
        }
      }
      if (pts.isNotEmpty) d.series.add(ChartSeries(name, pts));
    }
    if (d.series.isEmpty) return null;

    final pairData = series.any((s) {
      final v = s is Map ? s['data'] : s;
      return v is List && v.isNotEmpty && (v.first is List || v.first is Map);
    });
    if (!numericX && !pairData) {
      final n = d.series.map((s) => s.points.length).reduce(math.max);
      d.categories = [
        for (var k = 0; k < n; k++) labelList != null && k < labelList.length ? labelList[k] : '${k + 1}',
      ];
    } else if (d.type == 'bar') {
      // Bars need categories: use the x values as labels.
      final xs = d.series.first.points.map((p) => p.dx).toList();
      d.categories = xs.map(Expression.display).toList();
      for (var i = 0; i < d.series.length; i++) {
        final s = d.series[i];
        d.series[i] = ChartSeries(s.name, [for (var k = 0; k < s.points.length; k++) Offset(k.toDouble(), s.points[k].dy)]);
      }
    }
    return d;
  }

  static String? _axisTitle(Object? axis) {
    if (axis is String) return axis;
    if (axis is Map) return _str(axis['title'] ?? axis['label'] ?? axis['name']);
    return null;
  }

  void _sampleFunctions(List<String> exprs) {
    final lo = xMin ?? -10, hi = xMax ?? 10;
    xMin = math.min(lo, hi);
    xMax = math.max(lo, hi);
    const samples = 240;
    final allY = <double>[];
    for (final raw in exprs) {
      final f = Expression.compileFunction(raw);
      if (f == null) continue;
      final pts = <Offset>[];
      for (var i = 0; i <= samples; i++) {
        final x = xMin! + (xMax! - xMin!) * i / samples;
        final y = f(x);
        pts.add(Offset(x, y));
        if (y.isFinite) allY.add(y);
      }
      series.add(ChartSeries(raw.replaceFirst(RegExp(r'^\s*(y|f\(x\))\s*=\s*'), ''), pts));
    }
    if (allY.isEmpty) return;
    // Clip asymptotes (tan, 1/x) using the 5th–95th percentile range.
    allY.sort();
    double pct(double p) => allY[((allY.length - 1) * p).round()];
    var low = pct(0.03), high = pct(0.97);
    if (high - low < 1e-9) {
      low -= 1;
      high += 1;
    }
    final core = high - low;
    // Use the full range unless outliers (asymptotes) stretch it far beyond
    // the bulk of the curve.
    final bottom = allY.first < low - core ? low : allY.first;
    final top = allY.last > high + core ? high : allY.last;
    final pad = math.max((top - bottom) * 0.1, 0.5);
    yMin ??= bottom - pad;
    yMax ??= top + pad;
  }
}

/// Renders a chart spec inside a chat message.
class ChartView extends StatelessWidget {
  final Map<String, dynamic> spec;
  final bool isDark;
  final Color textColor;

  const ChartView({super.key, required this.spec, required this.isDark, required this.textColor});

  @override
  Widget build(BuildContext context) {
    final data = ChartData.fromSpec(spec);
    final border = isDark ? Colors.white.withOpacity(0.14) : Colors.black.withOpacity(0.10);
    final muted = isDark ? Colors.white60 : Colors.black54;
    if (data == null) {
      return Text('Chart could not be drawn from this data.', style: TextStyle(color: muted, fontStyle: FontStyle.italic));
    }

    final showLegend = data.type == 'pie' || data.series.length > 1 || (data.type == 'function');

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withOpacity(0.03) : Colors.black.withOpacity(0.015),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(_icon(data.type), size: 16, color: AppTheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  data.title ?? _defaultTitle(data.type),
                  style: TextStyle(color: textColor, fontWeight: FontWeight.w700, fontSize: 14),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(builder: (context, c) {
            final w = c.maxWidth.isFinite ? c.maxWidth : 320.0;
            final h = data.type == 'pie' ? math.min(w * 0.75, 240.0).clamp(170.0, 240.0) : (w * 0.62).clamp(190.0, 320.0);
            return SizedBox(height: h, child: _chart(data, muted, border));
          }),
          if (data.xLabel != null && data.type != 'pie')
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(data.xLabel!, textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 11.5)),
            ),
          if (showLegend) ...[
            const SizedBox(height: 8),
            _legend(data, muted),
          ],
        ],
      ),
    );
  }

  static IconData _icon(String t) => switch (t) {
        'pie' => Icons.pie_chart_outline_rounded,
        'line' || 'area' => Icons.show_chart_rounded,
        'scatter' => Icons.scatter_plot_outlined,
        'function' => Icons.functions_rounded,
        _ => Icons.bar_chart_rounded,
      };

  static String _defaultTitle(String t) => switch (t) {
        'pie' => 'Pie chart',
        'line' || 'area' => 'Line chart',
        'scatter' => 'Scatter plot',
        'function' => 'Graph',
        _ => 'Bar chart',
      };

  Widget _legend(ChartData d, Color muted) {
    final items = <(Color, String)>[];
    if (d.type == 'pie') {
      final s = d.series.first;
      final total = s.points.fold<double>(0, (a, p) => a + p.dy.abs());
      for (var i = 0; i < s.points.length; i++) {
        final label = d.categories != null && i < d.categories!.length ? d.categories![i] : '${i + 1}';
        final v = s.points[i].dy;
        final pct = total == 0 ? 0 : v.abs() / total * 100;
        items.add((chartPalette[i % chartPalette.length], '$label — ${Expression.display(v)} (${pct.toStringAsFixed(pct < 10 ? 1 : 0)}%)'));
      }
    } else {
      for (var i = 0; i < d.series.length; i++) {
        final n = d.series[i].name;
        items.add((chartPalette[i % chartPalette.length], d.type == 'function' ? 'y = $n' : (n.isEmpty ? 'Series ${i + 1}' : n)));
      }
    }
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      children: [
        for (final (color, label) in items)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
              const SizedBox(width: 6),
              Flexible(child: Text(label, style: TextStyle(color: textColor, fontSize: 12))),
            ],
          ),
      ],
    );
  }

  Widget _chart(ChartData d, Color muted, Color border) {
    final axisStyle = TextStyle(color: muted, fontSize: 10.5);
    final grid = FlGridData(
      show: true,
      drawVerticalLine: d.type == 'function' || d.type == 'scatter',
      getDrawingHorizontalLine: (_) => FlLine(color: border, strokeWidth: 1),
      getDrawingVerticalLine: (_) => FlLine(color: border, strokeWidth: 1),
    );

    Widget yTitle(double v, TitleMeta meta) =>
        SideTitleWidget(meta: meta, child: Text(_compact(v), style: axisStyle));

    Widget xTitle(double v, TitleMeta meta) {
      if (d.isCategory) {
        final i = v.round();
        if ((v - i).abs() > 0.01 || i < 0 || i >= d.categories!.length) return const SizedBox();
        final n = d.categories!.length;
        final step = n <= 6 ? 1 : (n / 6).ceil();
        if (i % step != 0) return const SizedBox();
        var label = d.categories![i];
        if (label.length > 10) label = '${label.substring(0, 9)}…';
        return SideTitleWidget(meta: meta, child: Text(label, style: axisStyle));
      }
      return SideTitleWidget(meta: meta, child: Text(_compact(v), style: axisStyle));
    }

    final titles = FlTitlesData(
      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
      leftTitles: AxisTitles(
        axisNameWidget: d.yLabel == null ? null : Text(d.yLabel!, style: axisStyle),
        axisNameSize: d.yLabel == null ? 0 : 18,
        // No labels at the raw min/max: they collide with the regular ticks
        // ("80" over "80") or show odd values like 16.1.
        sideTitles: SideTitles(showTitles: true, reservedSize: 40, getTitlesWidget: yTitle, minIncluded: false, maxIncluded: false),
      ),
      bottomTitles: AxisTitles(
        sideTitles: SideTitles(
          showTitles: true,
          reservedSize: 26,
          interval: d.isCategory ? 1 : _niceInterval(d),
          minIncluded: d.isCategory,
          maxIncluded: d.isCategory,
          getTitlesWidget: xTitle,
        ),
      ),
    );
    final borderData = FlBorderData(show: true, border: Border(left: BorderSide(color: border), bottom: BorderSide(color: border)));

    switch (d.type) {
      case 'pie':
        final s = d.series.first;
        final total = s.points.fold<double>(0, (a, p) => a + p.dy.abs());
        return PieChart(
          PieChartData(
            sectionsSpace: 2,
            centerSpaceRadius: spec['type'].toString().contains('nut') ? 40 : 0,
            sections: [
              for (var i = 0; i < s.points.length; i++)
                PieChartSectionData(
                  value: s.points[i].dy.abs(),
                  color: chartPalette[i % chartPalette.length],
                  radius: 90,
                  title: total == 0 || s.points[i].dy.abs() / total < 0.06 ? '' : '${(s.points[i].dy.abs() / total * 100).round()}%',
                  titleStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
                ),
            ],
          ),
        );

      case 'bar':
        final n = d.categories!.length;
        final groups = d.series.length;
        final rodWidth = (220 / (n * groups)).clamp(4.0, 22.0);
        return BarChart(
          BarChartData(
            gridData: grid,
            titlesData: titles,
            borderData: borderData,
            minY: d.yMin ?? math.min(0, _minY(d)),
            maxY: d.yMax,
            alignment: BarChartAlignment.spaceAround,
            barTouchData: BarTouchData(
              touchTooltipData: BarTouchTooltipData(
                getTooltipColor: (_) => isDark ? const Color(0xFF1F2937) : Colors.white,
                getTooltipItem: (group, gi, rod, ri) => BarTooltipItem(
                  '${d.categories![group.x]}\n${Expression.display(rod.toY)}',
                  TextStyle(color: textColor, fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            barGroups: [
              for (var k = 0; k < n; k++)
                BarChartGroupData(
                  x: k,
                  barsSpace: 3,
                  barRods: [
                    for (var g = 0; g < groups; g++)
                      if (k < d.series[g].points.length)
                        BarChartRodData(
                          toY: d.series[g].points[k].dy,
                          color: chartPalette[g % chartPalette.length],
                          width: rodWidth,
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                        ),
                  ],
                ),
            ],
          ),
        );

      case 'scatter':
        return ScatterChart(
          ScatterChartData(
            gridData: grid,
            titlesData: titles,
            borderData: borderData,
            minX: d.xMin,
            maxX: d.xMax,
            minY: d.yMin,
            maxY: d.yMax,
            scatterSpots: [
              for (var g = 0; g < d.series.length; g++)
                for (final p in d.series[g].points)
                  ScatterSpot(p.dx, p.dy, dotPainter: FlDotCirclePainter(radius: 5, color: chartPalette[g % chartPalette.length])),
            ],
          ),
        );

      default: // line, area, function
        final isFn = d.type == 'function';
        final bars = <LineChartBarData>[];
        for (var g = 0; g < d.series.length; g++) {
          final color = chartPalette[g % chartPalette.length];
          for (final seg in _segments(d.series[g].points, d)) {
            bars.add(LineChartBarData(
              spots: [for (final p in seg) FlSpot(p.dx, p.dy)],
              isCurved: !isFn && seg.length > 2,
              preventCurveOverShooting: true,
              color: color,
              barWidth: isFn ? 2.5 : 3,
              dotData: FlDotData(show: !isFn && seg.length <= 24),
              belowBarData: BarAreaData(show: d.type == 'area', color: color.withOpacity(0.18)),
            ));
          }
        }
        return LineChart(
          LineChartData(
            gridData: grid,
            titlesData: titles,
            borderData: borderData,
            minX: d.isCategory ? 0 : d.xMin,
            maxX: d.isCategory ? (d.categories!.length - 1).toDouble() : d.xMax,
            minY: d.yMin,
            maxY: d.yMax,
            clipData: const FlClipData.all(),
            extraLinesData: isFn
                ? ExtraLinesData(
                    horizontalLines: [HorizontalLine(y: 0, color: muted.withOpacity(0.7), strokeWidth: 1.2)],
                    verticalLines: [VerticalLine(x: 0, color: muted.withOpacity(0.7), strokeWidth: 1.2)],
                  )
                : null,
            lineTouchData: LineTouchData(
              touchTooltipData: LineTouchTooltipData(
                getTooltipColor: (_) => isDark ? const Color(0xFF1F2937) : Colors.white,
                getTooltipItems: (spots) => [
                  for (final s in spots)
                    LineTooltipItem(
                      d.isCategory
                          ? '${d.categories![s.x.round().clamp(0, d.categories!.length - 1)]}: ${Expression.display(s.y)}'
                          : '(${_fmt(s.x)}, ${_fmt(s.y)})',
                      TextStyle(color: s.bar.color ?? textColor, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                ],
              ),
            ),
            lineBarsData: bars,
          ),
        );
    }
  }

  /// Splits a function curve at gaps and asymptotes so no vertical line is
  /// drawn across e.g. tan(x) = ±∞.
  static List<List<Offset>> _segments(List<Offset> pts, ChartData d) {
    final out = <List<Offset>>[];
    var cur = <Offset>[];
    final span = (d.yMax ?? 1) - (d.yMin ?? 0);
    for (final p in pts) {
      final ok = p.dy.isFinite;
      final jump = cur.isNotEmpty && ok && span > 0 && (p.dy - cur.last.dy).abs() > span * 1.5;
      if (!ok || jump) {
        if (cur.length > 1) out.add(cur);
        cur = ok ? [p] : [];
      } else {
        cur.add(p);
      }
    }
    if (cur.length > 1 || (cur.length == 1 && out.isEmpty)) out.add(cur);
    return out;
  }

  /// About 6 round-numbered ticks (1, 2, 5 × 10^n) across a numeric x axis.
  static double? _niceInterval(ChartData d) {
    final xs = d.series.expand((s) => s.points).map((p) => p.dx);
    if (xs.isEmpty) return null;
    final lo = d.xMin ?? xs.reduce(math.min), hi = d.xMax ?? xs.reduce(math.max);
    final span = hi - lo;
    if (span <= 0) return null;
    final raw = span / 6;
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final n = raw / mag;
    return (n < 1.5 ? 1 : n < 3.5 ? 2 : n < 7.5 ? 5 : 10) * mag;
  }

  static double _minY(ChartData d) => d.series.expand((s) => s.points).map((p) => p.dy).fold(double.infinity, math.min);

  static String _fmt(double v) => v.abs() >= 1000 || v == v.roundToDouble() ? _compact(v) : v.toStringAsFixed(2);

  static String _compact(double v) {
    final a = v.abs();
    String trim(double x) => x == x.roundToDouble() ? x.toInt().toString() : x.toStringAsFixed(1);
    if (a >= 1e9) return '${trim(v / 1e9)}B';
    if (a >= 1e6) return '${trim(v / 1e6)}M';
    if (a >= 1e3) return '${trim(v / 1e3)}k';
    if (a == 0) return '0';
    if (a < 0.01) return v.toStringAsExponential(0);
    return a < 10 && v != v.roundToDouble() ? v.toStringAsFixed(a < 1 ? 2 : 1) : trim(v);
  }
}
