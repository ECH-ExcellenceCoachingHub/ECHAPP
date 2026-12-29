import 'package:flutter/material.dart';

import '../../config/app_theme.dart';
import '../../models/course.dart';

/// Course management: the ways a private learner can pay for a course
/// (weekly, monthly, term, year, lifetime…). The learner picks one when paying
/// and keeps access for that period. School students are not concerned:
/// their school pays per term.
class PaymentOptionsEditor extends StatefulWidget {
  const PaymentOptionsEditor({super.key, required this.initial, required this.onChanged});

  final List<CoursePlan> initial;
  final ValueChanged<List<CoursePlan>> onChanged;

  @override
  State<PaymentOptionsEditor> createState() => _PaymentOptionsEditorState();
}

class _Row {
  _Row(CoursePlan p)
      : id = p.id,
        label = TextEditingController(text: p.label),
        price = TextEditingController(text: p.price > 0 ? p.price.toStringAsFixed(0) : ''),
        value = TextEditingController(text: p.durationValue?.toString() ?? ''),
        unit = p.durationUnit,
        lifetime = p.isLifetime,
        active = p.isActive;

  final String? id;
  final TextEditingController label;
  final TextEditingController price;
  final TextEditingController value;
  String unit;
  bool lifetime;
  bool active;

  CoursePlan toPlan() => CoursePlan(
        id: id,
        label: label.text.trim(),
        price: double.tryParse(price.text.trim()) ?? 0,
        durationValue: lifetime ? null : int.tryParse(value.text.trim()),
        durationUnit: unit,
        isActive: active,
      );

  void dispose() {
    label.dispose();
    price.dispose();
    value.dispose();
  }
}

class _PaymentOptionsEditorState extends State<PaymentOptionsEditor> {
  late final List<_Row> _rows = widget.initial.map(_Row.new).toList();

  static const _presets = [
    CoursePlan(label: 'Weekly', price: 0, durationValue: 1, durationUnit: 'weeks'),
    CoursePlan(label: 'Monthly', price: 0, durationValue: 1, durationUnit: 'months'),
    CoursePlan(label: 'Term', price: 0, durationValue: 3, durationUnit: 'months'),
    CoursePlan(label: 'Year', price: 0, durationValue: 1, durationUnit: 'years'),
    CoursePlan(label: 'Lifetime', price: 0),
  ];

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _emit() => widget.onChanged(_rows.map((r) => r.toPlan()).toList());

  void _add(CoursePlan p) {
    setState(() => _rows.add(_Row(p)));
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.getSecondaryTextColor(context);
    final used = _rows.map((r) => r.label.text.trim().toLowerCase()).toSet();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: AppTheme.getBorderColor(context)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.payments_outlined, size: 20),
          const SizedBox(width: 8),
          const Expanded(child: Text('Payment options', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
          if (_rows.isNotEmpty) Text('${_rows.length}', style: TextStyle(color: muted)),
        ]),
        const SizedBox(height: 4),
        Text(
          _rows.isEmpty
              ? 'Optional. Let learners choose how they pay: weekly, monthly, per term… Without options, the price and access duration above are used.'
              : 'The learner chooses one when paying and keeps access for that period. Paying again before it ends adds the period. The course shows the lowest price. School students are not affected.',
          style: TextStyle(fontSize: 12.5, color: muted),
        ),
        const SizedBox(height: 10),
        for (var i = 0; i < _rows.length; i++) _row(i),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final p in _presets)
            if (!used.contains(p.label.toLowerCase()))
              ActionChip(avatar: const Icon(Icons.add, size: 16), label: Text(p.label), onPressed: () => _add(p)),
          ActionChip(
            avatar: const Icon(Icons.add, size: 16),
            label: const Text('Custom'),
            onPressed: () => _add(const CoursePlan(label: '', price: 0, durationValue: 1, durationUnit: 'days')),
          ),
        ]),
      ]),
    );
  }

  Widget _row(int i) {
    final r = _rows[i];
    const border = OutlineInputBorder();
    final label = TextField(
      controller: r.label,
      decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Monthly', isDense: true, border: border),
      onChanged: (_) => _emit(),
    );
    final price = TextField(
      controller: r.price,
      keyboardType: TextInputType.number,
      decoration: const InputDecoration(labelText: 'Price (RWF)', isDense: true, border: border),
      onChanged: (_) => _emit(),
    );
    final period = r.lifetime
        ? InputDecorator(
            decoration: const InputDecoration(labelText: 'Access', isDense: true, border: border),
            child: const Text('Lifetime (no end)'),
          )
        : Row(children: [
            SizedBox(
              width: 70,
              child: TextField(
                controller: r.value,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'For', isDense: true, border: border),
                onChanged: (_) => _emit(),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: r.unit,
                isDense: true,
                decoration: const InputDecoration(isDense: true, border: border),
                items: const [
                  DropdownMenuItem(value: 'days', child: Text('days')),
                  DropdownMenuItem(value: 'weeks', child: Text('weeks')),
                  DropdownMenuItem(value: 'months', child: Text('months')),
                  DropdownMenuItem(value: 'years', child: Text('years')),
                ],
                onChanged: (v) {
                  r.unit = v ?? 'days';
                  _emit();
                },
              ),
            ),
          ]);
    return Padding(
      key: ObjectKey(r),
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 10, 4, 6),
        decoration: BoxDecoration(
          color: r.active ? AppTheme.primaryGreen.withValues(alpha: 0.05) : Colors.grey.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          LayoutBuilder(builder: (context, box) {
            if (box.maxWidth >= 560) {
              return Row(children: [
                Expanded(flex: 3, child: label),
                const SizedBox(width: 8),
                Expanded(flex: 3, child: price),
                const SizedBox(width: 8),
                Expanded(flex: 4, child: period),
              ]);
            }
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [Expanded(child: label), const SizedBox(width: 8), Expanded(child: price)]),
              const SizedBox(height: 8),
              period,
            ]);
          }),
          // Wraps on narrow phones instead of overflowing.
          Row(children: [
            Expanded(
              child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Checkbox(
                    value: r.lifetime,
                    visualDensity: VisualDensity.compact,
                    onChanged: (v) {
                      setState(() => r.lifetime = v == true);
                      _emit();
                    },
                  ),
                  const Text('Lifetime', style: TextStyle(fontSize: 13)),
                ]),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Switch(
                    value: r.active,
                    onChanged: (v) {
                      setState(() => r.active = v);
                      _emit();
                    },
                  ),
                  Text(r.active ? 'Offered' : 'Hidden', style: const TextStyle(fontSize: 13)),
                ]),
              ]),
            ),
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.delete_outline),
              onPressed: () {
                setState(() => _rows.removeAt(i).dispose());
                _emit();
              },
            ),
          ]),
        ]),
      ),
    );
  }
}

/// Problems with the options, or null when they can be saved.
String? paymentOptionsProblem(List<CoursePlan> plans) {
  final names = <String>{};
  for (final p in plans) {
    if (p.label.isEmpty) return 'Give every payment option a name (for example "Monthly").';
    if (!names.add(p.label.toLowerCase())) return 'Two payment options are called "${p.label}".';
    if (!(p.price > 0)) return '"${p.label}": enter a price.';
    if (!p.isLifetime && !((p.durationValue ?? 0) >= 1)) return '"${p.label}": enter how long access lasts, or tick Lifetime.';
  }
  return null;
}
