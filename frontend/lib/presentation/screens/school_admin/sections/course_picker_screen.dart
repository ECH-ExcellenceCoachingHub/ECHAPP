import 'package:flutter/material.dart';

import '../../../../config/app_theme.dart';
import '../../../../services/api/school_service.dart';
import '../../../../widgets/school/school_ui.dart';

/// What the course picker is used for.
enum CoursePickMode {
  /// School admin pays for a term: paid courses are locked, the rest are priced.
  pay,

  /// School admin (or ECH) picks the free trial courses, up to a limit.
  trial,

  /// ECH records a term by hand: the full list, paid courses can be unticked.
  record,
}

/// The picker's answer.
class CoursePick {
  const CoursePick({required this.courseIds, required this.total, required this.titles});

  /// pay: the NEW courses to buy. trial / record: the full list.
  final List<String> courseIds;
  final num total;
  final List<String> titles;
}

/// Full-page course picker for per-course school billing.
///
/// [data] is the server's course options: `courses` (id, title, subject,
/// levels, price, paid, inSyllabus, fitsSchool, inTrial…), `schoolLevels`,
/// `previous` ({courseIds, from}) and `suggestedCourseIds`.
class CoursePickerScreen extends StatefulWidget {
  const CoursePickerScreen({
    super.key,
    required this.title,
    required this.data,
    this.mode = CoursePickMode.pay,
    this.limit,
    this.initial = const {},
    this.locked = const {},
    this.currency = 'RWF',
  });

  final String title;
  final Map<String, dynamic> data;
  final CoursePickMode mode;

  /// Most courses that may be selected (trial).
  final int? limit;

  /// Selected when the page opens.
  final Set<String> initial;

  /// Shown selected and cannot be unticked (already paid / already chosen trial courses).
  final Set<String> locked;
  final String currency;

  /// Opens the picker and returns the choice (null when cancelled).
  static Future<CoursePick?> open(
    BuildContext context, {
    required String title,
    required Map<String, dynamic> data,
    CoursePickMode mode = CoursePickMode.pay,
    int? limit,
    Set<String> initial = const {},
    Set<String> locked = const {},
  }) =>
      Navigator.of(context).push<CoursePick>(MaterialPageRoute(
        builder: (_) => CoursePickerScreen(title: title, data: data, mode: mode, limit: limit, initial: initial, locked: locked, currency: '${data['currency'] ?? 'RWF'}'),
      ));

  @override
  State<CoursePickerScreen> createState() => _CoursePickerScreenState();
}

class _CoursePickerScreenState extends State<CoursePickerScreen> {
  final _search = TextEditingController();
  late final List<Map<String, dynamic>> _courses = SchoolService.list(widget.data['courses']);
  late final List<String> _schoolLevels = ((widget.data['schoolLevels'] as List?) ?? const []).map((e) => '$e').toList();
  late final Set<String> _selected = {...widget.initial, ...widget.locked};
  String? _level; // null = levels of my school
  bool _onlyMine = true;

  bool get _pay => widget.mode == CoursePickMode.pay;
  bool get _trial => widget.mode == CoursePickMode.trial;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _isLocked(Map<String, dynamic> c) => widget.locked.contains(c['id']) || (_pay && c['paid'] == true);

  List<String> get _previous => ((widget.data['previous'] as Map?)?['courseIds'] as List? ?? const []).map((e) => '$e').toList();
  String? get _previousFrom => (widget.data['previous'] as Map?)?['from'] as String?;
  List<String> get _suggested => ((widget.data['suggestedCourseIds'] as List?) ?? const []).map((e) => '$e').toList();

  List<Map<String, dynamic>> get _visible {
    final q = _search.text.trim().toLowerCase();
    return _courses.where((c) {
      final levels = ((c['levels'] as List?) ?? const []).map((e) => '$e').toList();
      if (_level != null && !levels.contains(_level)) return false;
      if (_level == null && _onlyMine && c['fitsSchool'] == false && !_selected.contains(c['id'])) return false;
      if (q.isEmpty) return true;
      return '${c['title']} ${c['subject']} ${levels.join(' ')}'.toLowerCase().contains(q);
    }).toList();
  }

  /// Courses that will be bought / saved (excludes locked paid ones in pay mode).
  List<Map<String, dynamic>> get _chosen => _courses.where((c) => _selected.contains(c['id']) && !(_pay && _isLocked(c))).toList();

  num get _total => _chosen.fold<num>(0, (n, c) => n + ((c['price'] as num?) ?? 0));

  bool get _atLimit => widget.limit != null && _selected.length >= widget.limit!;

  void _toggle(Map<String, dynamic> c) {
    if (_isLocked(c)) return;
    final id = '${c['id']}';
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
      } else {
        if (_atLimit) {
          showSnack(context, 'You can choose ${plural(widget.limit, 'course')}.', error: true);
          return;
        }
        _selected.add(id);
      }
    });
  }

  void _addAll(Iterable<String> ids) {
    setState(() {
      for (final id in ids) {
        if (_atLimit) break;
        if (_courses.any((c) => c['id'] == id)) _selected.add(id);
      }
    });
  }

  void _done() {
    final list = _pay ? _chosen : _courses.where((c) => _selected.contains(c['id'])).toList();
    Navigator.pop(context, CoursePick(courseIds: list.map((c) => '${c['id']}').toList(), total: _total, titles: list.map((c) => '${c['title']}').toList()));
  }

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.getSecondaryTextColor(context);
    final visible = _visible;
    final chosen = _chosen;
    final hiddenOther = _courses.where((c) => c['fitsSchool'] == false).length;
    final canFinish = _pay ? chosen.isNotEmpty : true;
    final allLevels = {
      ..._schoolLevels,
      for (final c in _courses) ...((c['levels'] as List?) ?? const []).map((e) => '$e'),
    }.toList()
      ..sort((a, b) => schoolLevels.indexOf(a).compareTo(schoolLevels.indexOf(b)));

    return Scaffold(
      backgroundColor: AppTheme.getBackgroundColor(context),
      appBar: AppBar(title: T(widget.title)),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: BoxDecoration(
            color: AppTheme.getCardColor(context),
            border: Border(top: BorderSide(color: AppTheme.getBorderColor(context).withValues(alpha: 0.5))),
          ),
          child: Row(children: [
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  _trial
                      ? '${_selected.length}${widget.limit != null ? ' / ${widget.limit}' : ''} ${trSchool(context, 'free courses')}'
                      : _pay
                          ? plural(chosen.length, trSchool(context, 'course'))
                          : plural(_selected.length, trSchool(context, 'course')),
                  style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.getTextColor(context)),
                ),
                if (!_trial)
                  Text(fmtMoney(_total, widget.currency), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.primary)),
              ]),
            ),
            FilledButton.icon(
              onPressed: canFinish ? _done : null,
              icon: Icon(_pay ? Icons.payments_outlined : Icons.check),
              label: T(_pay ? 'Continue to payment' : 'Save'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            ),
          ]),
        ),
      ),
      body: SchoolPage(maxWidth: 820, children: [
        if (_pay)
          InfoBanner(
            text: 'Choose the courses your school will use this term. Each course has one price for the whole term, whatever the number of students. '
                'Students get the courses made for their class level.',
          ),
        if (_trial)
          InfoBanner(
            icon: Icons.card_giftcard_outlined,
            tone: Tone.good,
            text: 'Choose ${plural(widget.limit, 'course')} to try for free. Once chosen, a trial course cannot be swapped.',
          ),
        TextField(
          controller: _search,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search courses or subjects'),
          onChanged: (_) => setState(() {}),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            ChoiceChip(
              label: T(_onlyMine ? 'My school levels' : 'All levels'),
              selected: _level == null,
              onSelected: (_) => setState(() {
                if (_level == null) _onlyMine = !_onlyMine;
                _level = null;
              }),
            ),
            for (final l in allLevels) ...[
              const SizedBox(width: 6),
              ChoiceChip(label: Text(l), selected: _level == l, onSelected: (_) => setState(() => _level = _level == l ? null : l)),
            ],
          ]),
        ),
        if (_previous.isNotEmpty || (_suggested.isNotEmpty && !_trial))
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (_previous.isNotEmpty && !_trial)
              OutlinedButton.icon(
                onPressed: () => _addAll(_previous),
                icon: const Icon(Icons.history, size: 18),
                label: Text('${trSchool(context, _previousFrom == 'trial' ? 'Same as my trial' : 'Same as last term')} (${_previous.length})'),
              ),
            if (_suggested.isNotEmpty && !_trial)
              OutlinedButton.icon(
                onPressed: () => _addAll(_suggested),
                icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                label: Text('${trSchool(context, 'Add class syllabus courses')} (${_suggested.length})'),
              ),
            if (chosen.isNotEmpty && widget.mode != CoursePickMode.record)
              TextButton(onPressed: () => setState(() => _selected.removeWhere((id) => !widget.locked.contains(id))), child: const T('Clear')),
          ]),
        if (_courses.isEmpty)
          const EmptyState(icon: Icons.menu_book_outlined, title: 'No courses yet', message: 'ECH has not offered courses to schools yet. Please contact ECH.')
        else if (visible.isEmpty)
          EmptyState(
            icon: Icons.search_off,
            title: 'No course matches',
            message: _onlyMine && hiddenOther > 0 ? '$hiddenOther ${trSchool(context, 'courses are for levels your school does not teach. Tap "My school levels" to see all.')}' : null,
          )
        else
          SectionCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Column(children: [
              for (var i = 0; i < visible.length; i++) ...[if (i > 0) const RowDivider(), _tile(visible[i], muted)],
            ]),
          ),
        if (_onlyMine && _level == null && hiddenOther > 0 && visible.isNotEmpty)
          Center(
            child: TextButton(
              onPressed: () => setState(() => _onlyMine = false),
              child: Text('${trSchool(context, 'Show courses for other levels')} ($hiddenOther)'),
            ),
          ),
      ]),
    );
  }

  Widget _tile(Map<String, dynamic> c, Color muted) {
    final id = '${c['id']}';
    final locked = _isLocked(c);
    final on = _selected.contains(id);
    final levels = ((c['levels'] as List?) ?? const []).map((e) => '$e').toList();
    final subject = '${c['subject'] ?? ''}';
    return EntityTile(
      onTap: locked ? null : () => _toggle(c),
      leading: CourseThumb(url: c['thumbnail'] as String?, size: 48),
      title: '${c['title']}',
      subtitle: [if (subject.isNotEmpty) subject, if (levels.isNotEmpty) levels.join(', ')].join(' · '),
      pills: [
        if (_pay && c['paid'] == true) const StatusPill('Paid', tone: Tone.good, icon: Icons.check_circle),
        if (!_pay && c['paid'] == true) const StatusPill('On this term', tone: Tone.good),
        if (c['inTrial'] == true && !_trial) const StatusPill('Trial course', tone: Tone.info),
        if (c['inSyllabus'] == true) const StatusPill('Class syllabus', tone: Tone.info),
        if (c['customPrice'] == true && !_trial) const StatusPill('Special price', tone: Tone.warn),
      ],
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (!_trial)
          Text(
            fmtMoney((c['paid'] == true && c['paidPrice'] != null ? c['paidPrice'] : c['price']) as num?, widget.currency),
            style: TextStyle(fontWeight: FontWeight.w700, color: locked ? muted : AppTheme.getTextColor(context)),
          ),
        Checkbox(value: on || locked, onChanged: locked ? null : (_) => _toggle(c)),
      ]),
    );
  }
}
