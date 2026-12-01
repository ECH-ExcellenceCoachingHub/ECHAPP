import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:excellencecoachinghub/config/app_theme.dart';
import 'package:excellencecoachinghub/widgets/rich_message_content.dart';
import 'expression.dart';

/// Spreadsheet data with live formula evaluation. Row 0 is the header row,
/// which is spreadsheet row 1, so `=SUM(B2:B5)` means the first four data
/// rows of column B, exactly as in Excel/Sheets.
class SheetModel extends ChangeNotifier {
  List<List<String>> _grid;
  final List<List<String>> _original;
  final Map<int, Object> _cache = {};
  final Set<int> _evaluating = {};

  SheetModel(List<List<String>> grid)
      : _grid = _copy(grid),
        _original = _copy(grid);

  static List<List<String>> _copy(List<List<String>> g) => [for (final r in g) [...r]];

  int get rowCount => _grid.length;
  int get colCount => _grid.isEmpty ? 0 : _grid.first.length;
  bool get hasFormulas => _grid.any((r) => r.any((c) => c.trimLeft().startsWith('=')));
  bool get isModified => !_sameGrid(_grid, _original);

  String raw(int row, int col) => (row < _grid.length && col < _grid[row].length) ? _grid[row][col] : '';

  void setRaw(int row, int col, String value) {
    _grid[row][col] = value;
    _cache.clear();
    notifyListeners();
  }

  void addRow() {
    _grid.add(List.filled(colCount, ''));
    _cache.clear();
    notifyListeners();
  }

  void addColumn() {
    for (final r in _grid) {
      r.add('');
    }
    _cache.clear();
    notifyListeners();
  }

  void removeRow(int row) {
    if (row <= 0 || row >= _grid.length) return;
    _grid.removeAt(row);
    _cache.clear();
    notifyListeners();
  }

  void reset() {
    _grid = _copy(_original);
    _cache.clear();
    notifyListeners();
  }

  /// Computed value of a cell: double, String, bool or ExprError.
  Object value(int row, int col) {
    final key = row * 1000 + col;
    final cached = _cache[key];
    if (cached != null) return cached;
    final r = raw(row, col).trim();
    Object v;
    if (r.startsWith('=') && r.length > 1) {
      if (_evaluating.contains(key)) return const ExprError('#CIRC!');
      _evaluating.add(key);
      try {
        v = Expression.evaluate(_excelize(r.substring(1)), cells: (c, rr) {
          if (rr < 0 || c < 0 || rr >= rowCount || c >= colCount) return '';
          return value(rr, c);
        });
      } on ExprError catch (e) {
        v = e;
      } catch (_) {
        v = const ExprError('#ERR!');
      } finally {
        _evaluating.remove(key);
      }
    } else {
      v = r;
    }
    _cache[key] = v;
    return v;
  }

  /// Shown text of a cell (formulas computed).
  String display(int row, int col) {
    final v = value(row, col);
    if (v is ExprError) return v.code;
    if (v is String) return raw(row, col);
    return Expression.display(v);
  }

  bool isFormula(int row, int col) => raw(row, col).trimLeft().startsWith('=');

  bool isNumeric(int row, int col) {
    final v = value(row, col);
    if (v is double) return true;
    return v is String && v.trim().isNotEmpty && Expression.parseNumber(v) != null;
  }

  double? sortKeyNum(int row, int col) {
    final v = value(row, col);
    if (v is double) return v;
    if (v is String) return Expression.parseNumber(v);
    return null;
  }

  String toCsv() {
    String esc(String s) => s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    return [
      for (var r = 0; r < rowCount; r++) [for (var c = 0; c < colCount; c++) esc(display(r, c))].join(','),
    ].join('\n');
  }

  String toTsv() => [
        for (var r = 0; r < rowCount; r++) [for (var c = 0; c < colCount; c++) display(r, c)].join('\t'),
      ].join('\n');

  static String _excelize(String f) => f.replaceAll('×', '*').replaceAll('÷', '/');

  static bool _sameGrid(List<List<String>> a, List<List<String>> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].length != b[i].length) return false;
      for (var j = 0; j < a[i].length; j++) {
        if (a[i][j] != b[i][j]) return false;
      }
    }
    return true;
  }
}

String columnLetter(int c) {
  var n = c + 1;
  var s = '';
  while (n > 0) {
    final m = (n - 1) % 26;
    s = String.fromCharCode(65 + m) + s;
    n = (n - 1) ~/ 26;
  }
  return s;
}

/// Sort state shared by the inline view and the editor: a view order only,
/// so formulas keep pointing at the same cells.
class SheetSortState {
  int? col;
  bool asc = true;

  List<int> order(SheetModel m) {
    final rows = [for (var r = 1; r < m.rowCount; r++) r];
    final c = col;
    if (c == null) return rows;
    final allNumeric = rows.every((r) => m.raw(r, c).trim().isEmpty || m.sortKeyNum(r, c) != null);
    rows.sort((a, b) {
      int cmp;
      if (allNumeric) {
        cmp = (m.sortKeyNum(a, c) ?? double.negativeInfinity).compareTo(m.sortKeyNum(b, c) ?? double.negativeInfinity);
      } else {
        cmp = m.display(a, c).toLowerCase().compareTo(m.display(b, c).toLowerCase());
      }
      return asc ? cmp : -cmp;
    });
    return rows;
  }

  void cycle(int c) {
    if (col != c) {
      col = c;
      asc = true;
    } else if (asc) {
      asc = false;
    } else {
      col = null;
    }
  }
}

class _SheetColors {
  final Color text, muted, border, headBg, gutterBg, rowAlt, accent, cardBg, selected;
  _SheetColors(bool dark, Color textColor)
      : text = textColor,
        muted = dark ? Colors.white60 : Colors.black54,
        border = dark ? Colors.white.withOpacity(0.14) : Colors.black.withOpacity(0.12),
        headBg = AppTheme.primary.withOpacity(dark ? 0.20 : 0.10),
        gutterBg = dark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.04),
        rowAlt = dark ? Colors.white.withOpacity(0.03) : Colors.black.withOpacity(0.025),
        accent = AppTheme.primary,
        cardBg = dark ? const Color(0xFF111827) : Colors.white,
        selected = AppTheme.primary.withOpacity(dark ? 0.30 : 0.16);
}

/// A table or spreadsheet inside a chat message.
///
/// [spreadsheet] shows column letters and row numbers (needed to read
/// formulas); plain tables hide them but can still be opened as a sheet.
class SheetView extends StatefulWidget {
  final List<List<String>> grid;
  final List<String?>? align;
  final bool spreadsheet;
  final bool isDark;
  final Color textColor;
  final double fontSize;

  const SheetView({
    super.key,
    required this.grid,
    this.align,
    this.spreadsheet = false,
    required this.isDark,
    required this.textColor,
    this.fontSize = 14,
  });

  @override
  State<SheetView> createState() => _SheetViewState();
}

class _SheetViewState extends State<SheetView> {
  late SheetModel _model = SheetModel(widget.grid);
  final _sort = SheetSortState();
  bool _expanded = false;
  final _hScroll = ScrollController();
  static const _previewRows = 8;

  @override
  void initState() {
    super.initState();
    _model.addListener(_changed);
  }

  @override
  void didUpdateWidget(SheetView old) {
    super.didUpdateWidget(old);
    if (!SheetModel._sameGrid(old.grid, widget.grid)) {
      _model.removeListener(_changed);
      _model = SheetModel(widget.grid)..addListener(_changed);
    }
  }

  @override
  void dispose() {
    _model.removeListener(_changed);
    _hScroll.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  bool get _showRefs => widget.spreadsheet || _model.hasFormulas;

  @override
  Widget build(BuildContext context) {
    final colors = _SheetColors(widget.isDark, widget.textColor);
    final order = _sort.order(_model);
    final visible = _expanded ? order : order.take(_previewRows).toList();
    final hidden = order.length - visible.length;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _toolbar(colors),
          LayoutBuilder(builder: (context, constraints) {
            // Always-visible scrollbar so phone users can see the table
            // continues to the right.
            return Scrollbar(
              controller: _hScroll,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _hScroll,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.only(bottom: 6),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: constraints.maxWidth),
                  child: _table(colors, visible),
                ),
              ),
            );
          }),
          if (hidden > 0 || (_expanded && order.length > _previewRows))
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  _expanded ? 'Show less' : 'Show all ${order.length} rows ($hidden more)',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.accent, fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _toolbar(_SheetColors colors) {
    final rows = _model.rowCount - 1;
    return Container(
      color: colors.gutterBg,
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      child: Row(
        children: [
          Icon(_showRefs ? Icons.grid_on_rounded : Icons.table_chart_outlined, size: 16, color: colors.accent),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '${_showRefs ? 'Spreadsheet' : 'Table'} · $rows row${rows == 1 ? '' : 's'}'
              '${_model.isModified ? ' · edited' : ''}',
              style: TextStyle(color: colors.muted, fontSize: 12, fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          _iconBtn(Icons.copy_rounded, 'Copy (paste into Excel/Sheets)', colors, () {
            Clipboard.setData(ClipboardData(text: _model.toTsv()));
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              const SnackBar(content: Text('Table copied — paste it into Excel or Google Sheets'), duration: Duration(seconds: 2)),
            );
          }),
          _iconBtn(Icons.open_in_full_rounded, 'Open as spreadsheet', colors, () => _openEditor(context)),
        ],
      ),
    );
  }

  Widget _iconBtn(IconData icon, String tip, _SheetColors colors, VoidCallback onTap) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        icon: Icon(icon, size: 17, color: colors.muted),
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.all(6),
        constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      );

  Widget _table(_SheetColors colors, List<int> rows) {
    final cols = _model.colCount;
    final showRefs = _showRefs;
    final headStyle = TextStyle(color: colors.text, fontWeight: FontWeight.w700, fontSize: widget.fontSize);
    final bodyStyle = TextStyle(color: colors.text, fontSize: widget.fontSize, height: 1.35);

    TableRow letters() => TableRow(
          decoration: BoxDecoration(color: colors.gutterBg),
          children: [
            const SizedBox(),
            for (var c = 0; c < cols; c++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(columnLetter(c),
                    textAlign: TextAlign.center, style: TextStyle(color: colors.muted, fontSize: 11, fontWeight: FontWeight.w600)),
              ),
          ],
        );

    Widget gutter(int r) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Text('${r + 1}', textAlign: TextAlign.center, style: TextStyle(color: colors.muted, fontSize: 11)),
        );

    final header = TableRow(
      decoration: BoxDecoration(color: colors.headBg),
      children: [
        if (showRefs) gutter(0),
        for (var c = 0; c < cols; c++)
          InkWell(
            onTap: () => setState(() => _sort.cycle(c)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: _cell(0, c, headStyle, header: true)),
                  if (_sort.col == c)
                    Icon(_sort.asc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 14, color: colors.accent)
                  else
                    Icon(Icons.unfold_more_rounded, size: 14, color: colors.muted.withOpacity(0.5)),
                ],
              ),
            ),
          ),
      ],
    );

    return Table(
      defaultColumnWidth: const IntrinsicColumnWidth(flex: 1),
      columnWidths: showRefs ? const {0: IntrinsicColumnWidth()} : null,
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      border: TableBorder(
        horizontalInside: BorderSide(color: colors.border),
        verticalInside: BorderSide(color: colors.border),
        top: BorderSide(color: colors.border),
      ),
      children: [
        if (showRefs) letters(),
        header,
        for (var i = 0; i < rows.length; i++)
          TableRow(
            decoration: BoxDecoration(color: i.isOdd ? colors.rowAlt : null),
            children: [
              if (showRefs) gutter(rows[i]),
              for (var c = 0; c < cols; c++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: _cell(rows[i], c, bodyStyle),
                ),
            ],
          ),
      ],
    );
  }

  Widget _cell(int r, int c, TextStyle style, {bool header = false}) {
    final a = widget.align != null && c < widget.align!.length ? widget.align![c] : null;
    final numeric = !header && _model.isNumeric(r, c);
    final align = switch (a) {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      'left' => TextAlign.left,
      _ => numeric ? TextAlign.right : TextAlign.left,
    };
    final isFormula = _model.isFormula(r, c);
    final text = _model.display(r, c);
    final isError = isFormula && text.startsWith('#');
    final s = style.copyWith(
      color: isError ? Colors.redAccent : null,
      fontWeight: isFormula && !header ? FontWeight.w600 : null,
      fontFeatures: numeric ? const [FontFeature.tabularFigures()] : null,
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: !isFormula && _needsRich(text)
          ? Align(
              widthFactor: 1,
              alignment: switch (align) {
                TextAlign.right => Alignment.centerRight,
                TextAlign.center => Alignment.center,
                _ => Alignment.centerLeft,
              },
              child: RichMessageContent(
                data: text,
                textColor: s.color ?? widget.textColor,
                isDark: widget.isDark,
                fontSize: s.fontSize ?? 14,
                inlineOnly: true,
              ),
            )
          : Text(text, textAlign: align, style: s),
    );
  }

  static final _richChars = RegExp(r'[\\*_`$~\[]|<');
  static bool _needsRich(String s) => _richChars.hasMatch(s);

  Future<void> _openEditor(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final narrow = MediaQuery.sizeOf(ctx).width < 700;
        final editor = SheetEditor(model: _model, sort: _sort, isDark: widget.isDark);
        return narrow
            ? Dialog.fullscreen(child: editor)
            : Dialog(
                insetPadding: const EdgeInsets.all(32),
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 760), child: editor),
              );
      },
    );
    if (mounted) setState(() {});
  }
}

/// Full-screen spreadsheet: select a cell, edit it (values or `=formulas`) in
/// the formula bar, sort by column, add rows/columns, copy to Excel.
class SheetEditor extends StatefulWidget {
  final SheetModel model;
  final bool isDark;
  final SheetSortState sort;

  const SheetEditor({super.key, required this.model, required this.sort, required this.isDark});

  @override
  State<SheetEditor> createState() => _SheetEditorState();
}

class _SheetEditorState extends State<SheetEditor> {
  int _row = 1, _col = 0;
  final _input = TextEditingController();
  final _focus = FocusNode();

  SheetModel get m => widget.model;

  @override
  void initState() {
    super.initState();
    if (m.rowCount < 2) _row = 0;
    _input.text = m.raw(_row, _col);
    m.addListener(_changed);
  }

  @override
  void dispose() {
    m.removeListener(_changed);
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  void _select(int r, int c, {bool edit = false}) {
    _commit();
    setState(() {
      _row = r;
      _col = c;
      _input.text = m.raw(r, c);
    });
    if (edit) _focus.requestFocus();
  }

  void _commit() {
    if (_row < m.rowCount && _col < m.colCount && _input.text != m.raw(_row, _col)) {
      m.setRaw(_row, _col, _input.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.isDark;
    final colors = _SheetColors(dark, dark ? AppTheme.darkTextPrimary : AppTheme.blackColor);
    final order = [0, ...widget.sort.order(m)];

    return Theme(
      data: dark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true),
      child: Material(
        color: colors.cardBg,
        child: SafeArea(
          child: Column(
            children: [
              // Title bar
              Container(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: colors.border))),
                child: Row(
                  children: [
                    Icon(Icons.grid_on_rounded, color: colors.accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('Spreadsheet',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: colors.text)),
                    ),
                    _action(Icons.playlist_add_rounded, 'Add row', () {
                      _commit();
                      m.addRow();
                    }),
                    _action(Icons.view_column_outlined, 'Add column', () {
                      _commit();
                      m.addColumn();
                    }),
                    _action(Icons.copy_rounded, 'Copy (paste into Excel/Sheets)', () {
                      _commit();
                      Clipboard.setData(ClipboardData(text: m.toTsv()));
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(content: Text('Copied — paste into Excel or Google Sheets')),
                      );
                    }),
                    if (m.isModified)
                      _action(Icons.restart_alt_rounded, 'Undo all edits', () {
                        m.reset();
                        _input.text = m.raw(_row, _col);
                      }),
                    _action(Icons.close_rounded, 'Close', () {
                      _commit();
                      Navigator.of(context).pop();
                    }),
                  ],
                ),
              ),
              // Formula bar
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: colors.border))),
                child: Row(
                  children: [
                    Container(
                      width: 52,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: colors.gutterBg, borderRadius: BorderRadius.circular(8)),
                      child: Text('${columnLetter(_col)}${_row + 1}',
                          style: TextStyle(fontWeight: FontWeight.w700, color: colors.text)),
                    ),
                    const SizedBox(width: 8),
                    Text('fx', style: TextStyle(fontStyle: FontStyle.italic, color: colors.accent, fontWeight: FontWeight.w700)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _input,
                        focusNode: _focus,
                        style: TextStyle(color: colors.text, fontSize: 14),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: 'Value or formula, e.g. =SUM(B2:B5)',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onSubmitted: (_) {
                          _commit();
                          if (_row + 1 < m.rowCount) _select(_row + 1, _col, edit: true);
                        },
                        onTapOutside: (_) => _commit(),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Apply',
                      icon: Icon(Icons.check_rounded, color: colors.accent),
                      onPressed: _commit,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                child: Text(
                  'Tap a cell to select it, tap again (or use the bar above) to edit. Tap a column letter to sort. '
                  'Formulas: SUM, AVERAGE, MIN, MAX, COUNT, ROUND, IF, SQRT, POWER…',
                  style: TextStyle(color: colors.muted, fontSize: 11.5),
                ),
              ),
              // Grid
              Expanded(
                child: Scrollbar(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: Scrollbar(
                      notificationPredicate: (n) => n.depth == 0,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: _grid(colors, order),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _action(IconData icon, String tip, VoidCallback onTap) =>
      IconButton(tooltip: tip, icon: Icon(icon, size: 20), onPressed: onTap);

  Widget _grid(_SheetColors colors, List<int> order) {
    final cols = m.colCount;
    return Table(
      defaultColumnWidth: const IntrinsicColumnWidth(),
      border: TableBorder.all(color: colors.border),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          decoration: BoxDecoration(color: colors.gutterBg),
          children: [
            const SizedBox(width: 40, height: 30),
            for (var c = 0; c < cols; c++)
              InkWell(
                onTap: () => setState(() => widget.sort.cycle(c)),
                child: SizedBox(
                  height: 30,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(columnLetter(c), style: TextStyle(color: colors.muted, fontWeight: FontWeight.w700, fontSize: 12)),
                      if (widget.sort.col == c)
                        Icon(widget.sort.asc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                            size: 13, color: colors.accent),
                    ],
                  ),
                ),
              ),
          ],
        ),
        for (final r in order)
          TableRow(
            decoration: BoxDecoration(color: r == 0 ? colors.headBg : null),
            children: [
              InkWell(
                onLongPress: r == 0 ? null : () => _confirmRemoveRow(r),
                child: SizedBox(
                  width: 40,
                  child: Text('${r + 1}', textAlign: TextAlign.center, style: TextStyle(color: colors.muted, fontSize: 12)),
                ),
              ),
              for (var c = 0; c < cols; c++) _editorCell(r, c, colors),
            ],
          ),
      ],
    );
  }

  Widget _editorCell(int r, int c, _SheetColors colors) {
    final selected = r == _row && c == _col;
    final text = m.display(r, c);
    final formula = m.isFormula(r, c);
    final numeric = r > 0 && m.isNumeric(r, c);
    // No double-tap handler: it would delay every single tap by ~300 ms.
    // Tapping the already-selected cell starts editing instead.
    return GestureDetector(
      onTap: () => _select(r, c, edit: selected),
      child: Container(
        constraints: const BoxConstraints(minWidth: 64, maxWidth: 280, minHeight: 36),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? colors.selected : (formula ? colors.accent.withOpacity(0.06) : null),
          border: selected ? Border.all(color: colors.accent, width: 2) : null,
        ),
        child: Text(
          text,
          textAlign: numeric ? TextAlign.right : TextAlign.left,
          style: TextStyle(
            color: formula && text.startsWith('#') ? Colors.redAccent : colors.text,
            fontWeight: r == 0 ? FontWeight.w700 : (formula ? FontWeight.w600 : FontWeight.w400),
            fontSize: 14,
            fontFeatures: numeric ? const [FontFeature.tabularFigures()] : null,
          ),
        ),
      ),
    );
  }

  Future<void> _confirmRemoveRow(int r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete row ${r + 1}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) {
      m.removeRow(r);
      if (_row >= m.rowCount) _select(m.rowCount - 1, _col);
    }
  }
}
