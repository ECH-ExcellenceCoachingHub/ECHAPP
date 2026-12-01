import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:excellencecoachinghub/widgets/rich_content/chart_view.dart';
import 'package:excellencecoachinghub/widgets/rich_content/chem.dart';
import 'package:excellencecoachinghub/widgets/rich_content/content_blocks.dart';
import 'package:excellencecoachinghub/widgets/rich_content/diagram_view.dart';
import 'package:excellencecoachinghub/widgets/rich_content/expression.dart';
import 'package:excellencecoachinghub/widgets/rich_content/sheet_view.dart';
import 'package:excellencecoachinghub/widgets/rich_message_content.dart';

bool _parses(String tex) => Math.tex(tex).parseError == null;

Future<void> _render(WidgetTester tester, String data, {double width = 360, bool dark = false}) async {
  tester.view.physicalSize = Size(width + 40, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: SizedBox(
          width: width,
          child: RichMessageContent(data: data, textColor: dark ? Colors.white : Colors.black, isDark: dark),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  group('chemistry \\ce{}', () {
    final cases = {
      r'H2O': [r'\mathrm{H}_{2}\mathrm{O}'],
      r'2H2 + O2 -> 2H2O': [r'2\mathrm{H}_{2}', r'\rightarrow'],
      r'SO4^2-': [r'^{2-}'],
      r'Fe^{3+}': [r'^{3+}'],
      r'Fe3+': [r'\mathrm{Fe}^{3+}'],
      r'NO3-': [r'\mathrm{O}_{3}^{-}'],
      r'Na+(aq) + Cl-(aq) -> NaCl(s)': [r'\text{(aq)}', r'\text{(s)}'],
      r'N2 + 3H2 <=>[Fe][450 °C] 2NH3': [r'\xrightleftharpoons'],
      r'CaCO3 ->[heat] CaO + CO2 ^': [r'\xrightarrow{\text{heat}}', r'\uparrow'],
      r'CuSO4.5H2O': [r'\cdot'],
      r'Ag+ + Cl- -> AgCl v': [r'\downarrow'],
      r'Ca(OH)2': [r'(\mathrm{O}\mathrm{H})_{2}'],
      r'1/2O2': [r'\tfrac{1}{2}'],
    };
    cases.forEach((input, expected) {
      test(input, () {
        final out = chemToLatex(input);
        for (final e in expected) {
          expect(out, contains(e));
        }
        expect(_parses(out), isTrue, reason: out);
      });
    });

    test('bare \\ce in prose becomes inline maths; inside maths it is converted in place', () {
      final blocks = parseContentBlocks(r'Water is \ce{H2O} and \(\ce{CO2}\) too.');
      final text = (blocks.single as MarkdownBlock).text;
      expect(text, contains(r'\(\mathrm{H}_{2}\mathrm{O}\)'));
      expect(text, isNot(contains(r'\ce')));
      expect(convertChemInText(r'\pu{25 kJ/mol}'), contains(r'\mathrm{kJ/mol}'));
    });
  });

  group('expressions & sheets', () {
    test('formula engine', () {
      expect(Expression.evaluate('2+3*4^2'), 50.0);
      expect(Expression.evaluate('ROUND(10/3, 2)'), 3.33);
      expect(Expression.evaluate('IF(5>3, "yes", "no")'), 'yes');
      expect(Expression.evaluate('SQRT(16)+ABS(-2)'), 6.0);
      expect(() => Expression.evaluate('1/0'), throwsA(isA<ExprError>()));
      final f = Expression.compileFunction('y = 2x^2 + 3(x-1)')!;
      expect(f(2), 11.0);
      expect(Expression.compileFunction('log10(x)')!(100), closeTo(2, 1e-9));
      expect(Expression.compileFunction('sin(x)')!(0), 0.0);
    });

    test('sheet formulas follow Excel row numbering, detect cycles', () {
      final m = SheetModel([
        ['Item', 'Qty', 'Price', 'Total'],
        ['Pens', '3', '200', '=B2*C2'],
        ['Books', '2', '1,500', '=B3*C3'],
        ['Sum', '', '', '=SUM(D2:D3)'],
        ['Avg', '', '', '=AVERAGE(D2:D3)'],
        ['Loop', '', '', '=D7'],
        ['Loop', '', '', '=D6'],
      ]);
      expect(m.display(1, 3), '600');
      expect(m.display(2, 3), '3000');
      expect(m.display(3, 3), '3600');
      expect(m.display(4, 3), '1800');
      expect(m.display(5, 3), '#CIRC!');
      m.setRaw(1, 1, '10');
      expect(m.display(3, 3), '5000');
      expect(m.isModified, isTrue);
      m.reset();
      expect(m.display(3, 3), '3600');
    });
  });

  group('table detection', () {
    TableBlock table(String s) => parseContentBlocks(s).whereType<TableBlock>().single;

    test('pipe table with math containing |', () {
      final t = table('| x | \\(|x|\\) |\n|---|---|\n| -2 | 2 |');
      expect(t.header, ['x', r'\(|x|\)']);
      expect(t.rows.single, ['-2', '2']);
    });

    test('pipe rows without separator', () {
      final t = table('| Name | Age |\n| Ann | 12 |\n| Bob | 13 |');
      expect(t.header, ['Name', 'Age']);
      expect(t.rows.length, 2);
    });

    test('space-aligned table', () {
      final t = table('Element    Symbol   Mass\nHydrogen   H        1.008\nOxygen     O        16.00\nCarbon     C        12.01');
      expect(t.header, ['Element', 'Symbol', 'Mass']);
      expect(t.rows.length, 3);
    });

    test('tab-separated table', () {
      final t = table('Planet\tMoons\nEarth\t1\nMars\t2');
      expect(t.rows.length, 2);
    });

    test('ASCII box table', () {
      final t = table('+------+-----+\n| Name | Age |\n+======+=====+\n| Ann  | 12  |\n+------+-----+');
      expect(t.header, ['Name', 'Age']);
      expect(t.rows.single, ['Ann', '12']);
    });

    test('Unicode box table', () {
      final t = table('┌──────┬─────┐\n│ Name │ Age │\n├──────┼─────┤\n│ Ann  │ 12  │\n└──────┴─────┘');
      expect(t.rows.single, ['Ann', '12']);
    });

    test('HTML table', () {
      final t = table('<table><tr><th>A</th><th>B</th></tr><tr><td><b>1</b></td><td>2</td></tr></table>');
      expect(t.header, ['A', 'B']);
      expect(t.rows.single, ['**1**', '2']);
    });

    test('aligned table inside a plain code fence', () {
      final t = table('```\nName   Score\nAnn    90\nBob    85\n```');
      expect(t.rows.length, 2);
    });

    test('prose with double spaces and display maths are NOT tables', () {
      expect(parseContentBlocks('This is a sentence.  It has two spaces.  And a third one here.\nShort line.').whereType<TableBlock>(), isEmpty);
      expect(parseContentBlocks('\\[\n\\begin{aligned} x  &= 2 \\\\\n y  &= 3 \\\\\n z  &= 4 \\end{aligned}\n\\]').whereType<TableBlock>(), isEmpty);
      expect(parseContentBlocks('Text with |x| here\n---\nmore').whereType<TableBlock>(), isEmpty);
    });

    test('CSV / sheet fences', () {
      final s = parseContentBlocks('```csv\nName,"City, Country",Score\nAnn,"Kigali, Rwanda",90\n```').single as SheetBlock;
      expect(s.grid[1], ['Ann', 'Kigali, Rwanda', '90']);
      final s2 = parseContentBlocks('```sheet\n| A | B |\n|---|---|\n| 1 | =A2*2 |\n```').single as SheetBlock;
      expect(s2.grid[1], ['1', '=A2*2']);
    });
  });

  group('charts & diagrams', () {
    test('chart spec shapes', () {
      expect(ChartData.fromSpec({'type': 'bar', 'labels': ['a', 'b'], 'series': [{'name': 'x', 'data': [1, 2]}]})!.categories, ['a', 'b']);
      expect(ChartData.fromSpec({'type': 'bar', 'data': {'labels': ['a'], 'datasets': [{'label': 'x', 'data': [3]}]}})!.series.single.points.single.dy, 3);
      expect(ChartData.fromSpec({'type': 'pie', 'data': {'Red': 3, 'Blue': 5}})!.categories, ['Red', 'Blue']);
      expect(ChartData.fromSpec({'type': 'bar', 'data': [{'label': 'Mon', 'value': 4}]})!.categories, ['Mon']);
      expect(ChartData.fromSpec({'type': 'scatter', 'data': [[1, 2], [3, 4]]})!.series.single.points.length, 2);
      final fn = ChartData.fromSpec({'type': 'function', 'functions': ['tan(x)'], 'xMin': -3, 'xMax': 3})!;
      expect(fn.yMax! < 100, isTrue, reason: 'asymptotes are clipped');
    });

    test('chart fences: json, lenient json, plot lines, mermaid pie', () {
      expect(parseContentBlocks("```chart\n{type: 'line', labels: ['a','b',], series: [{data: [1,2]}],}\n```").single, isA<ChartBlock>());
      final plot = parseContentBlocks('```plot\ny = x^2\nsin(x)\nx: -5..5\n```').single as ChartBlock;
      expect(plot.spec['functions'], ['y = x^2', 'sin(x)']);
      expect(plot.spec['xMin'], -5);
      final pie = parseContentBlocks('```mermaid\npie title Pets\n "Dogs" : 386\n "Cats" : 85\n```').single as ChartBlock;
      expect(pie.spec['type'], 'pie');
    });

    test('mermaid flowchart parsing', () {
      final g = FlowGraph.parse('flowchart TD\n  A[Start] --> B{Is it hot?}\n  B -->|Yes| C(Drink water)\n  B -- No --> D((End))\n  C -.-> D\n  A & C --> E[[Log]]; E ==> A')!;
      expect(g.nodes.keys, containsAll(['A', 'B', 'C', 'D', 'E']));
      expect(g.nodes['B']!.label, 'Is it hot?');
      expect(g.edges.where((e) => e.label == 'Yes'), hasLength(1));
      expect(g.edges.where((e) => e.label == 'No'), hasLength(1));
      expect(g.edges.where((e) => e.dotted), hasLength(1));
      expect(g.edges.where((e) => e.to == 'E'), hasLength(2));
      final size = g.layout(const TextStyle(fontSize: 13));
      expect(size.width, greaterThan(0));
    });
  });

  group('rendering on phone and desktop, light and dark', () {
    const everything = r'''
## Chemistry
Burning methane: \ce{CH4 + 2O2 -> CO2 + 2H2O}. Haber: \ce{N2 + 3H2 <=>[Fe] 2NH3}.

| Ion | Charge |
|---|---|
| \ce{SO4^2-} | \(-2\) |
| \ce{Fe^3+} | \(+3\) |

Element    Symbol   Mass
Hydrogen   H        1.008
Oxygen     O        16.00

<table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr></table>

```sheet
Item,Qty,Price,Total
Pens,3,200,=B2*C2
Books,2,1500,=B3*C3
Total,,,=SUM(D2:D3)
```

```chart
{"type":"bar","title":"Scores","labels":["Mon","Tue","Wed"],"series":[{"name":"A","data":[3,5,2]},{"name":"B","data":[4,1,6]}]}
```

```chart
{"type":"pie","data":{"Water":71,"Land":29}}
```

```plot
y = x^2 - 2
tan(x)
x: -4..4
```

```mermaid
graph LR
  A[Input] --> B{Valid?}
  B -->|yes| C[Save]
  B -->|no| A
```
''';

    for (final width in [300.0, 900.0]) {
      for (final dark in [false, true]) {
        testWidgets('width $width dark $dark', (tester) async {
          await _render(tester, everything, width: width, dark: dark);
          expect(tester.takeException(), isNull);
          expect(find.byType(SheetView), findsNWidgets(4));
          expect(find.byType(BarChart), findsOneWidget);
          expect(find.byType(PieChart), findsOneWidget);
          expect(find.byType(LineChart), findsOneWidget);
          expect(find.byType(DiagramView), findsOneWidget);
          expect(find.text('3600'), findsOneWidget, reason: 'sheet formula computed');
          expect(find.textContaining(r'\ce', findRichText: true), findsNothing);
          // Every formula parsed (no monospace fallback text).
          for (final m in tester.widgetList<Math>(find.byType(Math))) {
            expect(m.parseError, isNull, reason: '${m.parseError}');
          }
        });
      }
    }

    testWidgets('sheet: sort, expand, open editor, edit formula', (tester) async {
      await _render(tester, '```sheet\nName,Score\nAnn,70\nBob,95\nCy,80\nTotal,=SUM(B2:B4)\n```', width: 360);
      expect(find.text('245'), findsOneWidget);
      // Sort by Score (tap header).
      await tester.tap(find.text('Score'));
      await tester.pumpAndSettle();
      final ann = tester.getTopLeft(find.text('Ann')).dy;
      final bob = tester.getTopLeft(find.text('Bob')).dy;
      expect(ann < bob, isTrue);
      // Open editor, select B2, change it.
      await tester.tap(find.byTooltip('Open as spreadsheet'));
      await tester.pumpAndSettle();
      expect(find.text('Spreadsheet'), findsOneWidget);
      await tester.tap(find.text('70').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '100');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('275'), findsWidgets);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('275'), findsOneWidget, reason: 'edits flow back to the chat view');
      expect(tester.takeException(), isNull);
    });
  });
}
