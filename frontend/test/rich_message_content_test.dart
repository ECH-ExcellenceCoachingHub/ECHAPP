import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:excellencecoachinghub/widgets/rich_message_content.dart';

const _reply = r'''
### The "hardest" concept in complex numbers – **the imaginary unit *i***

When we first meet complex numbers, the idea that a number can satisfy \(x^{2} + 1 = 0\) is what throws most people off.

---

## 1. Why we need *i*

In the real number system \(\mathbb{R}\) every non-zero number has a real square root. Yet the equation

\[
x^{2} + 1 = 0 \quad \Longleftrightarrow \quad x^{2} = -1
\]

has none. Also $$i^2 = -1$$ and inline $a + bi$. A book costs $5 and a pen $10.

| Power | Value | Note |
|:--|:-:|--:|
| \(i^1\) | \(i\) | start |
| \(i^2\) | \(-1\) | definition |

```python
z = 3 + 4j  # \(not math\)
```

- item with `code $x$`
1. first
''';

void main() {
  test('extractMath pulls formulas out and leaves code and prices alone', () {
    final r = extractMath(_reply);
    expect(r.formulas, contains(r'x^{2} + 1 = 0'));
    expect(r.formulas, contains(r'\mathbb{R}'));
    expect(r.formulas, contains(r'i^2 = -1'));
    expect(r.formulas, contains(r'a + bi'));
    expect(r.formulas.any((f) => f.contains(r'\Longleftrightarrow')), isTrue);
    expect(r.formulas.any((f) => f.contains('not math')), isFalse);
    expect(r.formulas.any((f) => f.contains('5 and')), isFalse);
    expect(r.text, contains(r'code $x$'));
  });

  test('speakableText reads words, not symbols', () {
    final s = speakableText(_reply);
    expect(s, isNot(contains('###')));
    expect(s, isNot(contains(r'\(')));
    expect(s, isNot(contains('**')));
    expect(s, contains('if and only if'));
    expect(s, contains('squared'));
  });

  testWidgets('renders markdown, tables and math without errors', (tester) async {
    for (final dark in [false, true]) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 360,
              child: RichMessageContent(data: _reply, textColor: Colors.black, isDark: dark),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(Math), findsWidgets);
      expect(find.byType(Table), findsOneWidget);
      expect(find.textContaining('###', findRichText: true), findsNothing);
      // Only the code block keeps its literal \( ... \).
      expect(find.textContaining(r'\(', findRichText: true), findsOneWidget);
      expect(find.textContaining('not math', findRichText: true), findsOneWidget);
    }
  });
}
